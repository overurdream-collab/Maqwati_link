import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID, randomBytes } from 'node:crypto';
import { Pool } from 'pg';
import { Fin08Store } from '../src/store.mjs';
import { AdminService } from '../src/admin/service.mjs';
import { commercialAvailability } from '../src/commercial_policy.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
const image =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jr1cAAAAASUVORK5CYII=';
test(
  'subscription quote, private proof, canonical deposit, atomic/idempotent approval, renewal, upgrade, quotas and financial preservation',
  { skip: !url },
  async () => {
    const pool = new Pool({ connectionString: url });
    const store = new Fin08Store(pool, {
      cursorSecret: randomBytes(32).toString('hex'),
    });
    const admin = new AdminService({ finance: pool, identity: pool });
    const billing = store.subscriptions;
    const merchant = { id: randomUUID(), role: 'merchant' },
      customer = { id: randomUUID(), role: 'customer' },
      stranger = { id: randomUUID(), role: 'customer' };
    const actor = 'subscription-test-admin';
    const reason = 'تحقق اصطناعي على قاعدة معزولة';
    const planBody = {
      name: 'اختبار باقة',
      price: '12.0001',
      currency: 'YER',
      duration_days: 30,
      services: ['storefront', 'bookings', 'media_upload'],
      enabled: true,
      reason,
      limits: { customers: 1, operations: 1, daily_images: 1, active_staff: 1 },
      features: { reports: true },
    };
    const proof = (version, ref) => ({
      version,
      reference: ref,
      deposit_date: new Date().toISOString().slice(0, 10),
      receipt_mime: 'image/png',
      receipt_base64: image,
    });
    try {
      await store.onboardMerchant(
        { id: actor, role: 'identity_service' },
        {
          merchant_id: merchant.id,
          verified_display_name: 'تاجر اختبار الاشتراك',
        },
      );
      // Tiers are canonical per account type. No default prices are seeded.
      const plan = await admin.savePlan(actor, { ...planBody, tier: 'basic' });
      const customerPlan = await admin.savePlan(actor, {
        ...planBody,
        name: 'العميل',
        tier: 'basic',
        account_type: 'customer',
        services: [],
        limits: { financial_merchants: 1, browsed_stores: 1 },
      });
      assert.equal((await billing.catalog(customer)).items.length, 1);
      assert.equal((await billing.catalog(merchant)).items.length, 1);
      const bank = await billing.paymentAccount(actor, {
        provider: 'TestBank',
        recipient: randomUUID(),
        label: 'بنك اختبار',
        instructions: 'حساب اصطناعي لا يستخدم للدفع الحقيقي',
        reason,
      });
      await billing.policy(actor, {
        renewal_mode: 'append',
        upgrade_mode: 'immediate',
        version: (await billing.settings()).policy.version,
        reason,
      });
      const begin = async (user, p, kind, ref) => {
        let row = await billing.create(
          user,
          {
            plan_id: p.id,
            payment_account_id: bank.id,
            kind,
            price: '0',
            account_type: 'wrong',
          },
          randomUUID(),
        );
        row = await billing.submit(user, row.id, proof(row.version, ref));
        const d = await billing.verifyDeposit(actor, row.id, {
          version: row.version,
          reference: ref ?? randomUUID(),
          internal_reference: !ref,
          amount: p.price,
          currency: p.currency,
          deposit_date: new Date().toISOString().slice(0, 10),
          evidence: 'كشف بنك اصطناعي بعد تحقق مستقل',
          reason,
        });
        row = (await billing.mine(user)).requests.find((r) => r.id === row.id);
        return { row, d };
      };
      const key = randomUUID();
      const quote = await billing.create(
        merchant,
        { plan_id: plan.id, payment_account_id: bank.id },
        key,
      );
      assert.equal(quote.plan_snapshot.price, '12.0001');
      assert.equal(quote.account_type, 'merchant');
      assert.equal(
        (
          await billing.create(
            merchant,
            { plan_id: plan.id, payment_account_id: bank.id },
            key,
          )
        ).replayed,
        true,
      );
      await assert.rejects(
        () =>
          billing.create(
            customer,
            { plan_id: plan.id, payment_account_id: bank.id },
            randomUUID(),
          ),
        { status: 422 },
      );
      await assert.rejects(
        () => billing.submit(stranger, quote.id, proof(1, 'TEST-1')),
        { status: 404 },
      );
      assert.equal(
        (
          await pool.query(
            'SELECT receipt FROM subscription_requests WHERE id=$1',
            [quote.id],
          )
        ).rows[0].receipt,
        null,
      );
      await admin.savePlan(
        actor,
        { ...planBody, price: '99', tier: 'basic', version: plan.version },
        plan.id,
      );
      assert.equal(
        (await billing.mine(merchant)).requests[0].plan_snapshot.price,
        '12.0001',
      );
      const submitted = await billing.submit(
        merchant,
        quote.id,
        proof(1, ' test-quote '),
      );
      assert.equal(submitted.reference, 'TEST-QUOTE');
      assert.equal(submitted.receipt, undefined);
      await assert.rejects(
        () =>
          billing.approve(actor, quote.id, {
            deposit_id: randomUUID(),
            version: submitted.version,
            reason,
          }),
        { status: 404 },
      );
      const deposit = await billing.verifyDeposit(actor, quote.id, {
        version: submitted.version,
        reference: 'TEST-QUOTE',
        amount: '12.0001',
        currency: 'YER',
        deposit_date: new Date().toISOString().slice(0, 10),
        evidence: 'كشف إيداع مؤكد اصطناعي',
        reason,
      });
      const latest = (await billing.mine(merchant)).requests.find(
        (r) => r.id === quote.id,
      );
      await assert.rejects(
        () =>
          billing.approve(actor, quote.id, {
            deposit_id: deposit.id,
            version: latest.version,
            reason: '',
          }),
        { status: 422 },
      );
      assert.equal(
        (
          await pool.query(
            'SELECT status FROM subscription_deposits WHERE id=$1',
            [deposit.id],
          )
        ).rows[0].status,
        'verified',
      );
      assert.equal(
        (
          await pool.query(
            'SELECT count(*)::int n FROM account_subscription_periods WHERE request_id=$1',
            [quote.id],
          )
        ).rows[0].n,
        0,
      );
      const approvals = await Promise.all([
        billing.approve(actor, quote.id, {
          deposit_id: deposit.id,
          version: latest.version,
          reason,
        }),
        billing.approve(actor, quote.id, {
          deposit_id: deposit.id,
          version: latest.version,
          reason,
        }),
      ]);
      assert.equal(approvals.filter((r) => r.replayed).length, 1);
      assert.equal(
        (
          await pool.query(
            "SELECT count(*)::int n FROM subscription_notifications WHERE request_id=$1 AND kind='activation'",
            [quote.id],
          )
        ).rows[0].n,
        1,
      );
      assert.equal(
        (
          await pool.query(
            'SELECT count(*)::int n FROM account_subscription_periods WHERE request_id=$1',
            [quote.id],
          )
        ).rows[0].n,
        1,
      );
      await assert.rejects(
        () =>
          pool.query(
            "UPDATE subscription_deposits SET status='verified',used_by_request=NULL WHERE id=$1",
            [deposit.id],
          ),
        /immutable/i,
      );
      const other = await billing.create(
        merchant,
        { plan_id: plan.id, payment_account_id: bank.id, kind: 'renewal' },
        randomUUID(),
      );
      await assert.rejects(
        () => billing.submit(merchant, other.id, proof(1, 'test-quote')),
        { status: 409 },
      );
      await billing.cancel(merchant, other.id, { version: other.version });
      const otherCustomer = await billing.create(
        customer,
        { plan_id: customerPlan.id, payment_account_id: bank.id },
        randomUUID(),
      );
      const noRef = await billing.submit(
        customer,
        otherCustomer.id,
        proof(1, null),
      );
      const internal = await billing.verifyDeposit(actor, noRef.id, {
        version: noRef.version,
        reference: 'INTERNAL-' + randomUUID(),
        internal_reference: true,
        amount: customerPlan.price,
        currency: 'YER',
        deposit_date: new Date().toISOString().slice(0, 10),
        evidence: 'مطابقة كشف وإيداع داخلي موثق',
        reason,
      });
      const customerQuote = (await billing.mine(customer)).requests[0];
      await billing.approve(actor, customerQuote.id, {
        deposit_id: internal.id,
        version: customerQuote.version,
        reason,
      });
      assert.equal(
        (await billing.mine(customer)).subscription.status,
        'active',
      );
      const before = (await billing.mine(merchant)).subscription;
      // Quote the edited price for renewal while the original paid term stays active.
      const edited = (await admin.plans()).items.find((p) => p.id === plan.id);
      const renewal = await begin(
        merchant,
        edited,
        'renewal',
        'RENEW-' + randomUUID(),
      );
      assert.equal(
        (await billing.mine(merchant)).subscription.ends_at.toISOString(),
        before.ends_at.toISOString(),
      );
      const renewed = await billing.approve(actor, renewal.row.id, {
        deposit_id: renewal.d.id,
        version: renewal.row.version,
        reason,
      });
      assert.equal(
        renewed.starts_at.toISOString(),
        before.ends_at.toISOString(),
      );
      assert.equal(
        Math.round((renewed.ends_at - renewed.starts_at) / 86400000),
        30,
      );
      const gold = await admin.savePlan(actor, {
        ...planBody,
        name: 'ذهبية',
        tier: 'gold',
        price: '100',
        limits: { operations: 1, customers: 1 },
      });
      const upgrade = await begin(
        merchant,
        gold,
        'upgrade',
        'UPGRADE-' + randomUUID(),
      );
      const upgraded = await billing.approve(actor, upgrade.row.id, {
        deposit_id: upgrade.d.id,
        version: upgrade.row.version,
        reason,
      });
      assert.ok(upgraded.starts_at < renewed.starts_at);
      assert.equal(
        (
          await pool.query(
            'SELECT count(*)::int n FROM effective_subscription_periods WHERE subject=$1',
            [merchant.id],
          )
        ).rows[0].n,
        1,
      );
      const contact = await store.createContact(merchant, {
        name: 'عميل اختبار',
        phone:
          '+9677' +
          String(
            BigInt('0x' + randomBytes(6).toString('hex')) % 100000000n,
          ).padStart(8, '0'),
      });
      await assert.rejects(
        () =>
          store.createContact(merchant, {
            name: 'عميل إضافي',
            phone: '+967700000001',
          }),
        { status: 403, code: 'subscription_limit' },
      );
      const claimKey = randomUUID(),
        claimBody = {
          contact_id: contact.id,
          type: 'debt',
          amount: '0.0001',
          currency: 'YER',
        };
      const claim = await store.createClaim(merchant, claimBody, claimKey);
      assert.equal(
        (await store.createClaim(merchant, claimBody, claimKey)).replayed,
        true,
      );
      await assert.rejects(
        () => store.createClaim(merchant, claimBody, randomUUID()),
        { status: 403, code: 'subscription_limit' },
      );
      const ledgerBefore = await pool.query(
        'SELECT count(*)::int n FROM financial_movements WHERE merchant_id=$1',
        [merchant.id],
      );
      // Administrative pause preserves saved claims and all prior financial reads.
      const sub = (
        await pool.query(
          'SELECT * FROM merchant_subscriptions WHERE merchant_id=$1',
          [merchant.id],
        )
      ).rows[0];
      await admin.subscriptionStatus(actor, merchant.id, {
        version: sub.version,
        status: 'paused',
        reason,
      });
      assert.equal(
        await commercialAvailability(pool, merchant.id, 'storefront'),
        false,
      );
      assert.equal(
        (await store.createClaim(merchant, claimBody, claimKey)).claim.id,
        claim.claim.id,
      );
      assert.equal(
        (
          await pool.query(
            'SELECT count(*)::int n FROM financial_movements WHERE merchant_id=$1',
            [merchant.id],
          )
        ).rows[0].n,
        ledgerBefore.rows[0].n,
      );
    } finally {
      await pool.end();
    }
  },
);

test(
  'trial eligibility is trusted, single use, configurable and never blocks a saved financial decision',
  { skip: !url },
  async () => {
    const pool = new Pool({ connectionString: url });
    const store = new Fin08Store(pool, {
      cursorSecret: randomBytes(32).toString('hex'),
    });
    const admin = new AdminService({ finance: pool, identity: pool });
    const billing = store.subscriptions;
    const merchant = { id: randomUUID(), role: 'merchant' },
      customer = { id: randomUUID(), role: 'customer' },
      issuer = { id: 'trial-test-issuer', role: 'identity_service' },
      reason = 'فحص تجربة معزول';
    try {
      await store.onboardMerchant(issuer, {
        merchant_id: merchant.id,
        verified_display_name: 'تاجر تجربة',
        registered_at: new Date().toISOString(),
        account_name: 'تاجر تجربة موثق',
      });
      const phone =
        '+9677' +
        String(
          BigInt('0x' + randomBytes(6).toString('hex')) % 100000000n,
        ).padStart(8, '0');
      const contact = await store.createContact(merchant, {
        name: 'عميل تجربة',
        phone,
      });
      await store.verifyPhone(issuer, {
        customer_id: customer.id,
        phone,
        proof_reference: randomUUID(),
      });
      const relationship = await store.requestRelationship(merchant, {
        contact_id: contact.id,
      });
      await store.decideRelationship(customer, relationship.relationship_id, {
        decision: 'accept',
      });
      const claim = await store.createClaim(
        merchant,
        {
          contact_id: contact.id,
          type: 'debt',
          currency: 'YER',
          amount: '1.0001',
        },
        randomUUID(),
      );
      const plan = await admin.savePlan('trial-manager', {
        name: 'ميزات تجربة',
        price: '900',
        currency: 'YER',
        duration_days: 90,
        services: ['bookings', 'storefront', 'media_upload'],
        enabled: true,
        reason,
      });
      const policy = (await billing.settings()).trials.find(
        (p) => p.account_type === 'merchant',
      );
      await billing.configureTrial('trial-manager', {
        account_type: 'merchant',
        enabled: true,
        plan_id: plan.id,
        duration_days: 5,
        eligible_since: new Date(Date.now() - 3600000).toISOString(),
        reminder_hours: 120,
        limits: { operations: 0, active_staff: 2 },
        version: policy.version,
        reason,
      });
      assert.equal((await billing.mine(merchant)).trial.eligible, true);
      const trial = await billing.startTrial(merchant);
      assert.equal(trial.plan_snapshot.price, '0.0000');
      assert.equal(trial.plan_snapshot.duration_days, 5);
      assert.equal(trial.plan_snapshot.limits.active_staff, 2);
      assert.equal((await billing.startTrial(merchant)).used, true);
      await assert.rejects(
        () => billing.startTrial({ id: randomUUID(), role: 'merchant' }),
        { status: 403 },
      );
      await assert.rejects(
        () =>
          store.createClaim(
            merchant,
            {
              contact_id: contact.id,
              type: 'debt',
              currency: 'YER',
              amount: '2',
            },
            randomUUID(),
          ),
        { status: 403 },
      );
      await pool.query(
        "UPDATE merchant_subscriptions SET starts_at=now()-interval '2 days',ends_at=now()-interval '1 day' WHERE merchant_id=$1",
        [merchant.id],
      );
      const approved = await store.decideClaim(customer, claim.claim.id, {
        decision: 'accept',
      });
      assert.equal(approved.ledger_posted, true);
      assert.equal(
        (
          await pool.query(
            'SELECT amount::text FROM financial_movements WHERE merchant_id=$1',
            [merchant.id],
          )
        ).rows[0].amount,
        '1.0001',
      );
      assert.equal((await billing.mine(merchant)).trial.used, true);
      await assert.rejects(
        () =>
          pool.query('DELETE FROM subscription_trials WHERE subject=$1', [
            merchant.id,
          ]),
        /immutable/i,
      );
    } finally {
      await pool.end();
    }
  },
);
