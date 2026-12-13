import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {randomUUID,generateKeyPairSync,randomBytes} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {Pool} from 'pg';
import {Fin08Store} from '../src/store.mjs';
import {createApi} from '../src/http.mjs';
import {createVerifier} from '../src/auth.mjs';
import {isolatedMigrations} from '../scripts/isolated-migrations.mjs';
const source=process.env.FIN08_TEST_DATABASE_URL;
const pause=ms=>new Promise(r=>setTimeout(r,ms));
async function listen(server){await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});return server.address().port;}
async function close(server){if(server?.listening){server.closeAllConnections();await new Promise(r=>server.close(r));}}
function keys(){const pair=generateKeyPairSync('rsa',{modulusLength:2048});return {privateKey:pair.privateKey.export({type:'pkcs8',format:'pem'}),publicKey:pair.publicKey.export({type:'spki',format:'pem'})};}

test('phase one actual HTTP: verified signup/login -> real identity DB and issuer -> finance provisioning and gateway -> bilateral cash cycle -> revocation, with only SMS proof delivery simulated',{skip:!source,timeout:45000},async()=>{
 const admin=new Pool({connectionString:source,max:1}),suffix=randomBytes(8).toString('hex'),names=['phase1_fin_'+suffix,'phase1_id_'+suffix],created=[];
 let financePool,identityPool,store,api,proofServer,issuerProcess,cleaning=false,stage="isolated schema";
 const idleError=error=>{if(!cleaning)throw error;};
 admin.on("error",idleError);
 try{
  for(const name of names){assert.match(name,/^phase1_(fin|id)_[a-f0-9]{16}$/);await admin.query('CREATE DATABASE '+name);created.push(name);}
  const uri=name=>{const u=new URL(source);u.pathname='/'+name;return u.toString();};
  financePool=new Pool({connectionString:uri(names[0]),max:4});identityPool=new Pool({connectionString:uri(names[1]),max:1});financePool.on('error',idleError);identityPool.on('error',idleError);
  for(const file of isolatedMigrations.finance)await financePool.query(readFileSync(new URL('../sql/'+file,import.meta.url),'utf8'));
  for(const file of isolatedMigrations.identity)await identityPool.query(readFileSync(new URL('../sql/'+file,import.meta.url),'utf8'));
  const identityKeys=keys(),smsKeys=keys(),issuer='phase1-real-identity',audience='phase1-real-finance';
  const verify=createVerifier({publicKey:identityKeys.publicKey,issuer,audience}),verifyProof=createVerifier({publicKey:smsKeys.publicKey,issuer:'phase1-proof',audience:'phase1-proof-audience'}),proofs=new Map();
  store=new Fin08Store(financePool,{cursorSecret:randomBytes(32).toString('hex'),privacySecret:randomBytes(32).toString('hex')});
  api=createApi({store,verify});const financePort=await listen(api);
  proofServer=createServer(async(req,res)=>{
   try{
    assert.equal(req.url,'/v1/internal/otp/proof');assert.equal(req.method,'POST');assert.equal(req.headers['x-internal-api-key'],'synthetic-phase-one-proof-key');assert.equal(verifyProof(req.headers.authorization).role,'identity_service');
    let text='';for await(const chunk of req){text+=chunk.toString('utf8');if(text.length>4096)throw new Error('oversized test proof');}
    const body=JSON.parse(text),phone=proofs.get(body.proofToken);if(!phone)throw new Error('invalid synthetic proof');proofs.delete(body.proofToken);
    res.writeHead(200,{'content-type':'application/json; charset=utf-8'}).end(JSON.stringify({verified:true,phone}));
   }catch{res.writeHead(401).end('{}');}
  });
  const proofPort=await listen(proofServer),probe=createServer(),identityPort=await listen(probe);await close(probe);
  issuerProcess=spawn(process.execPath,['src/identity_server.mjs'],{cwd:new URL('../',import.meta.url),stdio:'ignore',env:{...process.env,
   IDENTITY_DATABASE_URL:uri(names[1]),IDENTITY_PRIVATE_KEY_PEM:identityKeys.privateKey,IDENTITY_PUBLIC_KEY_PEM:identityKeys.publicKey,IDENTITY_ISSUER:issuer,IDENTITY_AUDIENCE:audience,
   FIN25_SIGNING_PRIVATE_KEY_PEM:smsKeys.privateKey,FIN25_SIGNING_PUBLIC_KEY_PEM:smsKeys.publicKey,FIN25_SIGNING_ISSUER:'phase1-proof',FIN25_SIGNING_AUDIENCE:'phase1-proof-audience',
   FIN25_INTERNAL_PROOF_URL:`http://127.0.0.1:${proofPort}/v1/internal/otp/proof`,FIN25_INTERNAL_API_KEY:'synthetic-phase-one-proof-key',FIN08_INTERNAL_BASE_URL:`http://127.0.0.1:${financePort}/`,IDENTITY_PORT:String(identityPort),IDENTITY_BIND_HOST:'127.0.0.1'}});
  const origin=`http://127.0.0.1:${identityPort}`;
  let ready=false;for(let i=0;i<80;i++){if(issuerProcess.exitCode!==null)break;try{if((await fetch(origin+'/healthz')).ok){ready=true;break;}}catch{}await pause(75);}assert.equal(ready,true,'real identity process starts with its own migrated database');
  async function request(path,{session,body,key,status=200}={}){
   stage='HTTP '+path;
   const response=await fetch(origin+path,{method:body?'POST':'GET',headers:{...(session?{authorization:'Bearer '+session.accessToken}:{}),...(body?{'content-type':'application/json'}:{}),...(key?{'idempotency-key':key}:{})},...(body?{body:JSON.stringify(body)}:{})});
   const data=await response.json();assert.equal(response.status,status,JSON.stringify({path,status:response.status,error:data.error,message:data.message}));return data;
  }
  async function signup(phone,role,name){const proofToken=randomBytes(36).toString('hex');proofs.set(proofToken,phone);const session=await request('/v1/identity/session',{body:{proofToken,deviceId:randomUUID(),requestedRole:role,displayName:name}});assert.equal(verify('Bearer '+session.accessToken).role,role);assert.equal((await request('/v1/identity/me',{session})).account.id,session.account.id);return session;}
  const merchant=await signup('+967739882101','merchant','تاجر تسجيل حقيقي للاختبار');
  const contact=await request('/v1/merchant/contacts',{session:merchant,status:201,body:{name:'عميل ينضم بعد الدين',phone:'+967739882102'}});
  const claim=await request('/v1/merchant/claims',{session:merchant,status:201,key:randomUUID(),body:{contact_id:contact.id,type:'debt',amount:'100.0001',currency:'YER'}});
  const customer=await signup('+967739882102','customer','عميل تسجيل حقيقي للاختبار');
  let snapshot=await request('/v1/financial/snapshot',{session:customer});assert.equal(snapshot.scope,'canonical_financial_cycle');assert.equal(snapshot.records.items[0].id,claim.id);assert.equal(snapshot.currencies.find(r=>r.currency==='YER').balance,'0.0000');
  const relationship=snapshot.contacts.items[0].relationship_id;
  await request('/v1/customer/previous-claims/'+claim.id+'/decision',{session:customer,body:{decision:'accept'}});
  snapshot=await request('/v1/financial/snapshot',{session:customer});assert.equal(snapshot.currencies.find(r=>r.currency==='YER').balance,'0.0000');
  await request('/v1/financial/relationships/'+relationship+'/decision',{session:customer,body:{decision:'accept'}});
  const paymentKey=randomUUID(),paymentBody={type:'payment',amount:'20.0000',currency:'YER'},payment=await request('/v1/relationships/'+relationship+'/operations',{session:customer,key:paymentKey,status:201,body:paymentBody});
  await request('/v1/relationships/'+relationship+'/operations/'+payment.operation_id+'/decision',{session:merchant,body:{decision:'accept'}});
  const replay=await request('/v1/relationships/'+relationship+'/operations',{session:customer,key:paymentKey,body:paymentBody});assert.equal(replay.operation_id,payment.operation_id);
  const owner=await request('/v1/financial/snapshot',{session:merchant}),client=await request('/v1/financial/snapshot',{session:customer});assert.deepEqual(owner.contacts.items[0].currencies,client.currencies);assert.equal(client.currencies.find(r=>r.currency==='YER').balance,'80.0001');
  assert.equal((await financePool.query('SELECT count(*)::int AS n FROM financial_movements')).rows[0].n,2);
  await request('/v1/relationships/'+relationship+'/operations',{session:customer,key:randomUUID(),status:403,body:{type:'debt',amount:'1',currency:'USD'}});
  const foreign=await signup('+967739882103','customer','عميل مستقل للاختبار');await request('/v1/financial/contacts?contact_id='+contact.id,{session:foreign,status:404});
  await request('/v1/identity/logout',{session:customer,body:{refreshToken:customer.refreshToken}});
  await request('/v1/financial/snapshot',{session:customer,status:401});
  assert.equal((await financePool.query('SELECT count(*)::int AS n FROM financial_movements')).rows[0].n,2);
 }catch(error){error.message="Phase one "+stage+": "+error.message;throw error;}finally{
  cleaning=true;
  if(issuerProcess&&issuerProcess.exitCode===null){issuerProcess.kill('SIGTERM');await new Promise(resolve=>issuerProcess.once('exit',resolve));}
  await close(api);await close(proofServer);await store?.financialCycle.close();await financePool?.end();await identityPool?.end();
  for(const name of created.reverse())await admin.query('DROP DATABASE '+name+' WITH (FORCE)');await admin.end();
 }
});
