import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { createApi } from '../src/http.mjs';
import { createIdentityFinanceReadProxy } from '../src/identity_fin08_read_proxy.mjs';
import { Fin08Store } from '../src/store.mjs';

const url=process.env.FIN08_TEST_DATABASE_URL;
test('authenticated inbox keeps own read notices, real booking history and financial events across pages', {skip:!url}, async () => {
  const pool=new Pool({connectionString:url});
  const merchant={id:randomUUID(),role:'merchant'}, customer={id:randomUUID(),role:'customer'};
  const stranger={id:randomUUID(),role:'customer'}, admin={id:randomUUID(),role:'admin'};
  const identity={id:'inbox-synthetic-identity',role:'identity_service'};
  const store=new Fin08Store(pool,{cursorSecret:'test-inbox-hmac-'+'x'.repeat(40),privacySecret:'a'.repeat(64)});
  const tokens=Object.fromEntries(Object.entries({merchant,customer,stranger,admin}).map(([name,actor])=>['Bearer '+name,actor]));
  const server=createApi({store,verify:header=>tokens[header]??null});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const base='http://127.0.0.1:'+server.address().port;
  const endpoint=base+'/v1/notifications/inbox';
  const proxy=createIdentityFinanceReadProxy({financeBaseUrl:base,fetchImpl:fetch});
  const throughIdentity=(account,path)=>proxy({
    method:'GET',url:path,authorization:'Bearer '+Object.keys(tokens)
      .find(key=>tokens[key]===account).slice(7),account,
  });
  const snapshot=account=>throughIdentity(account,'/v1/financial/snapshot?home_sections=1');
  const read=(who,query='')=>fetch(endpoint+query,{headers:{Authorization:'Bearer '+who}});
  try {
    const phone='+96772'+String(Math.floor(Math.random()*1e7)).padStart(7,'0');
    await store.onboardMerchant(identity,{merchant_id:merchant.id,verified_display_name:'Synthetic merchant'});
    // Verify the customer first, then save their phone as the QR action does.
    await store.verifyPhone(identity,{customer_id:customer.id,phone,proof_reference:randomUUID()});
    const cursors=new Map();
    for (const who of [merchant,customer]) {
      const before=await snapshot(who);
      assert.equal(before.queue_counts.relationships,'0');
      cursors.set(who,before.change_cursor);
    }
    const contact=await store.createContact(merchant,{name:'Hidden name',phone});
    const request=await store.requestRelationship(merchant,{contact_id:contact.id});
    for (const who of [merchant,customer]) {
      const after=await throughIdentity(who,'/v1/financial/changes?wait=0&home_sections=1&after='+
        encodeURIComponent(cursors.get(who)));
      assert.ok(after.events.length>0);
      assert.equal(after.queue_counts.relationships,'1');
      assert.equal(after.home_queues.relationships.items[0].id,request.relationship_id);
      const queue=await throughIdentity(who,'/v1/financial/queue?bucket=relationships&limit=50');
      assert.equal(queue.items.length,1);
      assert.equal(queue.items[0].next_actor,'customer');
    }
    assert.equal((await snapshot(stranger)).queue_counts.relationships,'0');
    const pendingNotices=(await (await read('customer')).json()).items;
    assert.equal(pendingNotices.filter(n=>n.title==='وصل طلب ارتباط جديد').length,1);
    assert.equal((await (await read('merchant')).json()).items.some(n=>n.title==='وصل طلب ارتباط جديد'),false);
    await store.decideRelationship(customer,request.relationship_id,{decision:'accept'});
    for (const who of [merchant,customer])
      assert.equal((await snapshot(who)).queue_counts.relationships,'0');
    await store.createClaim(merchant,{contact_id:contact.id,amount:'9876.0001',currency:'YER',type:'debt'},randomUUID());
    await store.bookings.updateSettings(merchant,{enabled:true,all_day:true,opens_at_minute:0,closes_at_minute:1439});
    const day=new Date(Date.now()+86400000*3).toISOString().slice(0,10);
    const { booking }=await store.bookings.createCustomer(customer,{
      merchant_id:merchant.id,item:'Private booking item',bundles:1,booking_day:day,pickup_time:'11:00',
    },randomUUID());
    await store.bookings.updateMerchantStatus(merchant,booking.booking_id,{status:'confirmed'});
    await store.bookings.updateMerchantStatus(merchant,booking.booking_id,{status:'preparing'});
    await store.bookings.updateMerchantStatus(merchant,booking.booking_id,{status:'ready'});
    await pool.query(`INSERT INTO subscription_notifications
      (id,subject,account_type,kind,message,read_at)
      VALUES($1,$2,'customer','fixture','subscription history',now())`,[randomUUID(),customer.id]);
    await pool.query(`INSERT INTO engagement_notifications
      (id,account_type,owner_hash,source_event,kind,message,read_at)
      VALUES($1,'customer',$2,$3,'feedback','engagement history',now())`,
      [randomUUID(),store.engagement.owner(customer),randomUUID()]);
    await pool.query(`INSERT INTO subscription_account_profiles(subject,account_type,registered_at,phone)
      VALUES($1,'customer',now(),$2) ON CONFLICT(subject,account_type) DO UPDATE SET phone=excluded.phone`,[customer.id,phone]);
    await pool.query(`INSERT INTO staff_memberships
      (id,merchant_id,phone,name,role_key,permissions,status)
      VALUES($1,$2,$3,'Hidden employee','cashier','[]','invited')`,[randomUUID(),merchant.id,phone]);

    assert.ok((await read('anonymous')).status>=400);
    assert.equal((await read('admin')).status,403);
    const strangerInbox=await (await read('stranger')).json();
    assert.deepEqual(strangerInbox.items,[]);
    const firstResponse=await read('customer','?limit=1');
    assert.equal(firstResponse.status,200);
    assert.equal(firstResponse.headers.get('cache-control'),'no-store');
    const first=await firstResponse.json();
    assert.equal(first.items.length,1);
    assert.ok(first.next_cursor);
    const stolenCursor='?cursor='+encodeURIComponent(first.next_cursor);
    assert.equal((await read('stranger',stolenCursor)).status,422);
    assert.equal((await read('merchant',stolenCursor)).status,422);

    const all=await (await read('customer')).json();
    assert.deepEqual([...new Set(all.items.map(x=>x.source))].sort(),
      ['booking','engagement','financial','staff','subscription']);
    assert.deepEqual(all.items.filter(x=>x.source==='booking').map(x=>x.message),[
      'الحجز جاهز للاستلام.','الحجز قيد التجهيز.','تم تأكيد الحجز.',
    ]);
    assert.equal(new Set(all.items.map(x=>x.id)).size,all.items.length);
    const next=await (await read('customer',stolenCursor)).json();
    assert.deepEqual([...first.items,...next.items],all.items);
    const merchantInbox=await (await read('merchant')).json();
    assert.deepEqual(merchantInbox.items.filter(x=>x.source==='booking').map(x=>x.message),
      ['وصل طلب حجز.']);
    assert.ok(!JSON.stringify(all).includes(phone));
    assert.ok(!JSON.stringify(all).includes('9876'));
    assert.ok(!JSON.stringify(all).includes('Private booking item'));
    assert.ok(!JSON.stringify(all).includes('Hidden employee'));
  } finally {
    await new Promise(resolve=>server.close(resolve));
    await store.financialCycle.close();
    await pool.end();
  }
});
