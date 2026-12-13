import test from 'node:test';
import assert from 'node:assert/strict';
import { createIdentityFinanceReadProxy } from '../src/identity_fin08_read_proxy.mjs';

const session='Bearer test-token-not-a-real-jwt';
const merchant={id:'merchant-1',role:'merchant'};
const customer={id:'customer-1',role:'customer'};

test('FIN08 read proxy: allows only role-owned GET routes, passes JWT unchanged',async()=>{
  const calls=[];
  const proxy=createIdentityFinanceReadProxy({
    financeBaseUrl:'http://fin08-private:8080/',
    fetchImpl:async (url,options)=>{
      calls.push({url:url.toString(),method:options.method,headers:options.headers});
      return new Response(JSON.stringify({items:[],next_cursor:null}),{
        status:200,headers:{'content-type':'application/json'}
      });
    }
  });
  assert.deepEqual(await proxy({method:'GET',url:'/v1/merchant/contacts?limit=5',
    authorization:session,account:merchant}),{items:[],next_cursor:null});
  assert.equal(calls.length,1);
  assert.equal(calls[0].url,'http://fin08-private:8080/v1/merchant/contacts?limit=5');
  assert.equal(calls[0].headers.authorization,session);
  assert.equal((await proxy({method:'GET',url:'/v1/customer/relationships',
    authorization:session,account:customer})).items.length,0);
  await proxy({method:'GET',url:'/v1/merchant/relationships?limit=5',
    authorization:session,account:merchant});
  await proxy({method:'GET',url:'/v1/relationships/11111111-1111-1111-1111-111111111111/balances',
    authorization:session,account:customer});
  await proxy({method:'GET',url:'/v1/relationships/11111111-1111-1111-1111-111111111111/statement?currency=YER&from=2026-01-01&to=2026-01-31',
    authorization:session,account:merchant});
  await proxy({method:'GET',url:'/v1/merchant/contacts/11111111-1111-1111-1111-111111111111/claims?q=75&type=debt&currency=YER&from=2026-11-01&to=2026-11-30&sort=amount_desc&limit=20',
    authorization:session,account:merchant});
  await proxy({method:'GET',url:'/v1/customer/merchants/11111111-1111-1111-1111-111111111111/booking-settings',
    authorization:session,account:customer});
  await proxy({method:'GET',url:'/v1/customer/stores',
    authorization:session,account:customer});
  await proxy({method:'GET',url:'/v1/customer/stores/11111111-1111-1111-1111-111111111111',
    authorization:session,account:customer});
  await proxy({method:'GET',url:'/v1/merchant/storefront',
    authorization:session,account:merchant});
  await proxy({method:'GET',url:'/v1/customer/merchants/11111111-1111-1111-1111-111111111111/storefront',
    authorization:session,account:customer});
  assert.equal(calls.length,11);
});

test('FIN08 read proxy: deny mutations, other roles, internal routes and query spoofing',async()=>{
  let calls=0;
  const proxy=createIdentityFinanceReadProxy({
    financeBaseUrl:'http://fin08-private:8080/',
    fetchImpl:async()=>{calls++;throw new Error('must never run')}
  });
  for(const args of [
    {method:'POST',url:'/v1/merchant/contacts',account:merchant},
    {method:'GET',url:'/v1/merchant/contacts',account:customer},
    {method:'GET',url:'/v1/internal/merchant-profiles',account:merchant},
    {method:'GET',url:'/v1/merchant/amendments',account:customer},
    {method:'GET',url:'/v1/merchant/relationships',account:customer},
    {method:'GET',url:'/v1/customer/merchants/11111111-1111-1111-1111-111111111111/booking-settings',
      account:merchant},
    {method:'GET',url:'/v1/customer/merchants/11111111-1111-1111-1111-111111111111/storefront',
      account:merchant},
    {method:'GET',url:'/v1/customer/stores',account:merchant},
    {method:'GET',url:'/v1/customer/stores/11111111-1111-1111-1111-111111111111',
      account:merchant},
    {method:'GET',url:'/v1/merchant/storefront',account:customer},
    {method:'GET',url:'/v1/relationships/11111111-1111-1111-1111-111111111111/balances',
      account:{id:'identity-service',role:'identity_service'}},
    {method:'POST',url:'/v1/relationships/11111111-1111-1111-1111-111111111111/operations',
      account:merchant},
    {method:'GET',url:'/v1/merchant/contacts?merchant_id=other',account:merchant},
    {method:'GET',url:'/v1/merchant/contacts/11111111-1111-1111-1111-111111111111/claims?unknown=1',
      account:merchant},
    {method:'GET',url:'/v1/merchant/contacts/../../internal/merchant-profiles',account:merchant},
  ]) {
    await assert.rejects(proxy({ ...args, authorization:session }));
  }
  assert.equal(calls,0);
});

test('FIN08 read proxy: rejects missing authorization and prevents upstream leakage',async()=>{
  const proxy=createIdentityFinanceReadProxy({
    financeBaseUrl:'http://fin08-private:8080/',
    fetchImpl:async()=>new Response(JSON.stringify({error:'db_secret'}),{
      status:500,headers:{'content-type':'application/json'}
    }),
  });
  await assert.rejects(proxy({method:'GET',url:'/v1/customer/relationships',account:customer}),
    e=>e.status===401);
  await assert.rejects(proxy({method:'GET',url:'/v1/customer/relationships',
    authorization:session,account:customer}),
    e=>e.status===503 && !e.message.includes('db_secret'));
});

test('subscriptions are readable through the verified identity edge without exposing admin or receipt routes',async()=>{
 const proxy=createIdentityFinanceReadProxy({financeBaseUrl:'http://fin08-private:8080/',fetchImpl:async()=>new Response('{"items":[]}',{headers:{'content-type':'application/json'}})});
 for(const account of [merchant,customer])for(const suffix of ['catalog','mine'])assert.deepEqual(await proxy({method:'GET',url:'/v1/subscriptions/'+suffix,authorization:session,account}),{items:[]});
 await assert.rejects(()=>proxy({method:'GET',url:'/admin/api/billing/requests',authorization:session,account:merchant}),{status:404});
 await assert.rejects(()=>proxy({method:'GET',url:'/v1/subscriptions/requests/11111111-1111-4111-8111-111111111111/proof',authorization:session,account:customer}),{status:404});
});

test('financial read failures preserve status and fixed safe codes without leaking upstream details',async()=>{
 for(const [status,code] of [[404,'not_found'],[409,'statement_changed'],[422,'invalid_input'],[429,'sync_capacity']]) {
  const proxy=createIdentityFinanceReadProxy({financeBaseUrl:'http://fin08-private:8080/',
   fetchImpl:async()=>new Response(JSON.stringify({error:'private-account',message:'private-phone-and-database-details'}),{status,headers:{'content-type':'application/json'}})});
  await assert.rejects(()=>proxy({method:'GET',url:'/v1/financial/records',authorization:session,account:merchant}),
   error=>error.status===status&&error.publicCode===code&&!error.message.includes('private'));
 }
});

test('home queue parameters cross the Identity edge for both account roles', async()=>{
  const forwarded=[];
  const proxy=createIdentityFinanceReadProxy({
    financeBaseUrl:'http://fin08-private:8080/',
    fetchImpl:async url=>{
      forwarded.push(url.pathname+url.search);
      return new Response('{"ok":true}',{headers:{'content-type':'application/json'}});
    },
  });
  const read=(account,url)=>proxy({method:'GET',url,account,authorization:session});
  const valid=['/v1/financial/snapshot?home_sections=1',
    '/v1/financial/changes?after=signed-cursor&wait=10&home_sections=1',
    '/v1/financial/queue?bucket=needs_action&kind=activities&limit=50',
    '/v1/financial/queue?bucket=relationships&limit=50'];
  for(const account of [merchant,customer])
    for(const url of valid) assert.deepEqual(await read(account,url),{ok:true});
  for(const url of ['/v1/financial/snapshot?home_sections=2',
    '/v1/financial/contacts?home_sections=1',
    '/v1/financial/snapshot?home_sections=1&home_sections=1',
    '/v1/financial/queue?kind=unrecognized',
    '/v1/financial/records?kind=activities'])
    await assert.rejects(()=>read(merchant,url),{status:400});
  assert.deepEqual(forwarded,[...valid,...valid]);
});

test('report parameters are forwarded only for a scoped financial records report', async () => {
  const seen = [];
  const read = createIdentityFinanceReadProxy({
    financeBaseUrl: 'http://finance/',
    fetchImpl: async url => {
      seen.push(url.pathname + url.search);
      return Response.json({ items: [] });
    },
  });
  const request = url => read({ method:'GET', url, authorization:session, account:customer });
  const path = '/v1/financial/records?report=1&from=2026-12-01&to=2026-12-13&report_version=123';
  await request(path);
  for (const invalid of [
    '/v1/financial/contacts?report=1', '/v1/financial/records?report_version=123',
    path + '&report=1', path + '&report_version=456', '/v1/financial/records?report=1&report_version=x',
  ]) {
    await assert.rejects(() => request(invalid), { status:400 });
  }
  assert.deepEqual(seen, [path]);
});
