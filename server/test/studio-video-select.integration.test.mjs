import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { Pool } from 'pg';
import { createApi } from '../src/http.mjs';
import { createIdentityFinanceReadProxy } from '../src/identity_fin08_read_proxy.mjs';
import { Fin08Store } from '../src/store.mjs';
import { ApiError } from '../src/validation.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
test('Studio transfer: omit video at preview and return one chosen video after authorization',
  { skip: !url, timeout: 30_000 }, async () => {
  const pool = new Pool({ connectionString: url });
  const suffix = randomUUID();
  const merchant = { id: `studio-m-${suffix}`, role: 'merchant' };
  const customer = { id: `studio-c-${suffix}`, role: 'customer' };
  const stranger = { id: `studio-x-${suffix}`, role: 'customer' };
  const identity = { id: 'studio-test-issuer', role: 'identity_service' };
  const actors = new Map([['Bearer connected-fixture', customer], ['Bearer other-fixture', stranger]]);
  const store = new Fin08Store(pool, { cursorSecret: 'isolated-studio-transfer-test-key' });
  const app = createApi({
    store,
    verify(auth) {
      const actor = actors.get(auth);
      if (!actor) throw new ApiError(401, 'unauthorized', 'Sign in required');
      return actor;
    },
  });
  try {
    app.listen(0, '127.0.0.1');
    await once(app, 'listening');
    const origin = `http://127.0.0.1:${app.address().port}/`;
    const proxy = createIdentityFinanceReadProxy({ financeBaseUrl: origin, fetchImpl: fetch });
    const path = `/v1/customer/merchants/${merchant.id}/storefront`;
    const read = (target, account = customer) => proxy({
      method: 'GET', url: target, account,
      authorization: account === customer ? 'Bearer connected-fixture' : 'Bearer other-fixture',
    });
    await store.onboardMerchant(identity, { merchant_id: merchant.id, verified_display_name: 'Studio fixture' });
    const phone = '+9677' + String(BigInt('0x' + suffix.replaceAll('-', '').slice(0, 12)) % 100000000n).padStart(8, '0');
    const contact = await store.createContact(merchant, { name: 'Studio fixture', phone });
    await store.verifyPhone(identity, { customer_id: customer.id, phone, proof_reference: suffix });
    const pending = await store.requestRelationship(merchant, { contact_id: contact.id });
    const chosen = Buffer.alloc(2_000_000, 97).toString('base64');
    const other = Buffer.alloc(3_000_000, 98).toString('base64');
    await store.storefront.save(merchant, {
      store_name: 'استوديو الاختبار',
      media: [
        { id: 'clip-a', kind: 'video', mime: 'video/mp4', data_base64: chosen, caption: 'المقطع الأول' },
        { id: 'clip-b', kind: 'video', mime: 'video/mp4', data_base64: other },
      ],
    });
    await assert.rejects(() => read(path + '?video_id=clip-a'), { status: 404 });
    await store.decideRelationship(customer, pending.relationship_id, { decision: 'accept' });
    const prior = await read(path);
    assert.deepEqual(prior.media.map(row => row.data_base64.length), [chosen.length, other.length]);
    const metadata = await read(path + '?videos=metadata');
    assert.equal(metadata.media.length, 2);
    assert.ok(metadata.media.every(row => row.download_deferred && !Object.hasOwn(row, 'data_base64')));
    const one = await read(path + '?video_id=clip-a');
    assert.deepEqual(Object.keys(one).sort(), ['data_base64', 'id', 'kind', 'mime']);
    assert.equal(one.id, 'clip-a');
    assert.equal(one.data_base64, chosen);
    const size = x => Buffer.byteLength(JSON.stringify(x));
    assert.ok(size(metadata) < 1000);
    assert.ok(size(one) < size(prior) / 2);
    console.log(`STUDIO_TRANSFER legacy=${size(prior)} metadata=${size(metadata)} chosen=${size(one)} chosen_decoded=${Buffer.from(one.data_base64,'base64').length}`);
    assert.equal((await fetch(origin.slice(0, -1) + path + '?video_id=clip-a')).status, 401);
    await assert.rejects(() => read(path + '?video_id=clip-a', stranger), { status: 404 });
    await assert.rejects(() => read(path + '?videos=metadata&video_id=clip-a'), { status: 400 });
    await assert.rejects(() => read(`/v1/customer/stores/${merchant.id}?video_id=clip-a`), { status: 400 });
    await pool.query('INSERT INTO admin_media_moderation (merchant_id,item_key,hidden,reason) VALUES ($1,$2,true,$3)',
      [merchant.id, 'media:clip-a', 'isolated review']);
    await assert.rejects(() => read(path + '?video_id=clip-a'), { status: 404 });
    assert.deepEqual((await read(path + '?videos=metadata')).media.map(row => row.id), ['clip-b']);
    const movements = await pool.query('SELECT count(*)::int AS n FROM financial_movements WHERE merchant_id=$1', [merchant.id]);
    assert.equal(movements.rows[0].n, 0);
  } finally {
    await new Promise(resolve => app.close(resolve));
    await pool.end();
  }
});
