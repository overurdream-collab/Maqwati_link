import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID, randomBytes } from 'node:crypto';
import { Pool } from 'pg';
import { AdminService } from '../src/admin/service.mjs';
import { Fin08Store } from '../src/store.mjs';
import { StorefrontService } from '../src/storefront.mjs';

const financeUrl = process.env.FIN08_TEST_DATABASE_URL;
const identityUrl = process.env.IDENTITY_CI_DATABASE_URL;

test(
  'admin plans, service gates, media moderation and session revocation are real and audited; ledger remains unchanged',
  { skip: !financeUrl || !identityUrl },
  async () => {
    const finance = new Pool({ connectionString: financeUrl }),
      identity = new Pool({ connectionString: identityUrl });
    const admin = new AdminService({ finance, identity });
    const store = new Fin08Store(finance, {
      cursorSecret: randomBytes(32).toString('base64url'),
    });
    const merchant = { id: randomUUID(), role: 'merchant' },
      customer = { id: randomUUID(), role: 'customer' };
    const issuer = {
      id: 'synthetic-admin-test-issuer',
      role: 'identity_service',
    };
    const phone =
      '+9677' +
      String(
        BigInt('0x' + randomBytes(6).toString('hex')) % 100000000n,
      ).padStart(8, '0');
    const actor = 'test-operator';
    try {
      await store.onboardMerchant(issuer, {
        merchant_id: merchant.id,
        verified_display_name: 'Administrative test store',
      });
      const contact = await store.createContact(merchant, {
        name: 'Administrative test customer',
        phone,
      });
      await store.verifyPhone(issuer, {
        customer_id: customer.id,
        phone,
        proof_reference: randomUUID(),
      });
      const request = await store.requestRelationship(merchant, {
        contact_id: contact.id,
      });
      await store.decideRelationship(customer, request.relationship_id, {
        decision: 'accept',
      });
      const operation = await store.ledger.createOperation(
        merchant,
        request.relationship_id,
        { type: 'debt', amount: '17.0001', currency: 'YER' },
        randomUUID(),
      );
      await store.ledger.decideOperation(
        customer,
        request.relationship_id,
        operation.operation_id,
        { decision: 'accept' },
      );
      const content = {
        store_name: 'Admin fixture',
        is_open: true,
        media: [
          {
            id: 'fixture-image',
            kind: 'image',
            mime: 'image/png',
            data_base64: Buffer.from('synthetic-image').toString('base64'),
          },
        ],
      };
      await store.storefront.save(merchant, content);
      await store.bookings.updateSettings(merchant, {
        enabled: true,
        all_day: true,
      });
      assert.equal((await store.bookings.settings(merchant)).enabled, true);
      const notVerified = await store.storefront.listPublic(customer,{limit:100});
      assert.equal(notVerified.items.find(item=>item.merchant_id===merchant.id).accepts_bookings,false);
      await admin.setMerchantContentVerification(actor, merchant.id, { verified:true, reason:'Synthetic publication and bookings verification' });
      const directory = await store.storefront.listPublic(customer, {
        limit: 100,
      });
      assert.ok(
        directory.items.some(
          (item) => item.merchant_id === merchant.id && item.accepts_bookings,
        ),
      );
      // An uncommitted flag change is visible to this test client only, keeping
      // parallel financial tests independent while exercising the real SQL.
      const isolated = await finance.connect();
      try {
        await isolated.query('BEGIN');
        await isolated.query(
          "UPDATE commercial_service_flags SET enabled=false WHERE id='bookings'",
        );
        const blocked = await new StorefrontService({
          pool: isolated,
        }).listPublic(customer, { limit: 100 });
        assert.equal(
          blocked.items.find((item) => item.merchant_id === merchant.id)
            .accepts_bookings,
          false,
        );
      } finally {
        await isolated.query('ROLLBACK');
        isolated.release();
      }
      const plan = await admin.savePlan(actor, {
        name: 'Fixture plan',
        price: '0.0001',
        currency: 'YER',
        duration_days: 30,
        services: ['bookings', 'storefront'],
        enabled: true,
        reason: 'Synthetic plan creation',
      });
      const assigned = await admin.assignPlan(actor, merchant.id, {
        plan_id: plan.id,
        reason: 'Synthetic subscription activation',
      });
      assert.equal(assigned.plan_snapshot.price, '0.0001');
      assert.equal((await store.bookings.settings(merchant)).enabled, true);
      await admin.savePlan(
        actor,
        {
          ...plan,
          services: [],
          price: '99.0000',
          reason: 'Synthetic price update',
        },
        plan.id,
      );
      const snapshot = (
        await finance.query(
          'SELECT plan_snapshot FROM merchant_subscriptions WHERE merchant_id=$1',
          [merchant.id],
        )
      ).rows[0].plan_snapshot;
      assert.deepEqual(snapshot.services, ['bookings', 'storefront']);
      assert.equal(snapshot.price, '0.0001');
      await assert.rejects(
        () =>
          admin.savePlan(actor, { ...plan, reason: 'Stale update' }, plan.id),
        { status: 409 },
      );
      await assert.rejects(
        () =>
          store.storefront.save(merchant, {
            ...content,
            media: [...content.media, { ...content.media[0], id: 'new-image' }],
          }),
        { status: 403 },
      );
      const review = (await admin.list('studio', new URLSearchParams())).items.find(
        row => row.merchant_id === merchant.id && row.item_key === 'media:fixture-image',
      );
      assert.ok(review?.review_version);
      assert.equal(review.approved, false);
      await admin.moderateMedia(actor, merchant.id, 'media:fixture-image', {
        review_version: review.review_version,
        hidden: true,
        reason: 'Synthetic content review',
      });
      assert.equal(
        (await store.storefront.publicDetail(customer, merchant.id)).media
          .length,
        0,
      );
      assert.equal((await store.storefront.merchant(merchant)).media.length, 1);
      await admin.moderateMedia(actor, merchant.id, 'media:fixture-image', {
        review_version: review.review_version,
        hidden: false,
        reason: 'Synthetic appeal accepted',
      });
      assert.equal(
        (await store.storefront.customer(customer, merchant.id)).media.length,
        1,
      );
      await admin.moderateStore(actor, merchant.id, {
        hidden: true,
        reason: 'Synthetic directory review',
      });
      await assert.rejects(
        () => store.storefront.publicDetail(customer, merchant.id),
        { status: 404 },
      );
      assert.equal(
        (
          await store.storefront.listPublic(customer, { limit: 100 })
        ).items.some((item) => item.merchant_id === merchant.id),
        false,
      );
      assert.equal(
        (await store.storefront.customer(customer, merchant.id)).merchant_id,
        merchant.id,
      );
      // Pause just this merchant. No global mutation can interfere with parallel finance tests.
      await admin.subscriptionStatus(actor, merchant.id, {
        status: 'paused',
        version: assigned.version,
        reason: 'Synthetic subscription pause',
      });
      assert.equal((await store.bookings.settings(merchant)).enabled, false);
      await assert.rejects(
        () => store.storefront.publicDetail(customer, merchant.id),
        { status: 403 },
      );
      assert.equal(
        (
          await store.ledger.balances(customer, request.relationship_id)
        ).currencies.find((c) => c.currency === 'YER').balance,
        '17.0001',
      );
      await assert.rejects(
        () =>
          admin.setService(actor, 'financial_ledger', {
            enabled: false,
            version: 1,
            reason: 'Not a commercial service',
          }),
        { status: 400 },
      );
      const flag = (await admin.services()).items.find(
        (s) => s.id === 'bookings',
      );
      await assert.rejects(
        () =>
          admin.setService(actor, 'bookings', {
            enabled: false,
            version: flag.version,
            reason: '',
          }),
        { status: 400 },
      );
      assert.equal(
        (await admin.services()).items.find((s) => s.id === 'bookings').enabled,
        true,
      );

      await identity.query(
        `INSERT INTO identity_accounts(subject,phone,role,display_name,finance_proof_reference,finance_provisioned_at)
        VALUES($1,$2,'merchant','Synthetic operator fixture',$3,now())`,
        [merchant.id, phone, randomUUID()],
      );
      await identity.query(
        `INSERT INTO identity_sessions(id,subject,role,refresh_hash,device_id,expires_at)
        VALUES($1,$2,'merchant',$3,$4,now()+interval '1 hour')`,
        [
          randomUUID(),
          merchant.id,
          randomBytes(32).toString('hex'),
          randomUUID(),
        ],
      );
      assert.equal(
        (
          await admin.revokeSessions(actor, merchant.id, {
            reason: 'Synthetic session revocation',
          })
        ).revoked,
        1,
      );
      assert.equal(
        (
          await identity.query(
            'SELECT count(*)::int AS n FROM identity_sessions WHERE subject=$1 AND revoked_at IS NULL',
            [merchant.id],
          )
        ).rows[0].n,
        0,
      );
      const audit = await admin.list(
        'audit',
        new URLSearchParams({ source: 'finance', q: actor }),
      );
      assert.ok(audit.total >= 5);
      await assert.rejects(
        () =>
          finance.query('DELETE FROM admin_audit_events WHERE actor=$1', [
            actor,
          ]),
        /immutable/,
      );
      assert.ok(
        (
          await admin.list(
            'studio',
            new URLSearchParams({ q: 'Admin fixture' }),
          )
        ).items.length >= 1,
      );
      assert.ok((await admin.overview()).merchants >= 1);
    } finally {
      await Promise.all([finance.end(), identity.end()]);
    }
  },
);
