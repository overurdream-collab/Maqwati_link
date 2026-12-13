import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { Fin08Store } from '../src/store.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;

test('bookings isolate tenants and consent; delivered conversion remains manual, exact, atomic and once-only',
  { skip: !url }, async () => {
    const { Pool } = await import('pg');
    const pool = new Pool({ connectionString: url });
    const now = new Date();
    const sanaa = new Date(now.getTime() + 3 * 60 * 60 * 1000);
    const sanaaMinute = sanaa.getUTCHours() * 60 + sanaa.getUTCMinutes();
    let receivedAt = now;
    const store = new Fin08Store(pool, {
      cursorSecret: 'bookings-ci-only-secret-' + 'b'.repeat(40),
      now: () => receivedAt,
    });
    const suffix = randomUUID().slice(0, 8);
    const merchant = { id: `booking-${suffix}-m`, role: 'merchant' };
    const otherMerchant = { id: `booking-${suffix}-other-m`, role: 'merchant' };
    const customer = { id: `booking-${suffix}-c`, role: 'customer' };
    const otherCustomer = { id: `booking-${suffix}-other-c`, role: 'customer' };
    const identity = { id: 'trusted-identity', role: 'identity_service' };
    const phone = '+96777' + String(Math.floor(Math.random() * 10000000)).padStart(7, '0');
    const otherPhone = '+96778' + String(Math.floor(Math.random() * 10000000)).padStart(7, '0');
    const day = new Date(Date.UTC(
      sanaa.getUTCFullYear(), sanaa.getUTCMonth(), sanaa.getUTCDate() + 1,
    )).toISOString().slice(0, 10);
    try {
      await store.onboardMerchant(identity, {
        merchant_id: merchant.id, verified_display_name: 'Booking Merchant',
      });
      await store.onboardMerchant(identity, {
        merchant_id: otherMerchant.id, verified_display_name: 'Other Merchant',
      });
      const contact = await store.createContact(merchant, {
        name: 'Booking Customer', phone,
      });
      const otherContact = await store.createContact(otherMerchant, {
        name: 'Other Customer', phone: otherPhone,
      });
      await store.verifyPhone(identity, {
        customer_id: customer.id, phone, proof_reference: `booking-proof-${suffix}`,
      });
      await store.verifyPhone(identity, {
        customer_id: otherCustomer.id, phone: otherPhone,
        proof_reference: `booking-other-proof-${suffix}`,
      });
      const requested = await store.requestRelationship(merchant, {
        contact_id: contact.id,
      });
      await store.decideRelationship(customer, requested.relationship_id, {
        decision: 'accept',
      });
      const otherRequested = await store.requestRelationship(otherMerchant, {
        contact_id: otherContact.id,
      });
      await store.decideRelationship(otherCustomer, otherRequested.relationship_id, {
        decision: 'accept',
      });

      const verifyBookingMerchant = async (verified) => pool.query(
        `INSERT INTO merchant_content_verification(merchant_id,verified,reason) VALUES($1,$2,'Synthetic test state')
         ON CONFLICT(merchant_id) DO UPDATE SET verified=EXCLUDED.verified`,[merchant.id,verified],
      );
      const attempt = {item:'طلب جديد', bundles:1, booking_day:day, pickup_time:'11:00'};
      await assert.rejects(store.bookings.createMerchant(merchant,{...attempt, customer_id:customer.id},
        `booking-${suffix}-no-verify-m`),{code:'merchant_verification_required'});
      await assert.rejects(store.bookings.createCustomer(customer,{...attempt, merchant_id:merchant.id},
        `booking-${suffix}-no-verify-c`),{code:'merchant_verification_required'});
      await verifyBookingMerchant(true);
      const initialSettings = await store.bookings.settings(merchant);
      assert.equal(initialSettings.enabled, false);
      await assert.rejects(() => store.bookings.createMerchant(
        merchant,
        {
          customer_id: customer.id, item: 'قات', bundles: 1,
          booking_day: day, pickup_time: '11:00',
        },
        `booking-${suffix}-closed`,
      ), { status: 409 });

      const configured = await store.bookings.updateSettings(merchant, {
        enabled: true, all_day: true,
        opens_at_minute: 480, closes_at_minute: 1200,
      });
      assert.equal(configured.enabled, true);
      assert.equal(configured.all_day, true);

      const customerSettings = await store.bookings.customerMerchantSettings(
        customer, merchant.id);
      assert.equal(customerSettings.enabled, true);
      assert.equal(customerSettings.all_day, true);
      await assert.rejects(() => store.bookings.customerMerchantSettings(
        otherCustomer, merchant.id), { status: 404 });

      const merchantBody = {
        customer_id: customer.id, item: 'قات فاخر', bundles: 3,
        booking_day: day, pickup_time: '11:00', note: 'تجهيز مبكر',
        unit_price: '2500', currency: 'YER', settlement: 'unpaid',
      };
      const first = await store.bookings.createMerchant(
        merchant, merchantBody, `booking-${suffix}-merchant`);
      assert.equal(first.replayed, false);
      assert.equal(first.booking.status, 'awaiting_confirmation');
      assert.equal(first.booking.customer_id, customer.id);
      assert.equal(first.booking.merchant_id, merchant.id);
      assert.equal(first.booking.unit_price, '2500.0000');
      assert.equal(first.booking.note, 'تجهيز مبكر');
      assert.equal(first.booking.ledger_posted, undefined);

      await verifyBookingMerchant(false);
      const replay = await store.bookings.createMerchant(
        merchant, merchantBody, `booking-${suffix}-merchant`);
      assert.equal(replay.replayed, true);
      assert.equal(replay.booking.booking_id, first.booking.booking_id);
      await assert.rejects(() => store.bookings.createMerchant(
        merchant,
        { ...merchantBody, bundles: 4 },
        `booking-${suffix}-merchant`,
      ), { status: 409 });

      await assert.rejects(store.bookings.createCustomer(customer,{...attempt,merchant_id:merchant.id},
        `booking-${suffix}-revoked`),{code:'merchant_verification_required'});
      await verifyBookingMerchant(true);
      const customerCreated = await store.bookings.createCustomer(
        customer,
        {
          merchant_id: merchant.id, item: 'قات عادي', bundles: 2,
          booking_day: day, pickup_time: '10:30', currency: 'YER',
        },
        `booking-${suffix}-customer`,
      );
      assert.equal(customerCreated.booking.created_by_role, 'customer');
      assert.equal(customerCreated.booking.status, 'awaiting_confirmation');

      const arrivalKeys = ['created_at', 'created_by_role', 'id', 'item',
        'merchant_name', 'status', 'updated_at', 'updated_by_role'];
      const merchantArrivals = await store.bookings.arrivals(merchant);
      const customerArrivals = await store.bookings.arrivals(customer);
      assert.equal(merchantArrivals.scope, 'booking_arrivals');
      assert.equal(merchantArrivals.items.length, 2);
      assert.deepEqual(customerArrivals.items, merchantArrivals.items);
      assert.deepEqual(Object.keys(merchantArrivals.items[0]).sort(), arrivalKeys);
      assert.equal(merchantArrivals.items.find(row => row.id === customerCreated.booking.booking_id).updated_by_role, 'customer');
      assert.equal(customerArrivals.items.find(row => row.id === first.booking.booking_id).updated_by_role, 'merchant');
      assert.deepEqual((await store.bookings.arrivals(otherMerchant)).items, []);
      assert.deepEqual((await store.bookings.arrivals(otherCustomer)).items, []);
      assert.equal((await store.bookings.arrivals(merchant, 1)).items.length, 1);
      await assert.rejects(() => store.bookings.arrivals(merchant, '51'), { status: 422 });
      await assert.rejects(() => store.bookings.arrivals(identity), { status: 403 });

      const merchantPage = await store.bookings.listMerchant(merchant, {
        day, limit: 1,
      });
      assert.equal(merchantPage.items.length, 1);
      assert.ok(merchantPage.next_cursor);
      const merchantPage2 = await store.bookings.listMerchant(merchant, {
        day, limit: 1, cursor: merchantPage.next_cursor,
      });
      assert.equal(merchantPage2.items.length, 1);
      assert.equal(merchantPage2.next_cursor, null);
      assert.deepEqual(
        new Set([merchantPage.items[0].pickup_time, merchantPage2.items[0].pickup_time]),
        new Set(['10:30', '11:00']),
      );

      const customerPage = await store.bookings.listCustomer(customer, {
        limit: 1,
      });
      assert.equal(customerPage.items.length, 1);
      assert.ok(customerPage.next_cursor);
      const customerPage2 = await store.bookings.listCustomer(customer, {
        limit: 1, cursor: customerPage.next_cursor,
      });
      assert.equal(customerPage2.items.length, 1);
      assert.equal(customerPage2.next_cursor, null);

      assert.equal((await store.bookings.listMerchant(otherMerchant, {
        day,
      })).items.length, 0);
      assert.equal((await store.bookings.listCustomer(otherCustomer, {
      })).items.length, 0);
      await assert.rejects(() => store.bookings.updateMerchantStatus(
        otherMerchant, first.booking.booking_id, { status: 'confirmed' },
      ), { status: 404 });
      await assert.rejects(() => store.bookings.cancelCustomer(
        otherCustomer, first.booking.booking_id,
      ), { status: 404 });

      const confirmed = await store.bookings.updateMerchantStatus(
        merchant, customerCreated.booking.booking_id, { status: 'confirmed' },
      );
      assert.equal(confirmed.status, 'confirmed');
      const preparing = await store.bookings.updateMerchantStatus(
        merchant, customerCreated.booking.booking_id, { status: 'preparing' },
      );
      assert.equal(preparing.status, 'preparing');
      const ready = await store.bookings.updateMerchantStatus(
        merchant, customerCreated.booking.booking_id, { status: 'ready' },
      );
      assert.equal(ready.status, 'ready');
      await assert.rejects(() => store.bookings.cancelCustomer(
        customer, customerCreated.booking.booking_id,
      ), { status: 409 });
      const collected = await store.bookings.updateMerchantStatus(
        merchant, customerCreated.booking.booking_id, { status: 'collected' },
      );
      assert.equal(collected.status, 'collected');
      await assert.rejects(() => store.bookings.updateMerchantStatus(
        merchant, customerCreated.booking.booking_id, { status: 'cancelled' },
      ), { status: 409 });

      const awaiting = await store.bookings.createMerchant(
        merchant,
        { ...merchantBody, pickup_time: '12:00' },
        `booking-${suffix}-cancel`,
      );
      const cancelled = await store.bookings.cancelCustomer(
        customer, awaiting.booking.booking_id,
      );
      assert.equal(cancelled.status, 'cancelled');
      const updatedArrivals = (await store.bookings.arrivals(merchant)).items;
      assert.equal(updatedArrivals[0].id, awaiting.booking.booking_id);
      assert.equal(updatedArrivals[0].updated_by_role, 'customer');
      assert.equal(updatedArrivals.find(row => row.id === customerCreated.booking.booking_id).updated_by_role, 'merchant');

      await assert.rejects(() => store.bookings.cancelCustomer(
        customer, awaiting.booking.booking_id,
      ), { status: 409 });

      const outsideOpen = (sanaaMinute + 120) % 1440;
      const outsideClose = (outsideOpen + 1) % 1440;
      await store.bookings.updateSettings(merchant, {
        enabled: true, all_day: false,
        opens_at_minute: outsideOpen, closes_at_minute: outsideClose,
      });
      await assert.rejects(() => store.bookings.createMerchant(
        merchant,
        { ...merchantBody, pickup_time: '13:00' },
        `booking-${suffix}-outside`,
      ), { status: 409 });

      await store.bookings.updateSettings(merchant, {
        enabled: true, all_day: true,
      });
      await assert.rejects(() => store.bookings.createMerchant(
        merchant,
        { ...merchantBody, booking_day: '2020-01-01' },
        `booking-${suffix}-past`,
      ), { status: 422 });

      const pendingCustomer = { id: `booking-${suffix}-pending-c`, role: 'customer' };
      await store.verifyPhone(identity, {
        customer_id: pendingCustomer.id, phone: otherPhone,
        proof_reference: `booking-pending-proof-${suffix}`,
      });
      await assert.rejects(() => store.bookings.createCustomer(
        pendingCustomer,
        {
          merchant_id: merchant.id, item: 'قات', bundles: 1,
          booking_day: day, pickup_time: '11:30',
        },
        `booking-${suffix}-pending`,
      ), { status: 404 });

      const movements = await pool.query(
        `SELECT count(*)::int AS n FROM financial_movements
         WHERE merchant_id=$1 OR customer_id=$1`,
        [merchant.id],
      );
      assert.equal(movements.rows[0].n, 0);

      // Two-way operational consent; neither approval nor delivery touches money.
      const mid = first.booking.booking_id;
      await assert.rejects(store.bookings.updateMerchantStatus(merchant,mid,{status:'confirmed'}),{status:409});
      await assert.rejects(store.bookings.confirmCustomer(otherCustomer,mid,{bundles:4}),{status:404});
      await assert.rejects(store.bookings.confirmCustomer(customer,customerCreated.booking.booking_id,{bundles:2}),{status:409});
      await assert.rejects(store.bookings.confirmCustomer(customer,mid,{bundles:0}),{status:422});
      assert.equal((await store.bookings.confirmCustomer(customer,mid,{bundles:4})).bundles,4);
      assert.equal((await store.bookings.confirmCustomer(customer,mid,{bundles:4})).status,'confirmed');
      assert.equal((await store.bookings.arrivals(merchant)).items.find(row=>row.id===mid).updated_by_role,'customer');

      const second = {id:`booking-${suffix}-second-c`,role:'customer'};
      const secondPhone = '+96773' + String(Math.floor(Math.random()*10000000)).padStart(7,'0');
      const secondContact = await store.createContact(merchant,{name:'Second Customer',phone:secondPhone});
      await store.verifyPhone(identity,{customer_id:second.id,phone:secondPhone,proof_reference:`booking-second-proof-${suffix}`});
      const secondRel = (await store.requestRelationship(merchant,{contact_id:secondContact.id})).relationship_id;
      await store.decideRelationship(second,secondRel,{decision:'accept'});
      const add = async (key, opts={}, owner=customer) => (await store.bookings.createCustomer(owner,{
        merchant_id:merchant.id, item:'حجز مالي اختباري', bundles:3,
        pickup_time:'12:00', booking_day:day, unit_price:'0.101', currency:'USD',...opts,
      },`booking-${suffix}-${key}`)).booking.booking_id;
      const a = await add('new-a');
      const b = await add('new-b',{unit_price:null,currency:'SAR'},second);
      const paid = await add('paid',{settlement:'paid'});
      const batch = (action, booking_ids, extra={}) => store.bookings.merchantBatch(merchant,{
        action,booking_ids,...extra,
      });
      await assert.rejects(batch('approve',[a,mid]),{status:409});
      assert.equal((await store.bookings.listMerchant(merchant,{day})).items.find(row=>row.booking_id===a).status,'awaiting_confirmation');
      await assert.rejects(batch('approve',[a,randomUUID()]),{status:404});
      await assert.rejects(batch('approve',[a,a]),{status:422});
      assert.deepEqual((await batch('approve',[a,b,paid])).items.map(row=>row.status),['confirmed','confirmed','confirmed']);
      const debt = ids => batch('debt',ids,{confirm_unpaid:true});
      await assert.rejects(debt([mid]),{status:409});
      assert.deepEqual((await batch('deliver',[mid,a,b,paid])).items.map(row=>row.status),Array(4).fill('collected'));
      await assert.rejects(batch('debt',[mid]),{status:422});
      await assert.rejects(debt([mid,paid]),{status:409});
      await assert.rejects(debt([mid,b]),{status:409}); // atomic, even when some entries are valid.
      assert.equal((await pool.query('SELECT count(*)::int n FROM relationship_operations WHERE merchant_id=$1',[merchant.id])).rows[0].n,0);
      const rel = requested.relationship_id;
      await store.ledger.setAutoApproval(customer,rel,{enabled:true});
      const races = await Promise.all([debt([mid,a]),debt([a,mid])]);
      assert.deepEqual(races.map(r=>r.items.map(row=>row.debt_status)),[['pending','pending'],['pending','pending']]);
      const priced = await batch('debt',[b,a],{confirm_unpaid:true,unit_prices:{[b]:'3.25'}});
      assert.equal(priced.items.find(row=>row.booking_id===b).debt_status,'pending');
      assert.equal(priced.items.find(row=>row.booking_id===b).unit_price,'3.2500');
      await assert.rejects(batch('debt',[b],{confirm_unpaid:true,unit_prices:{[b]:'4'}}),{status:409});
      const ops = (await pool.query(`SELECT b.id AS booking_id,o.* FROM bookings b
          JOIN relationship_operations o ON o.id=b.debt_operation_id
          WHERE b.merchant_id=$1`,[merchant.id])).rows;
      assert.equal(ops.length,3);
      assert.ok(ops.every(op=>op.status==='pending' && op.approval_method==='manual'));
      const operation = id => ops.find(op=>op.booking_id===id);
      assert.equal(operation(mid).amount,'10000.0000');
      assert.equal(operation(a).amount,'0.3030');
      assert.equal(operation(b).amount,'9.7500');
      assert.equal(operation(b).relationship_id,secondRel);
      assert.equal(operation(b).customer_id,second.id);
      await assert.rejects(store.ledger.decideOperation(customer,secondRel,operation(b).id,{decision:'accept'}),{status:404});
      assert.equal((await pool.query('SELECT count(*)::int n FROM financial_movements WHERE merchant_id=$1',[merchant.id])).rows[0].n,0);
      await assert.rejects(store.ledger.decideOperation(merchant,rel,operation(mid).id,{decision:'accept'}),{status:403});
      await store.ledger.decideOperation(customer,rel,operation(mid).id,{decision:'accept'});
      await store.ledger.decideOperation(customer,rel,operation(mid).id,{decision:'accept'});
      await store.ledger.decideOperation(customer,rel,operation(a).id,{decision:'reject'});
      const posted = (await pool.query('SELECT amount,currency FROM financial_movements WHERE merchant_id=$1',[merchant.id])).rows;
      assert.deepEqual(posted,[{amount:'10000.0000',currency:'YER'}]);
      assert.equal((await debt([mid])).items[0].debt_status,'approved');
      assert.equal((await debt([a])).items[0].debt_status,'rejected');
      await assert.rejects(pool.query('UPDATE bookings SET debt_operation_id=NULL WHERE id=$1',[mid]),{code:'23514'});

      // UTC noon is exactly 15:00 Sana'a, including year/month rollover.
      const currentDay = '2097-12-31';
      const nextDay = '2098-01-01';
      const beforeBoundary = new Date(currentDay+'T11:59:59.999Z');
      const atBoundary = new Date(currentDay+'T12:00:00.000Z');
      const cutoffPayload = {item:'اختبار موعد الحجز',bundles:1,booking_day:currentDay,pickup_time:'11:00'};
      const cutoffRequest = `booking-${suffix}-cutoff-same`;
      receivedAt = beforeBoundary;
      const before = await store.bookings.createMerchant(merchant,{
        ...cutoffPayload,customer_id:customer.id,
      },cutoffRequest);
      assert.equal(before.booking.booking_day,currentDay);
      receivedAt = atBoundary;
      const replayAcrossCutoff = await store.bookings.createMerchant(merchant,{
        ...cutoffPayload,customer_id:customer.id,
      },cutoffRequest);
      assert.equal(replayAcrossCutoff.replayed,true);
      assert.equal(replayAcrossCutoff.booking.booking_id,before.booking.booking_id);
      assert.equal(replayAcrossCutoff.booking.booking_day,currentDay);
      const merchantAfter = await store.bookings.createMerchant(merchant,{
        ...cutoffPayload,customer_id:customer.id,
      },`booking-${suffix}-cutoff-merchant`);
      assert.equal(merchantAfter.booking.booking_day,nextDay);
      const customerAfter = await store.bookings.createCustomer(customer,{
        ...cutoffPayload,merchant_id:merchant.id,
      },`booking-${suffix}-cutoff-customer`);
      assert.equal(customerAfter.booking.booking_day,nextDay);
      const future = await store.bookings.createCustomer(customer,{
        ...cutoffPayload,merchant_id:merchant.id,booking_day:'2098-01-05',
      },`booking-${suffix}-cutoff-explicit`);
      assert.equal(future.booking.booking_day,'2098-01-05');
      const persisted = (await pool.query(
        'SELECT booking_day::text FROM bookings WHERE id=ANY($1::uuid[]) ORDER BY booking_day',
        [[before.booking.booking_id,merchantAfter.booking.booking_id,customerAfter.booking.booking_id]],
      )).rows;
      assert.deepEqual(persisted,[{booking_day:currentDay},{booking_day:nextDay},{booking_day:nextDay}]);


    } finally {
      await pool.end();
    }
  });
