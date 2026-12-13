import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApi } from '../src/http.mjs';

const merchant={id:'merchant-A',role:'merchant'};
const customer={id:'customer-B',role:'customer'};
const identity={id:'identity-service',role:'identity_service'};
const store={
  createContact:async(a,b)=>({merchant:a.id,name:b.name}),
  createClaim:async(a,b,key)=>({claim:{merchant:a.id,currency:b.currency,amount:b.amount,key},replayed:false}),
  claimsInbox:async(a)=>({items:[{claim_id:'previous-claim',customer:a.id}],next_cursor:null}),
  listCustomerRelationships:async(a)=>({items:[{relationship_id:'relation',customer:a.id}],next_cursor:null}),
  listMerchantRelationships:async(a)=>({items:[{relationship_id:'relation',merchant:a.id}],next_cursor:null}),
  decideClaim:async(a,id,b)=>({customer:a.id,claim_id:id,decision:b.decision,ledger_posted:false}),
  listContacts:async(a)=>({items:[{contact_id:'sample',merchant:a.id}],next_cursor:null}),
  listContactClaims:async(a,id)=>({items:[{claim_id:'x',contact_id:id,merchant:a.id}],next_cursor:null}),
  summary:async(a)=>({currencies:[],merchant:a.id}),
  amendments:{
    requestHistorical:async(actor,id,body,key)=>({actor:actor.id,id,amount:body.proposed_amount,key,status:'pending',replayed:false}),
    requestOperation:async(actor,rid,oid,body,key)=>({actor:actor.id,rid,oid,status:'pending',replayed:false}),
    decideMerchant:async(actor,id,body)=>({actor:actor.id,id,decision:body.decision,status:'accepted'}),
    list:async(actor)=>({items:[{actor:actor.id}],next_cursor:null})
  },
  storefront:{
    merchant:async(actor)=>({merchant_id:actor.id,store_name:'store',ads:[],media:[]}),
    save:async(actor,body)=>({merchant_id:actor.id,store_name:body.store_name||'',is_open:body.is_open===true,ads:body.ads||[],media:body.media||[]}),
    customer:async(actor,merchantId)=>({merchant_id:merchantId,store_name:'store',customer:actor.id,ads:[],media:[]}),
    listPublic:async(actor,opts)=>({items:[{merchant_id:'merchant-A',store_name:'store',is_open:true,accepts_bookings:true}],next_cursor:null}),
    publicDetail:async(actor,merchantId)=>({merchant_id:merchantId,store_name:'store',ads:[],media:[]})
  },
  bookings:{
    arrivals:async(actor,limit)=>({scope:'booking_arrivals',items:[],actor:actor.id,limit}),
    settings:async(actor)=>({merchant_id:actor.id,enabled:false}),
    customerMerchantSettings:async(actor,merchantId)=>({merchant_id:merchantId,enabled:true}),
    updateSettings:async(actor,body)=>({merchant_id:actor.id,...body}),
    listMerchant:async(actor,opts)=>({items:[{booking_id:'merchant-booking',merchant_id:actor.id,day:opts.day}],next_cursor:null}),
    createMerchant:async(actor,body,key)=>({booking:{booking_id:'merchant-booking',merchant_id:actor.id,customer_id:body.customer_id,key},replayed:false}),
    updateMerchantStatus:async(actor,id,body)=>({booking_id:id,merchant_id:actor.id,status:body.status}),
    listCustomer:async(actor)=>({items:[{booking_id:'customer-booking',customer_id:actor.id}],next_cursor:null}),
    createCustomer:async(actor,body,key)=>({booking:{booking_id:'customer-booking',customer_id:actor.id,merchant_id:body.merchant_id,key},replayed:false}),
    cancelCustomer:async(actor,id)=>({booking_id:id,customer_id:actor.id,status:'cancelled'})
  },
  verifyPhone:async()=>({linked:true,conflict:false})
};
const withApi=async(actor,action)=>{
 const server=createApi({store,verify:()=>actor});
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 try{return await action(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise(r=>server.close(r));}
};
const request=(base,path,options)=>fetch(`${base}${path}`,options);
const post=(data,headers={})=>({method:'POST',headers:{'content-type':'application/json',...headers},body:JSON.stringify(data)});
test('role separation: merchants cannot access previous claim inbox',async()=>{
 await withApi(merchant,async base=>{
  const r=await request(base,'/v1/customer/previous-claims'); assert.equal(r.status,403);
 });
});
test('customer inbox is derived from authenticated actor, not URL/customer ID',async()=>{
 await withApi(customer,async base=>{
  const r=await request(base,'/v1/customer/previous-claims?customer_id=attacker');
  assert.equal(r.status,200);
  assert.equal((await r.json()).items[0].customer,'customer-B');
 });
});
test('merchant claim requires JSON and does not perform automatic ledger posting',async()=>{
 await withApi(merchant,async base=>{
  const r=await request(base,'/v1/merchant/claims',post({contact_id:'some',currency:'YER',amount:'2500'}, {'Idempotency-Key':'claim-01-unique'}));
  assert.equal(r.status,201);
  const obj=await r.json();assert.equal(obj.merchant,'merchant-A');assert.equal(obj.ledger_posted,undefined);
 });
});
test('identity-only phone proof endpoint cannot be called as merchant or customer',async()=>{
 for(const actor of [merchant,customer]) await withApi(actor,async base=>{
  const r=await request(base,'/v1/internal/verified-phones',post({phone:'771234567'}));assert.equal(r.status,403);
 });
 await withApi(identity,async base=>{
  const r=await request(base,'/v1/internal/verified-phones',post({customer_id:'C',phone:'771234567',proof_reference:'otp-1'}));assert.equal(r.status,200);
 });
});
test('unauthenticated access is denied even with correct route',async()=>{
 await withApi(null,async base=>{
  const r=await request(base,'/v1/customer/previous-claims');assert.equal(r.status,403);
 });
});

test('merchant relationship list is scoped to the authenticated merchant only',async()=>{
  await withApi(merchant,async base=>{
    const r=await request(base,'/v1/merchant/relationships?merchant_id=attacker');
    assert.equal(r.status,200);
    assert.equal((await r.json()).items[0].merchant,'merchant-A');
  });
  await withApi(customer,async base=>{
    const r=await request(base,'/v1/merchant/relationships');assert.equal(r.status,403);
  });
});
test('merchant restoration list is scoped to verified actor and restricted to merchant role',async()=>{
  await withApi(merchant,async base=>{
    const r=await request(base,'/v1/merchant/contacts?merchant_id=attacker');
    assert.equal(r.status,200);
    assert.equal((await r.json()).items[0].merchant,'merchant-A');
    const detail=await request(base,'/v1/merchant/contacts/sample/claims');
    assert.equal(detail.status,200);
  });
  await withApi(customer,async base=>{
    const r=await request(base,'/v1/merchant/contacts');assert.equal(r.status,403);
    const detail=await request(base,'/v1/merchant/contacts/sample/claims');assert.equal(detail.status,403);
  });
});


test('relationship inbox belongs to authenticated customer, never merchant',async()=>{
  await withApi(customer,async base=>{
    const r=await request(base,'/v1/customer/relationships?customer_id=someone-else');
    assert.equal(r.status,200);
    assert.equal((await r.json()).items[0].customer,'customer-B');
  });
  await withApi(merchant,async base=>{
    const r=await request(base,'/v1/customer/relationships');assert.equal(r.status,403);
  });
});

test('FIN-15 route ownership: only verified customer requests changes and only merchant responds',async()=>{
  const claimId='11111111-1111-4111-8111-111111111111';
  const amendId='22222222-2222-4222-8222-222222222222';
  const body={proposed_amount:'25.0001',reason:'Wrong quantity',customer_id:'spoofed'};
  await withApi(merchant,async base=>{
    const r=await request(base,'/v1/customer/previous-claims/'+claimId+'/amendments',
      post(body,{'Idempotency-Key':'fin15-test-request-01'}));
    assert.equal(r.status,403);
    const accepted=await request(base,'/v1/merchant/amendments/'+amendId+'/decision',
      post({decision:'accept'}));
    assert.equal(accepted.status,200);
    assert.equal((await accepted.json()).actor,merchant.id);
  });
  await withApi(customer,async base=>{
    const r=await request(base,'/v1/customer/previous-claims/'+claimId+'/amendments',
      post(body,{'Idempotency-Key':'fin15-test-request-01'}));
    assert.equal(r.status,201);
    const payload=await r.json();
    assert.equal(payload.actor,customer.id);
    assert.equal(payload.amount,'25.0001');
    assert.equal(payload.key,'fin15-test-request-01');
    const forbidden=await request(base,'/v1/merchant/amendments/'+amendId+'/decision',
      post({decision:'accept'}));
    assert.equal(forbidden.status,403);
    const inbox=await request(base,'/v1/customer/amendments');
    assert.equal(inbox.status,200);
    assert.equal((await inbox.json()).items[0].actor,customer.id);
  });
  await withApi(null,async base=>{
    const r=await request(base,'/v1/customer/previous-claims/'+claimId+'/amendments',
      post(body,{'Idempotency-Key':'fin15-test-request-01'}));
    assert.equal(r.status,403);
  });
});

test('booking routes are merchant/customer scoped and never expose financial posting',async()=>{
  const booking={customer_id:'customer-1',item:'قات',bundles:2,
    booking_day:'2026-12-02',pickup_time:'11:00'};
  await withApi(merchant,async base=>{
    const settings=await request(base,'/v1/merchant/booking-settings');
    assert.equal(settings.status,200);
    const updated=await request(base,'/v1/merchant/booking-settings',
      post({enabled:true,all_day:true}));
    assert.equal(updated.status,200);
    assert.equal((await updated.json()).enabled,true);
    const created=await request(base,'/v1/merchant/bookings',
      post(booking,{'Idempotency-Key':'booking-merchant-01'}));
    assert.equal(created.status,201);
    const payload=await created.json();
    assert.equal(payload.merchant_id,merchant.id);
    assert.equal(payload.key,'booking-merchant-01');
    assert.equal(payload.ledger_posted,undefined);
    const list=await request(base,'/v1/merchant/bookings?day=2026-12-02');
    assert.equal(list.status,200);
    assert.equal((await list.json()).items[0].booking_id,'merchant-booking');
    const moved=await request(base,'/v1/merchant/bookings/merchant-booking/status',
      post({status:'confirmed'}));
    assert.equal(moved.status,200);
    assert.equal((await moved.json()).status,'confirmed');
    assert.equal((await request(base,'/v1/customer/bookings')).status,403);
    assert.equal((await request(base,
      '/v1/customer/merchants/merchant-A/booking-settings')).status,403);
  });
  await withApi(customer,async base=>{
    const merchantSettings=await request(base,
      '/v1/customer/merchants/merchant-A/booking-settings');
    assert.equal(merchantSettings.status,200);
    assert.equal((await merchantSettings.json()).merchant_id,'merchant-A');
    const created=await request(base,'/v1/customer/bookings',
      post({merchant_id:'merchant-A',...booking},{'Idempotency-Key':'booking-customer-01'}));
    assert.equal(created.status,201);
    assert.equal((await created.json()).customer_id,customer.id);
    const list=await request(base,'/v1/customer/bookings');
    assert.equal(list.status,200);
    assert.equal((await list.json()).items[0].booking_id,'customer-booking');
    const cancelled=await request(base,'/v1/customer/bookings/customer-booking/cancel',
      post({}));
    assert.equal(cancelled.status,200);
    assert.equal((await cancelled.json()).status,'cancelled');
    assert.equal((await request(base,'/v1/merchant/bookings?day=2026-12-02')).status,403);
    assert.equal((await request(base,'/v1/merchant/booking-settings')).status,403);
  });
});

test('booking arrivals is a read-only authenticated route for the current role', async () => {
  for (const [actor, wrong] of [[merchant, 'customer'], [customer, 'merchant']]) {
    await withApi(actor, async base => {
      const response = await request(base, '/v1/' + actor.role + '/booking-arrivals?limit=10&actor_id=ignored');
      assert.equal(response.status, 200);
      assert.equal(response.headers.get('cache-control'), 'no-store');
      const payload = await response.json();
      assert.equal(payload.actor, actor.id);
      assert.equal(payload.limit, '10');
      assert.equal((await request(base, '/v1/' + wrong + '/booking-arrivals')).status, 403);
      assert.equal((await request(base, '/v1/' + actor.role + '/booking-arrivals', post({}))).status, 404);
    });
  }
  await withApi(null, async base => assert.equal(
    (await request(base, '/v1/customer/booking-arrivals')).status, 403));
});

test('storefront reads/writes are role-scoped and never expose another merchant', async () => {
  await withApi(merchant, async base => {
    const own = await request(base, '/v1/merchant/storefront');
    assert.equal(own.status, 200);
    assert.equal((await own.json()).merchant_id, 'merchant-A');

    const saved = await request(base, '/v1/merchant/storefront', post({
      store_name: 'متجر أ', is_open: true,
      ads: [{ title: 'عرض' }], media: [],
    }));
    assert.equal(saved.status, 200);
    const payload = await saved.json();
    assert.equal(payload.store_name, 'متجر أ');
    assert.equal(payload.is_open, true);

    const customerRoute = await request(base,
      '/v1/customer/merchants/merchant-A/storefront');
    assert.equal(customerRoute.status, 403);
  });
  await withApi(customer, async base => {
    const visible = await request(base,
      '/v1/customer/merchants/merchant-A/storefront');
    assert.equal(visible.status, 200);
    assert.equal((await visible.json()).customer, 'customer-B');

    const merchantRoute = await request(base, '/v1/merchant/storefront');
    assert.equal(merchantRoute.status, 403);
    const write = await request(base, '/v1/merchant/storefront',
      post({ store_name: 'spoofed' }));
    assert.equal(write.status, 403);
  });
});

test('public store directory is customer-only and returns summaries', async () => {
  await withApi(customer, async base => {
    const list = await request(base, '/v1/customer/stores?limit=10');
    assert.equal(list.status, 200);
    const payload = await list.json();
    assert.equal(payload.items[0].merchant_id, 'merchant-A');
    assert.equal(payload.items[0].accepts_bookings, true);

    const detail = await request(base, '/v1/customer/stores/merchant-A');
    assert.equal(detail.status, 200);
    assert.equal((await detail.json()).merchant_id, 'merchant-A');

    const invalidLimit = await request(base, '/v1/customer/stores?limit=0');
    assert.equal(invalidLimit.status, 422);
  });
  await withApi(merchant, async base => {
    assert.equal((await request(base, '/v1/customer/stores')).status, 403);
    assert.equal(
      (await request(base, '/v1/customer/stores/merchant-A')).status, 403);
  });
});
