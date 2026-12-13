// Disposable, loopback-only UI fixture. No production identities or data.
import {spawnSync} from 'node:child_process';
import {readFileSync,createReadStream,statSync,mkdirSync,writeFileSync} from 'node:fs';
import {resolve,extname} from 'node:path';
import {createServer,request as proxyRequest} from 'node:http';
import {randomUUID,randomBytes,generateKeyPairSync,createSign} from 'node:crypto';
import pg from '../../server/node_modules/pg/lib/index.js';
const {Pool}=pg;
import {Fin08Store} from '../../server/src/store.mjs';
import {createApi} from '../../server/src/http.mjs';
import {createVerifier} from '../../server/src/auth.mjs';
import {isolatedMigrations} from '../../server/scripts/isolated-migrations.mjs';
const root=resolve(new URL('../..',import.meta.url).pathname),output=resolve(root,'.audit/financial-cycle');
mkdirSync(output,{recursive:true});
const container='maqwati-ui-cycle-'+randomUUID().slice(0,8),password=randomBytes(20).toString('hex');
function docker(...args){const r=spawnSync('docker',args,{encoding:'utf8',maxBuffer:1000000});if(r.status!==0)throw new Error('Disposable fixture failed: '+r.stderr);return r.stdout;}
let pool,store,api,web,started=false,closing=false;
async function close(){if(closing)return;closing=true;if(web){web.closeAllConnections();await new Promise(r=>web.close(r));}if(api){api.closeAllConnections();await new Promise(r=>api.close(r));}await store?.financialCycle.close();await pool?.end();if(started)docker('rm','-fv',container);}
process.on('SIGTERM',()=>close().then(()=>process.exit(0)));process.on('SIGINT',()=>close().then(()=>process.exit(0)));
try {
 docker('run','-d','--name',container,'--tmpfs','/var/lib/postgresql/data:rw,nosuid,size=1073741824','-e',`POSTGRES_PASSWORD=${password}`,'-p','127.0.0.1::5432','postgres:16-alpine');started=true;
 for(let i=0;i<60;i++){if(spawnSync('docker',['exec',container,'pg_isready','-h','127.0.0.1','-U','postgres'],{stdio:'ignore'}).status===0)break;await new Promise(r=>setTimeout(r,300));}
 const port=docker('port',container,'5432/tcp').trim().split(':').at(-1);
 pool=new Pool({connectionString:`postgres://postgres:${password}@127.0.0.1:${port}/postgres`});
 for(const file of isolatedMigrations.finance)await pool.query(readFileSync(resolve(root,'server/sql',file),'utf8'));
 store=new Fin08Store(pool,{cursorSecret:randomBytes(32).toString('hex'),privacySecret:randomBytes(32).toString('hex')});
 const identity={id:'isolated-ui-trusted-issuer',role:'identity_service'};
 const actors=Object.fromEntries(['merchant','linked','pending','late','requester','foreign'].map(name=>[name,{id:randomUUID(),role:name==='merchant'?'merchant':'customer',name:{merchant:'متجر الاختبار',linked:'عميل مرتبط',pending:'عميل بانتظار الارتباط',late:'عميل ينضم لاحقًا',requester:'عميل يطلب الانضمام',foreign:'حساب مستقل'}[name]}]));
 await store.onboardMerchant(identity,{merchant_id:actors.merchant.id,verified_display_name:actors.merchant.name});
 await pool.query("INSERT INTO merchant_content_verification(merchant_id,verified,reason) VALUES($1,true,'Synthetic browser fixture')",[actors.merchant.id]);
 await store.storefront.save(actors.merchant,{store_name:'متجر الاختبار',is_open:true});
 const contacts={},relationships={};
 for(const [name,phone] of [['linked','+967739881001'],['pending','+967739881002'],['late','+967739881003']]){
  contacts[name]=await store.createContact(actors.merchant,{name:actors[name].name,phone});
  if(name==='late')continue;
  await store.verifyPhone(identity,{customer_id:actors[name].id,phone,proof_reference:randomUUID()});
  relationships[name]=(await pool.query('SELECT id FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[actors.merchant.id,actors[name].id])).rows[0].id;
  if(name==='linked')await store.decideRelationship(actors[name],relationships[name],{decision:'accept'});
 }
 await store.verifyPhone(identity,{customer_id:actors.requester.id,phone:'+967739881004',proof_reference:randomUUID()});
 const pair=generateKeyPairSync('rsa',{modulusLength:2048}),issuer='isolated-financial-ui',audience='isolated-cycle';
 function token(actor){const now=Math.floor(Date.now()/1000),head=Buffer.from(JSON.stringify({alg:'RS256',typ:'JWT'})).toString('base64url'),body=Buffer.from(JSON.stringify({sub:actor.id,role:actor.role,iat:now,exp:now+3600,iss:issuer,aud:audience,sid:randomUUID()})).toString('base64url'),raw=head+'.'+body;return raw+'.'+createSign('RSA-SHA256').update(raw).end().sign(pair.privateKey).toString('base64url');}
 for(const actor of Object.values(actors))actor.token=token(actor);
 api=createApi({store,verify:createVerifier({publicKey:pair.publicKey,issuer,audience})});await new Promise(r=>api.listen(0,'127.0.0.1',r));
 let dropNext=false;
 const requests=[];
 const json=(res,data)=>{res.writeHead(200,{'content-type':'application/json; charset=utf-8','cache-control':'no-store'});res.end(JSON.stringify(data));};
 web=createServer(async(req,res)=>{
  try {
   const url=new URL(req.url,'http://localhost');
   if(url.pathname==='/qa/session')return json(res,actors[url.searchParams.get('actor')]??actors.merchant);
   if(url.pathname==='/qa/seed-queue'){
    for(let i=0;i<60;i++)await store.createClaim(actors.merchant,{contact_id:contacts.linked.id,type:'debt',amount:'1.0001',currency:'USD',description:'PAGE-'+String(i).padStart(3,'0')},randomUUID());
    return json(res,{created:60});
   }
   if(url.pathname==='/qa/drop-next'){dropNext=true;return json(res,{armed:true});}
   if(url.pathname==='/qa/verify-late'){
    await store.verifyPhone(identity,{customer_id:actors.late.id,phone:contacts.late.phone,proof_reference:randomUUID()});
    relationships.late=(await pool.query('SELECT id FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[actors.merchant.id,actors.late.id])).rows[0].id;
    return json(res,{verified:true});
   }
   if(url.pathname==='/qa/state')return json(res,{actors:Object.fromEntries(Object.entries(actors).map(([n,a])=>[n,{id:a.id,role:a.role}])),contacts,relationships,requests:requests.slice(-1000),snapshots:Object.fromEntries(await Promise.all(Object.entries(actors).map(async([name,a])=>[name,await store.financialCycle.snapshot(a)]))),movements:(await pool.query('SELECT id,source_claim_id,source_operation_id,merchant_id,customer_id,amount::text,currency,type FROM financial_movements')).rows});
   if(url.pathname.startsWith('/v1/')) {
    const account=Object.entries(actors).find(([,a])=>'Bearer '+a.token===req.headers.authorization)?.[0];
    requests.push({actor:account,method:req.method,path:req.url,at:Date.now()});
    const drop=dropNext&&req.method==='POST'&&url.pathname==='/v1/merchant/claims';if(drop)dropNext=false;
    const outgoing=proxyRequest({hostname:'127.0.0.1',port:api.address().port,path:req.url,method:req.method,headers:req.headers},upstream=>{
      if(drop){upstream.resume();upstream.once('end',()=>res.destroy());return;}
      res.writeHead(upstream.statusCode,upstream.headers);upstream.pipe(res);
    });outgoing.on('error',()=>res.destroy());req.pipe(outgoing);res.once('close',()=>{if(!res.writableEnded)outgoing.destroy();});return;
   }
   const path=resolve(output,'web','.'+decodeURIComponent(url.pathname==='/'?'/index.html':url.pathname));
   if(!path.startsWith(resolve(output,'web')+'/')){res.writeHead(404);return res.end();}
   if(!statSync(path).isFile()){res.writeHead(404);return res.end();}
   const mime={'.html':'text/html','.js':'text/javascript','.json':'application/json','.wasm':'application/wasm','.png':'image/png','.woff2':'font/woff2','.ttf':'font/ttf'}[extname(path)]??'application/octet-stream';
   res.writeHead(200,{'content-type':mime,'cache-control':'no-cache'});createReadStream(path).pipe(res);
  }catch(e){if(!res.headersSent){res.writeHead(500,{'content-type':'application/json'});res.end(JSON.stringify({error:e.message}));}else res.destroy();}
 });
 await new Promise(r=>web.listen(Number(process.env.FINANCIAL_UI_PORT??8788),'127.0.0.1',r));
 writeFileSync(resolve(output,'ui-fixture.json'),JSON.stringify({origin:`http://127.0.0.1:${web.address().port}`,container,created_at:new Date().toISOString()}));
 console.log('UI fixture ready on loopback port '+web.address().port);
}catch(e){await close();throw e;}
