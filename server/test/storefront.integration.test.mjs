import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { Fin08Store } from '../src/store.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
test('storefront persists across store instances and enforces approved relationship visibility',
  { skip: !url }, async () => {
    const pool = new Pool({ connectionString: url });
    const suffix = randomUUID();
    const store = new Fin08Store(pool, { cursorSecret: 'isolated-storefront-test-cursor-key' });
    const merchant = { id: `store-m-${suffix}`, role: 'merchant' };
    const customer = { id: `store-c-${suffix}`, role: 'customer' };
    const stranger = { id: `store-x-${suffix}`, role: 'customer' };
    const identity = { id: 'store-test-issuer', role: 'identity_service' };
    try {
      await store.onboardMerchant(identity, { merchant_id: merchant.id, verified_display_name: 'Store test' });
      const phone = '+9677' + String(BigInt('0x' + suffix.replaceAll('-', '').slice(0, 12)) % 100000000n).padStart(8, '0');
      const contact = await store.createContact(merchant, { name: 'Store customer', phone });
      await store.verifyPhone(identity, { customer_id: customer.id, phone, proof_reference: suffix });
      const pending = await store.requestRelationship(merchant, { contact_id: contact.id });
      await assert.rejects(() => store.storefront.customer(customer, merchant.id), { status: 404 });
      await store.decideRelationship(customer, pending.relationship_id, { decision: 'accept' });
      const saved = await store.storefront.save(merchant, {
        store_name: 'متجر اختبار', is_open: true,
        location_url: 'https://maps.example.com/store',
        ads: [{ title: 'عرض اختبار', body: 'نص العرض' }],
      });
      const restored = new Fin08Store(pool, { cursorSecret: 'isolated-storefront-test-cursor-key' });
      const visible = await restored.storefront.customer(customer, merchant.id);
      assert.equal(visible.store_name, saved.store_name);
      assert.equal(visible.is_open, true);
      assert.deepEqual(visible.ads, saved.ads);
      await assert.rejects(() => restored.storefront.customer(stranger, merchant.id), { status: 404 });
      const movements = await pool.query('SELECT count(*)::int AS n FROM financial_movements WHERE merchant_id=$1', [merchant.id]);
      assert.equal(movements.rows[0].n, 0);
    } finally { await pool.end(); }
  });

test('buyers see only assets approved for the exact storefront inventory, never stale reviews', { skip: !url }, async () => {
  const pool = new Pool({ connectionString: url });
  const { AdminService } = await import('../src/admin/service.mjs');
  const { createHash } = await import('node:crypto');
  const store = new Fin08Store(pool, { cursorSecret: 'isolated-media-review-cursor-secret' });
  const admin = new AdminService({ finance: pool, identity: pool });
  const m = { id: randomUUID(), role: 'merchant' };
  const c = { id: randomUUID(), role: 'customer' };
  const identity = { id: 'review-gate-test', role: 'identity_service' };
  const marker = 'media-review-' + m.id;
  const img = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+yDZsAAAAASUVORK5CYII=';
  const input = { store_name: marker, banner_mime: 'image/png', banner_base64: img,
    ads: [{ title: 'Illustrated', image_mime: 'image/png', image_base64: img }, { title: 'Text only' }],
    media: [{id:'picture', kind:'image', mime:'image/png', data_base64:img},
      {id:'clip', kind:'video', mime:'video/mp4', data_base64:Buffer.from('synthetic-video-test-only').toString('base64')}],
  };
  try {
    await store.onboardMerchant(identity, {merchant_id:m.id,verified_display_name:'Review test'});
    const phone = '+9677' + String(BigInt('0x' + m.id.replaceAll('-', '').slice(0, 12)) % 100000000n).padStart(8, '0');
    const contact = await store.createContact(m,{name:'Synthetic buyer',phone});
    await store.verifyPhone(identity,{customer_id:c.id,phone,proof_reference:m.id});
    const rel = await store.requestRelationship(m,{contact_id:contact.id});
    await store.decideRelationship(c,rel.relationship_id,{decision:'accept'});
    await store.storefront.save(m,input);
    const adkey = 'ad:' + createHash('sha256').update(img).digest('hex');
    const pages = async () => [await store.storefront.publicDetail(c,m.id), await store.storefront.customer(c,m.id)];
    const checkHidden = async () => {
      for (const page of await pages()) {
        assert.equal(page.banner,null);
        assert.deepEqual(page.media,[]);
        assert.deepEqual(page.ads.map(ad=>ad.title),['Text only']);
      }
    };
    await pool.query("INSERT INTO admin_media_moderation(merchant_id,item_key,hidden,reason) VALUES($1,'banner',false,'legacy visibility only')",[m.id]);
    await checkHidden();
    const list = async () => (await admin.list('studio',new URLSearchParams({q:marker}))).items;
    const initial = await list();
    assert.equal(initial.length,4);
    assert.ok(initial.every(item=>item.approved===false));
    const revision = initial[0].review_version;
    assert.equal((await admin.studioContent(m.id,'media:picture',undefined,revision)).mime,'image/png');
    assert.equal((await store.storefront.merchant(m)).media.length,2);
    await assert.rejects(admin.moderateMedia('test-admin',m.id,'media:picture',{hidden:false,reason:'Missing revision'}),{ status:400 });
    await assert.rejects(admin.moderateMedia('test-admin',m.id,'media:picture',{
      hidden:false,reason:'Unverified merchant',review_version:revision,
    }),{status:409,code:'merchant_review_required'});
    await admin.setMerchantContentVerification('test-admin',m.id,{verified:true,reason:'Synthetic verification'});
    await checkHidden();
    for (const item_key of ['banner','media:picture','media:clip',adkey])
      await admin.moderateMedia('test-admin',m.id,item_key,{hidden:false,reason:'Reviewed exact submission',review_version:revision});
    for (const page of await pages()) {
      assert.equal(page.banner.base64,img);
      assert.deepEqual(page.media.map(item=>item.id),['picture','clip']);
      assert.equal(page.ads.length,2);
    }
    await admin.setMerchantContentVerification('test-admin',m.id,{verified:false,reason:'Synthetic verification revoked'});
    await checkHidden();
    await admin.setMerchantContentVerification('test-admin',m.id,{verified:true,reason:'Synthetic verification renewed'});
    await checkHidden();
    await store.storefront.save(m,{...input,is_open:true});
    assert.equal((await list())[0].review_version,revision);
    await store.storefront.save(m,{...input,media:[{...input.media[0],caption:'Replacement'},input.media[1]]});
    await checkHidden();
    await assert.rejects(admin.studioContent(m.id,'media:picture',undefined,revision),{status:409});
    await assert.rejects(admin.moderateMedia('test-admin',m.id,'media:picture',{
      hidden:false,reason:'Stale approval must be refused',review_version:revision,
    }),{status:409});
    const latest = (await list())[0].review_version;
    await admin.moderateMedia('test-admin',m.id,'media:picture',{hidden:true,reason:'Declined',review_version:latest});
    await checkHidden();
    await store.storefront.save(m,input);
    await checkHidden();
    assert.equal((await pool.query('SELECT count(*)::int AS n FROM financial_movements WHERE merchant_id=$1',[m.id])).rows[0].n,0);
  } finally { await store.financialCycle.close(); await pool.end(); }
});
