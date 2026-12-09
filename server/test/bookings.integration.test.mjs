import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { Fin08Store } from '../src/store.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;

test('bookings are relationship-scoped, idempotent, non-financial, and tenant-isolated',
  { skip: !url }, async () => {
    const { Pool } = await import('pg');
    const pool = new Pool({ connectionString: url });
    const now = new Date();
    const sanaa = new Date(now.getTime() + 3 * 60 * 60 * 1000);
    const sanaaMinute = sanaa.getUTCHours() * 60 + sanaa.getUTCMinutes();
    const store = new Fin08Store(pool, {
      cursorSecret: 'bookings-ci-only-secret-' + 'b'.repeat(40),
      now: () => now,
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

      const replay = await store.bookings.createMerchant(
        merchant, merchantBody, `booking-${suffix}-merchant`);
      assert.equal(replay.replayed, true);
      assert.equal(replay.booking.booking_id, first.booking.booking_id);
      await assert.rejects(() => store.bookings.createMerchant(
        merchant,
        { ...merchantBody, bundles: 4 },
        `booking-${suffix}-merchant`,
      ), { status: 409 });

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
    } finally {
      await pool.end();
    }
  });
