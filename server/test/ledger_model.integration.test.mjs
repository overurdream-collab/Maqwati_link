import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { Fin08Store } from '../src/store.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
const decimal = n => `${n / 10000n}.${String(n % 10000n).padStart(4, '0')}`;
const units = text => {
  const negative = text.startsWith('-');
  const [whole, fraction = ''] = text.replace('-', '').split('.');
  const value = BigInt(whole) * 10000n + BigInt(fraction.padEnd(4, '0'));
  return negative ? -value : value;
};

test('ledger agrees with independent integer model across currencies, decisions and retries',
  { skip: !url }, async () => {
    const pool = new Pool({ connectionString: url });
    const suffix = randomUUID();
    const merchant = { id: `model-m-${suffix}`, role: 'merchant' };
    const customer = { id: `model-c-${suffix}`, role: 'customer' };
    const identity = { id: 'model-test-issuer', role: 'identity_service' };
    const store = new Fin08Store(pool, { cursorSecret: 'isolated-model-test-cursor-secret-2026' });
    try {
      await store.onboardMerchant(identity, { merchant_id: merchant.id, verified_display_name: 'Model shop' });
      const phone = '+9677' + String(BigInt('0x' + suffix.replaceAll('-', '').slice(0, 12)) % 100000000n).padStart(8, '0');
      const contact = await store.createContact(merchant, { name: 'Model customer', phone });
      await store.verifyPhone(identity, { customer_id: customer.id, phone, proof_reference: suffix });
      const request = await store.requestRelationship(merchant, { contact_id: contact.id });
      await store.decideRelationship(customer, request.relationship_id, { decision: 'accept' });
      const expected = { YER: 0n, SAR: 0n, USD: 0n };
      let seed = 20261206;
      const random = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed; };
      for (let index = 0; index < 36; index++) {
        const currency = ['YER', 'SAR', 'USD'][random() % 3];
        const amount = BigInt(random() % 1000000 + 1);
        const type = (random() >>> 16) % 2 === 0 ? 'debt' : 'payment';
        const creator = type === 'debt' || index % 2 === 0 ? merchant : customer;
        const reviewer = creator === merchant ? customer : merchant;
        const body = { type, currency, amount: decimal(amount) };
        const key = `model-${suffix}-${index}`;
        const operation = await store.ledger.createOperation(creator, request.relationship_id, body, key);
        const duplicate = await store.ledger.createOperation(creator, request.relationship_id, body, key);
        assert.equal(duplicate.operation_id, operation.operation_id);
        await assert.rejects(() => store.ledger.decideOperation(creator, request.relationship_id,
          operation.operation_id, { decision: 'accept' }), { status: 403 });
        const receipt = creator === merchant && type === 'payment';
        const decision = receipt || index % 4 !== 0 ? 'accept' : 'reject';
        if(receipt){
          assert.equal(operation.status, 'approved');
          assert.equal(operation.approval_method, 'merchant_receipt');
          assert.equal(operation.ledger_posted, true);
          assert.equal(duplicate.ledger_posted, true);
          await assert.rejects(() => store.ledger.decideOperation(reviewer, request.relationship_id,
            operation.operation_id, { decision }), { status: 409 });
        }else{
          assert.equal(operation.status, 'pending');
          await store.ledger.decideOperation(reviewer, request.relationship_id, operation.operation_id, { decision });
          await store.ledger.decideOperation(reviewer, request.relationship_id, operation.operation_id, { decision });
        }
        if (decision === 'accept') expected[currency] += type === 'debt' ? amount : -amount;
        for (const actor of [merchant, customer]) {
          const balances = (await store.ledger.balances(actor, request.relationship_id)).currencies;
          for (const code of Object.keys(expected)) {
            assert.equal(units(balances.find(row => row.currency === code)?.balance ?? '0'), expected[code],
              `step ${index} ${actor.role} ${code}`);
          }
        }
      }
    } finally { await pool.end(); }
  });
