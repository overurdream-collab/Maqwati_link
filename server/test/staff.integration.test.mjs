import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID, randomBytes } from 'node:crypto';
import { Pool } from 'pg';
import { Fin08Store } from '../src/store.mjs';
import { AdminService } from '../src/admin/service.mjs';
import { createApi } from '../src/http.mjs';
import { STAFF_PERMISSIONS } from '../src/staff_permissions.mjs';
const url = process.env.FIN08_TEST_DATABASE_URL;

test(
  'independent staff identities have bounded memberships, immediate revocation, own-operation scope and immutable real executors; staff receipt attribution and role limits remain intact',
  { skip: !url },
  async () => {
    const pool = new Pool({ connectionString: url });
    const store = new Fin08Store(pool, {
      cursorSecret: randomBytes(32).toString('hex'),
    });
    const admin = new AdminService({ finance: pool, identity: pool });
    const owner = { id: randomUUID(), role: 'merchant' },
      otherOwner = { id: randomUUID(), role: 'merchant' },
      employee = { id: randomUUID(), role: 'customer' },
      second = { id: randomUUID(), role: 'customer' },
      customer = { id: randomUUID(), role: 'customer' };
    const actors = new Map(
      [owner, otherOwner, employee, second, customer].map((a) => [a.id, a]),
    );
    const issuer = { id: 'staff-test-identity', role: 'identity_service' },
      reason = 'اختبار صلاحيات مستقل ومعزول';
    const phone = () =>
      '+9677' +
      String(
        BigInt('0x' + randomBytes(6).toString('hex')) % 100000000n,
      ).padStart(8, '0');
    const employeePhone = phone(),
      secondPhone = phone(),
      customerPhone = phone();
    let server;
    try {
      for (const merchant of [owner, otherOwner])
        await store.onboardMerchant(issuer, {
          merchant_id: merchant.id,
          verified_display_name: 'متجر اختبار الموظفين',
          registered_at: new Date().toISOString(),
          account_name: 'تاجر موثق',
          phone: phone(),
        });
      for (const [actor, number] of [
        [employee, employeePhone],
        [second, secondPhone],
        [customer, customerPhone],
      ])
        await store.verifyPhone(issuer, {
          customer_id: actor.id,
          phone: number,
          proof_reference: randomUUID(),
          registered_at: new Date().toISOString(),
          account_name: 'حساب مستقل',
        });
      const permissions = Object.keys(STAFF_PERMISSIONS);
      const plan = await admin.savePlan('staff-system-admin', {
        name: 'باقة موظفين اصطناعية',
        price: '10',
        currency: 'YER',
        duration_days: 30,
        services: ['bookings', 'storefront', 'media_upload'],
        limits: {
          active_staff: 1,
          total_staff: 3,
          custom_roles: 1,
          operations: 10,
        },
        staff_permissions: permissions,
        enabled: true,
        reason,
      });
      await admin.assignPlan('staff-system-admin', owner.id, {
        plan_id: plan.id,
        reason,
      });
      const role = await store.staff.role(owner, {
        name: 'دور مخصص',
        permissions: ['clients.read', 'payments.create', 'operations.own.read'],
        reason,
      });
      assert.ok(role.id);
      await assert.rejects(
        () =>
          store.staff.role(owner, {
            name: 'دور زائد',
            permissions: ['clients.read'],
            reason,
          }),
        { status: 403 },
      );
      const invited = await store.staff.invite(owner, {
        name: 'كاشير أول',
        phone: employeePhone,
        role_key: 'cashier',
        permissions: ['clients.read', 'payments.create', 'operations.own.read'],
        reason,
      });
      assert.equal(
        (await store.staff.mine(employee)).items[0].status,
        'invited',
      );
      await assert.rejects(() => store.staff.accept(second, invited.id), {
        status: 403,
      });
      await store.staff.accept(employee, invited.id);
      const invitedSecond = await store.staff.invite(owner, {
        name: 'كاشير ثان',
        phone: secondPhone,
        role_key: 'cashier',
        permissions: ['clients.read', 'payments.create', 'operations.own.read'],
        reason,
      });
      await assert.rejects(() => store.staff.accept(second, invitedSecond.id), {
        status: 403,
      });
      const contact = await store.createContact(owner, {
        name: 'عميل موثق',
        phone: customerPhone,
      });
      const relation = await store.requestRelationship(owner, {
        contact_id: contact.id,
      });
      await store.decideRelationship(customer, relation.relationship_id, {
        decision: 'accept',
      });
      const ownerPayment = await store.createClaim(
        owner,
        {
          contact_id: contact.id,
          type: 'payment',
          amount: '2',
          currency: 'YER',
        },
        randomUUID(),
      );
      server = createApi({
        store,
        verify: (header) => {
          const actor = actors.get(header?.replace('Bearer ', ''));
          if (!actor) throw new Error('Unknown synthetic actor');
          return actor;
        },
      });
      await new Promise((r) => server.listen(0, '127.0.0.1', r));
      const base = 'http://127.0.0.1:' + server.address().port;
      const request = async (actor, path, body, workspace = owner.id) => {
        const response = await fetch(base + path, {
          method: body === undefined ? 'GET' : 'POST',
          headers: {
            authorization: 'Bearer ' + actor.id,
            ...(workspace ? { 'x-merchant-workspace': workspace } : {}),
            ...(body === undefined
              ? {}
              : {
                  'content-type': 'application/json',
                  'idempotency-key': randomUUID(),
                }),
          },
          ...(body === undefined ? {} : { body: JSON.stringify(body) }),
        });
        return { status: response.status, data: await response.json() };
      };
      assert.equal(
        (await request(employee, '/v1/merchant/contacts')).status,
        200,
      );
      assert.equal(
        (
          await request(
            employee,
            '/v1/merchant/contacts',
            undefined,
            otherOwner.id,
          )
        ).status,
        403,
      );
      assert.equal(
        (
          await request(
            employee,
            '/v1/relationships/' + relation.relationship_id + '/balances',
          )
        ).status,
        403,
      );
      assert.equal(
        (
          await request(employee, '/v1/merchant/claims', {
            contact_id: contact.id,
            type: 'debt',
            amount: '1',
            currency: 'YER',
          })
        ).status,
        403,
      );
      const own = await request(employee, '/v1/merchant/claims', {
        contact_id: contact.id,
        type: 'payment',
        amount: '1.0001',
        currency: 'YER',
        executed_by: owner.id,
      });
      assert.equal(own.status, 201);
      const ownId = own.data.id;
      const recorded = (
        await pool.query(
          'SELECT executed_by FROM merchant_claims WHERE id=$1',
          [ownId],
        )
      ).rows[0];
      assert.equal(recorded.executed_by, employee.id);
      await assert.rejects(
        () =>
          pool.query('UPDATE merchant_claims SET executed_by=$2 WHERE id=$1', [
            ownId,
            owner.id,
          ]),
        /immutable/i,
      );
      const ownRead = await request(
        employee,
        `/v1/merchant/contacts/${contact.id}/claims`,
      );
      assert.equal(ownRead.status, 200);
      assert.deepEqual(
        ownRead.data.items.map((r) => r.claim_id),
        [ownId],
      );
      assert.equal(ownRead.data.items[0].executed_by, employee.id);
      assert.equal(
        (await request(employee, '/v1/subscriptions/catalog')).status,
        403,
      );
      assert.equal((await request(employee, '/v1/merchant/staff')).status, 403);
      const rootBefore = (
        await pool.query('SELECT * FROM staff_memberships WHERE id=$1', [
          invited.id,
        ])
      ).rows[0];
      await store.staff.update(owner, invited.id, {
        version: rootBefore.version,
        permissions: ['clients.read', 'operations.own.read'],
        reason,
      });
      assert.equal(
        (
          await request(employee, '/v1/merchant/claims', {
            contact_id: contact.id,
            type: 'payment',
            amount: '2',
            currency: 'YER',
          })
        ).status,
        403,
      );
      const reduced = (
        await pool.query('SELECT * FROM staff_memberships WHERE id=$1', [
          invited.id,
        ])
      ).rows[0];
      await store.staff.update(owner, invited.id, {
        version: reduced.version,
        status: 'disabled',
        reason,
      });
      assert.equal(
        (await request(employee, '/v1/merchant/contacts')).status,
        403,
      );
      assert.equal(
        (
          await pool.query(
            'SELECT executed_by FROM merchant_claims WHERE id=$1',
            [ownId],
          )
        ).rows[0].executed_by,
        employee.id,
      );
      await store.staff.accept(second, invitedSecond.id);
      // Delegated staff receipt authority comes from the merchant role, not
      // the customer. Preserve the authenticated staff member as executor.
      assert.equal(own.data.ledger_posted, true);
      assert.equal(own.data.approval_method, 'merchant_receipt');
      await assert.rejects(() => store.decideClaim(customer, ownId, {
        decision: 'accept',
      }), {status:409});
      const movement = (
        await pool.query(
          'SELECT * FROM financial_movements WHERE source_claim_id=$1',
          [ownId],
        )
      ).rows[0];
      assert.equal(movement.executed_by, employee.id);
      assert.ok(
        (await store.staff.activity(owner)).items.some(
          (row) => row.actor_id === employee.id,
        ),
      );
      assert.ok(
        (
          await pool.query(
            'SELECT actor_id FROM fin08_audit_events WHERE entity_id=$1',
            [ownId],
          )
        ).rows.some((row) => row.actor_id === employee.id),
      );
      const latestSecond = (
        await pool.query('SELECT * FROM staff_memberships WHERE id=$1', [
          invitedSecond.id,
        ])
      ).rows[0];
      await store.staff.update(owner, invitedSecond.id, {
        version: latestSecond.version,
        permissions: [
          'clients.read',
          'payments.create',
          'operations.read',
          'merchant.decisions',
        ],
        reason,
      });
      const operation = await request(
        second,
        `/v1/relationships/${relation.relationship_id}/operations`,
        { type: 'payment', amount: '3', currency: 'YER' },
      );
      assert.equal(operation.status, 201);
      assert.equal(operation.data.status, 'approved');
      assert.equal(operation.data.approval_method, 'merchant_receipt');
      assert.equal(operation.data.ledger_posted, true);
      assert.equal(
        (
          await request(
            second,
            `/v1/relationships/${relation.relationship_id}/operations/${operation.data.operation_id}/decision`,
            { decision: 'accept' },
          )
        ).status,
        403,
      );
      assert.equal(
        (
          await request(
            customer,
            `/v1/relationships/${relation.relationship_id}/operations/${operation.data.operation_id}/decision`,
            { decision: 'accept' },
            null,
          )
        ).status,
        409,
      );
      assert.equal(
        (
          await pool.query(
            'SELECT executed_by FROM relationship_operations WHERE id=$1',
            [operation.data.operation_id],
          )
        ).rows[0].executed_by,
        second.id,
      );
      assert.equal(
        (
          await pool.query(
            'SELECT executed_by FROM financial_movements WHERE source_operation_id=$1',
            [operation.data.operation_id],
          )
        ).rows[0].executed_by,
        second.id,
      );
    } finally {
      if (server) await new Promise((r) => server.close(r));
      await pool.end();
    }
  },
);
