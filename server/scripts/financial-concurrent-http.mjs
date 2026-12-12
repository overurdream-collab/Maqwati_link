import assert from 'node:assert/strict';
import {generateKeyPairSync, randomBytes, randomUUID, sign} from 'node:crypto';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {performance} from 'node:perf_hooks';
import {setTimeout as delay} from 'node:timers/promises';
import {Pool} from 'pg';
import {createVerifier} from '../src/auth.mjs';
import {createApi} from '../src/http.mjs';
import {Fin08Store} from '../src/store.mjs';
import {isolatedMigrations} from './isolated-migrations.mjs';

const scenario=process.env.HTTP_LEDGER_SCENARIO??'separate-customers';
assert.ok(['separate-customers','shared-customer'].includes(scenario));
const shared=scenario==='shared-customer';
const merchants = shared?2:Number(process.env.HTTP_LEDGER_MERCHANTS ?? 20);
const customersEach = shared?1:Number(process.env.HTTP_LEDGER_CUSTOMERS_PER_MERCHANT ?? 10);
assert(Number.isInteger(merchants) && merchants >= 2 && merchants <= 20);
assert(Number.isInteger(customersEach) && customersEach >= 1 && customersEach <= 10);
const url = new URL(process.env.HTTP_LEDGER_DATABASE_URL);
assert.equal(url.hostname, '127.0.0.1');
assert.equal(url.pathname, '/maqwati_http_ledger');
const out = new URL('../../.audit/financial-cycle/', import.meta.url);
mkdirSync(out,{recursive:true});
const start = performance.now();
const evidence = {
  status:'failed', source:process.env.GITHUB_SHA??null, scenario, merchants, customers:shared?1:merchants*customersEach, relationships:merchants*customersEach,
  postgres:null, phase:'initialize',
  scope:'Synthetic authorized loopback HTTP, real signature verification and PostgreSQL. No device, SMS, production, or full identity-provider flow.',
  activity:{requests:0,server_peak_write_requests:0,client_peak_distinct_merchants_writing:0}
};
const admin = new Pool({connectionString:url.href,max:2});
const units = ['YER','SAR','USD'];
const toDecimal = n => {
  n = BigInt(n);
  const sign = n < 0n ? '-' : '';
  if(n < 0n)n=-n;
  return sign + (n / 10000n) + '.' + String(n % 10000n).padStart(4,'0');
};
const actor = role => ({id:randomUUID(),role});
const identity = actor('identity_service');
const {publicKey,privateKey} = generateKeyPairSync('rsa',{modulusLength:2048});
const issuer='maqwati-isolated-http-ci', audience='maqwati-isolated-financial-api';
const tokens = new Map();
const b64 = obj => Buffer.from(JSON.stringify(obj)).toString('base64url');
function jwt(a) {
  if(!tokens.has(a.id)){
    const now=Math.floor(Date.now()/1000);
    const msg=b64({alg:'RS256',typ:'JWT'})+'.'+b64({sub:a.id,role:a.role,iss:issuer,aud:audience,iat:now,exp:now+1800});
    tokens.set(a.id,msg+'.'+sign('RSA-SHA256',Buffer.from(msg),privateKey).toString('base64url'));
  }
  return tokens.get(a.id);
}
const concurrent = new Map();
const pause = () => delay(0);
let runtime, store, api, activeServerWrites=0;
let base;
async function http(a,path,{body,key,owner,code=200}={}) {
  if(owner){
    concurrent.set(owner,(concurrent.get(owner)??0)+1);
    evidence.activity.client_peak_distinct_merchants_writing=Math.max(evidence.activity.client_peak_distinct_merchants_writing,concurrent.size);
  }
  try{
    ++evidence.activity.requests;
    const res=await fetch(base+path,{method:body?'POST':'GET',signal:AbortSignal.timeout(60000),
      headers:{authorization:'Bearer '+jwt(a),...(body?{'content-type':'application/json'}:{}),...(key?{'idempotency-key':key}:{})},
      ...(body?{body:JSON.stringify(body)}:{})});
    const data=await res.json();
    assert.ok([code].flat().includes(res.status), 'HTTP '+res.status+' for '+path.replace(/[0-9a-f-]{36}/gi,':id')+' ('+(data.error??'unexpected response')+')');
    return {code:res.status,data};
  }finally{
    if(owner){
      const count=concurrent.get(owner)-1;
      if(count)concurrent.set(owner,count);else concurrent.delete(owner);
    }
  }
}
function oracle(lines) {
  return Object.fromEntries(units.map(unit=>{
    const totals={debt:0n,payment:0n};
    for(const x of lines) if(x.currency===unit && x.expected==='approved')totals[x.type]+=x.minor;
    return [unit,{approved_debts:toDecimal(totals.debt),approved_payments:toDecimal(totals.payment),balance:toDecimal(totals.debt-totals.payment)}];
  }));
}
function formatExact(value){
  assert.equal(typeof value,'string');
  assert.match(value,/^-?\d+(?:\.\d{1,4})?$/);
  const negative=value.startsWith('-');
  const [whole,frac='']=value.replace(/^-/,'').split('.');
  const minor=BigInt(whole)*10000n+BigInt(frac.padEnd(4,'0'));
  return toDecimal(negative?-minor:minor);
}
function compareCurrencies(got,expected) {
  assert.equal(got.length,3);
  assert.deepEqual(Object.fromEntries(got.map(({currency,approved_debts,approved_payments,balance})=>[currency,{approved_debts:formatExact(approved_debts),approved_payments:formatExact(approved_payments),balance:formatExact(balance)}])),expected);
}
function compareRecords(items,expected){
  assert.equal(items.length,expected.length);
  const index=new Map(expected.map(x=>[x.id,x]));
  assert.equal(index.size,expected.length);
  for(const row of items){
    const want=index.get(row.id);
    assert.ok(want,'Records contain an unrelated or duplicate operation');
    assert.equal(row.amount,toDecimal(want.minor));
    assert.equal(row.type,want.type);
    assert.equal(row.currency,want.currency);
    assert.equal(row.status,want.expected);
    assert.equal(row.relationship_id,want.rel);
    assert.equal(row.merchant_id,want.merchant);
    assert.equal(row.customer_id,want.customer);
    assert.equal(Boolean(row.movement_id),want.expected==='approved');
    index.delete(row.id);
  }
  assert.equal(index.size,0);
}
function opsFor(i) {
  const n=BigInt(i+1);
  return [
    {type:'debt',currency:'YER',minor:95000n+20n*n,author:'merchant',expected:'approved',decision:'accept'},
    {type:'payment',currency:'YER',minor:22333n+3n*n,author:'merchant',expected:'approved',receipt:true},
    {type:'payment',currency:'SAR',minor:8281n+5n*n,author:'customer',expected:'approved',decision:'accept'},
    {type:'debt',currency:'USD',minor:175000n+7n*n,author:'merchant',expected:'rejected',decision:'reject'},
    {type:'payment',currency:'USD',minor:12201n+11n*n,author:'customer',expected:'pending'},
  ];
}
async function runRelationship(m,customer,rel,ordinal,firstWave){
  const relPath='/v1/relationships/'+rel;
  const input=opsFor(ordinal);
  if(shared&&ordinal===1){
    input[0]={...input[0],currency:'USD'};
    input[3]={...input[3],currency:'SAR'};
  }
  const lines=input.map(x=>({...x,id:randomUUID(),key:randomUUID(),rel,merchant:m.id,customer:customer.id}));
  const post=(x,code=[200,201])=>http(x.author==='merchant'?m:customer,relPath+'/operations',{
    body:{type:x.type,currency:x.currency,amount:toDecimal(x.minor),client_operation_id:x.id},
    key:x.key,code,owner:m.id
  });

  // The first write can race its own retry. Other operations for the same
  // relationship, and all other merchants, are written in the same wave.
  if(firstWave) await merchantGate();
  const [first,replay,...rest]=await Promise.all([post(lines[0]),post(lines[0]),...lines.slice(1).map(x=>post(x,201))]);
  assert.deepEqual([first.code,replay.code].sort(),[200,201]);
  assert.deepEqual([first.data.replayed,replay.data.replayed].sort(),[false,true]);
  for(const [response,x] of [[first,lines[0]],[replay,lines[0]],...rest.map((r,i)=>[r,lines[i+1]])]){
    assert.equal(response.data.operation_id,x.id);
    assert.equal(response.data.status,x.receipt?'approved':'pending');
    assert.equal(response.data.ledger_posted,Boolean(x.receipt));
    if(x.receipt)assert.equal(response.data.approval_method,'merchant_receipt');
  }
  const preDecision=oracle(lines.filter(x=>x.receipt));
  for(const principal of [m,customer]){
    const {data}=await http(principal,relPath+'/balances');
    assert.equal(data.relationship_id,rel);
    compareCurrencies(data.currencies,preDecision);
  }
  await Promise.all(lines.filter(x=>x.decision).map(async x=>{
    const counterparty=x.author==='merchant'?customer:m;
    const decide=()=>http(counterparty,relPath+'/operations/'+x.id+'/decision',{body:{decision:x.decision},owner:m.id});
    const pair=await Promise.all([decide(),decide()]);
    assert.deepEqual(pair.map(x=>x.data.replayed).sort(),[false,true]);
    for(const {data} of pair){
      assert.equal(data.status,x.expected);
      assert.equal(data.operation_id,x.id);
      assert.equal(data.ledger_posted,!data.replayed&&x.expected==='approved');
    }
  }));
  const finalReplay=await post(lines[0],200);
  assert.equal(finalReplay.data.replayed,true);
  assert.equal(finalReplay.data.status,'approved');
  assert.equal(finalReplay.data.operation_id,lines[0].id);
  const expected=oracle(lines);
  for(const principal of [m,customer]){
    const {data}=await http(principal,relPath+'/balances');
    assert.equal(data.relationship_id,rel);
    compareCurrencies(data.currencies,expected);
  }
  return lines;
}
async function assertSnapshot(principal,lines){
  const snapshot=(await http(principal,'/v1/financial/snapshot')).data;
  compareCurrencies(snapshot.currencies,oracle(lines));
  assert.equal(snapshot.records.next_cursor,null);
  compareRecords(snapshot.records.items,lines);
}
async function runSharedCustomer(){
  const customer=actor('customer');
  const principals=Array.from({length:2},()=>actor('merchant'));
  const phone='+967737601901';
  const contacts=await Promise.all(principals.map(async (m,i)=>{
    await http(identity,'/v1/internal/merchant-profiles',{body:{merchant_id:m.id,verified_display_name:'Shared case merchant '+i}});
    return (await http(m,'/v1/merchant/contacts',{body:{name:'Shared customer contact '+i,phone},code:201})).data;
  }));
  assert.notEqual(contacts[0].id,contacts[1].id);
  await http(identity,'/v1/internal/verified-phones',{body:{customer_id:customer.id,phone,proof_reference:'test-only-shared-customer'}});
  const relationships=(await http(customer,'/v1/customer/relationships')).data.items;
  assert.equal(relationships.length,2);
  const ids=principals.map(m=>relationships.find(x=>x.merchant_id===m.id).relationship_id);
  assert.notEqual(ids[0],ids[1]);
  await Promise.all(ids.map(rel=>http(customer,'/v1/financial/relationships/'+rel+'/decision',{body:{decision:'accept'}})));
  await Promise.all([customer,...principals].map(p=>assertSnapshot(p,[])));
  const result=await Promise.all(principals.map((m,i)=>runRelationship(m,customer,ids[i],i,true)));
  // Only legitimate reads: the customer holds both relationships; each
  // merchant queries only its own contact. No unauthorized target requests.
  await Promise.all([
    assertSnapshot(customer,result.flat()),
    ...principals.map((m,i)=>assertSnapshot(m,result[i]))
  ]);
  for(const [i,contact] of contacts.entries()){
    const filter='/v1/financial/records?contact_id='+encodeURIComponent(contact.id)+'&limit=100&totals=1';
    for(const principal of [customer,principals[i]]){
      const {data}=await http(principal,filter);
      assert.equal(data.next_cursor,null);
      compareRecords(data.items,result[i]);
      compareCurrencies(data.currencies,oracle(result[i]));
    }
  }
  evidence.scoped_net={
    relationship_a:Object.fromEntries(Object.entries(oracle(result[0])).map(([k,v])=>[k,v.balance])),
    relationship_b:Object.fromEntries(Object.entries(oracle(result[1])).map(([k,v])=>[k,v.balance]))
  };
  return result;
}

async function runMerchant(m,mIndex) {
  const mOps=[];
  await http(identity,'/v1/internal/merchant-profiles',{body:{merchant_id:m.id,verified_display_name:'Synthetic merchant '+mIndex}});
  // No network contact: this only sets up synthetic proof in the private test database.
  for(let j=0;j<customersEach;j++){
    const ordinal=mIndex*customersEach+j;
    const customer=actor('customer');
    const phone='+96773'+String(7600000+ordinal);
    await http(m,'/v1/merchant/contacts',{body:{name:'Synthetic contact '+ordinal,phone},code:201});
    await http(identity,'/v1/internal/verified-phones',{body:{customer_id:customer.id,phone,proof_reference:'test-only-'+ordinal}});
    const relationships=(await http(customer,'/v1/customer/relationships')).data.items;
    assert.equal(relationships.length,1,'Fixture has exactly one relationship');
    const {relationship_id:rel}=relationships[0];
    await http(customer,'/v1/financial/relationships/'+rel+'/decision',{body:{decision:'accept'}});
    const lines=await runRelationship(m,customer,rel,ordinal,j===0);
    const expected=oracle(lines);
    const snapshot=(await http(customer,'/v1/financial/snapshot')).data;
    compareCurrencies(snapshot.currencies,expected);
    assert.equal(snapshot.records.next_cursor,null);
    compareRecords(snapshot.records.items,lines);
    mOps.push(...lines);
  }
  const snapshot=(await http(m,'/v1/financial/snapshot')).data;
  compareCurrencies(snapshot.currencies,oracle(mOps));
  assert.equal(snapshot.records.next_cursor,null);
  compareRecords(snapshot.records.items,mOps);
  return mOps;
}

// Every merchant releases its first write wave only when all have an approved
// synthetic relationship. Time-bounded to avoid hiding a setup error.
let arriving=0;
async function merchantGate(){
  ++arriving;
  const until=Date.now()+60000;
  while(arriving<merchants){
    assert.ok(Date.now()<until,'Merchant concurrency gate did not fill');
    await pause();
  }
}

try{
  const state=(await admin.query("SELECT to_regclass('public.merchant_profiles')::text AS exists")).rows[0];
  assert.equal(state.exists,null,'Use a fresh isolated database');
  evidence.postgres=(await admin.query("SELECT current_setting('server_version') AS v")).rows[0].v;
  for(const migration of isolatedMigrations.finance)await admin.query(readFileSync(new URL('../sql/'+migration,import.meta.url),'utf8'));
  const password=randomBytes(24).toString('hex');
  await admin.query("CREATE ROLE http_test_runtime LOGIN PASSWORD '"+password+"' NOSUPERUSER NOCREATEDB NOCREATEROLE; GRANT USAGE ON SCHEMA public TO http_test_runtime; GRANT SELECT,INSERT,UPDATE,DELETE ON ALL TABLES IN SCHEMA public TO http_test_runtime");
  const runtimeUrl=new URL(url.href);
  runtimeUrl.username='http_test_runtime';runtimeUrl.password=password;
  runtime=new Pool({connectionString:runtimeUrl.href,max:24,connectionTimeoutMillis:10000});
  store=new Fin08Store(runtime,{cursorSecret:randomBytes(32).toString('hex')});
  api=createApi({store,verify:createVerifier({publicKey,issuer,audience})});
  api.prependListener('request',(req,res)=>{
    if(req.method!=='POST'||!String(req.url).includes('/operations'))return;
    evidence.activity.server_peak_write_requests=Math.max(evidence.activity.server_peak_write_requests,++activeServerWrites);
    res.once('close',()=>--activeServerWrites);
  });
  await new Promise((resolve,reject)=>{api.once('error',reject);api.listen(0,'127.0.0.1',resolve);});
  base='http://127.0.0.1:'+api.address().port;
  evidence.phase='authenticated journeys';
  const result=shared?await runSharedCustomer():await Promise.all(Array.from({length:merchants},(_,i)=>runMerchant(actor('merchant'),i)));
  assert.equal(evidence.activity.client_peak_distinct_merchants_writing,merchants);
  assert.ok(evidence.activity.server_peak_write_requests>=2,'Server did not overlap multiple writes');
  evidence.phase='reconcile';
  const expected=result.flat();
  const byId=new Map(expected.map(x=>[x.id,x]));
  const counts=(await admin.query(
    "SELECT (SELECT count(*)::int FROM merchant_profiles) AS merchants,(SELECT count(*)::int FROM merchant_relationships WHERE status='approved') AS approved_relationships,(SELECT count(distinct customer_id)::int FROM merchant_relationships) AS distinct_customers,(SELECT count(*)::int FROM relationship_operations) AS operations,(SELECT count(*)::int FROM financial_requests) AS projected_requests,(SELECT count(*)::int FROM financial_movements) AS posted,(SELECT count(distinct source_operation_id)::int FROM financial_movements) AS unique_sources"
  )).rows[0];
  evidence.counts=counts;
  assert.deepEqual(counts,{merchants,approved_relationships:merchants*customersEach,distinct_customers:shared?1:merchants*customersEach,
    operations:expected.length,projected_requests:expected.length,posted:merchants*customersEach*3,unique_sources:merchants*customersEach*3});
  const rows=(await admin.query(
    "SELECT o.id,o.relationship_id,o.merchant_id,o.customer_id,o.amount::text,o.currency,o.operation_type,o.status,o.created_by,o.decided_by,o.approval_method,m.id AS movement_id,m.relationship_id AS movement_relationship,m.merchant_id AS movement_merchant,m.customer_id AS movement_customer,m.amount::text AS movement_amount,m.currency AS movement_currency,m.type AS movement_type,m.posted_by FROM relationship_operations o LEFT JOIN financial_movements m ON m.source_operation_id=o.id"
  )).rows;
  assert.equal(rows.length,expected.length);
  for(const row of rows){
    const x=byId.get(row.id);
    assert.ok(x,'Canonical row not in fixture');
    const amount=toDecimal(x.minor);
    const creator=x.author==='merchant'?x.merchant:x.customer;
    const decider=x.receipt?x.merchant:x.decision?(x.author==='merchant'?x.customer:x.merchant):null;
    assert.deepEqual([row.relationship_id,row.merchant_id,row.customer_id,row.amount,row.currency,row.operation_type,row.status,row.created_by,row.decided_by,row.approval_method],
      [x.rel,x.merchant,x.customer,amount,x.currency,x.type,x.expected,creator,decider,x.receipt?'merchant_receipt':'manual']);
    if(x.expected==='approved'){
      assert.ok(row.movement_id);
      assert.deepEqual([row.movement_relationship,row.movement_merchant,row.movement_customer,row.movement_amount,row.movement_currency,row.movement_type,row.posted_by],
        [x.rel,x.merchant,x.customer,amount,x.currency,x.type,decider]);
    }else assert.equal(row.movement_id,null);
    byId.delete(row.id);
  }
  assert.equal(byId.size,0);
  evidence.status='passed';
  evidence.phase='done';
  evidence.reconciliation={
    canonical_operations_checked:rows.length, mismatches:0,
    unposted_pending:expected.filter(x=>x.expected==='pending').length,
    unposted_rejected:expected.filter(x=>x.expected==='rejected').length,
    relationship_currency_checks_per_stage:merchants*customersEach*2*3,
    merchant_totals_checked:merchants*3, customer_totals_checked:(shared?1:merchants*customersEach)*3,
    scoped_snapshots:merchants+(shared?1:merchants*customersEach),
    initial_empty_snapshots:shared?3:0, scoped_contact_record_reads:shared?4:0, duplicate_request_pairs:merchants*customersEach,
    duplicate_decision_pairs:merchants*customersEach*3
  };
  evidence.expected_net_by_currency=Object.fromEntries(Object.entries(oracle(expected)).map(([unit,v])=>[unit,v.balance]));
}catch(error){
  evidence.error=error.code??error.name;
  console.error(error);
  process.exitCode=1;
}finally{
  evidence.elapsed_seconds=(performance.now()-start)/1000;
  writeFileSync(new URL(shared?'shared-customer-http-ledger.json':'concurrent-http-ledger.json',out),JSON.stringify(evidence,null,2)+'\n');
  console.log(JSON.stringify(evidence,null,2));
  if(api?.listening){api.closeAllConnections();await new Promise((resolve,reject)=>api.close(err=>err?reject(err):resolve()));}
  await store?.financialCycle.close();
  await runtime?.end();
  await admin.end();
}


