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
