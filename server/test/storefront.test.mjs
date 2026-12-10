import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeStorefront, StorefrontService } from '../src/storefront.mjs';

function policyFixture(pool) {
  return { query: async (sql, params) => {
    if (sql.startsWith('SELECT enabled FROM commercial_service_flags')) return {rows:[{enabled:true}],rowCount:1};
    if (sql.includes('SELECT require_subscription') || sql.includes('pg_advisory_xact_lock') || sql.includes('FROM account_subscriptions') || sql.includes('FROM merchant_subscriptions') || sql.includes('FROM admin_media_moderation')) return {rows:[],rowCount:0};
    return pool.query(sql, params);
  }};
}

const b64 = (text) => Buffer.from(text).toString('base64');

test('storefront normalizes profile, banner, ads and media', () => {
  const value = normalizeStorefront({
    store_name: ' متجر السدر ',
    governorate: 'صنعاء',
    market: 'سوق معين',
    location_url: 'https://maps.example.com/store',
    is_open: true,
    banner_mime: 'image/png',
    banner_base64: b64('banner'),
    ads: [{ title: 'عرض خاص', body: 'خصم', expires_at: '2026-12-31T00:00:00Z' }],
    media: [
      { kind: 'image', mime: 'image/jpeg', caption: 'صورة', data_base64: b64('image') },
      { id: 'video-1', kind: 'video', mime: 'video/mp4', caption: 'فيديو', data_base64: b64('video') },
    ],
  });
  assert.equal(value.storeName, 'متجر السدر');
  assert.equal(value.governorate, 'صنعاء');
  assert.equal(value.market, 'سوق معين');
  assert.equal(value.isOpen, true);
  assert.equal(value.bannerMime, 'image/png');
  assert.equal(value.ads.length, 1);
  assert.equal(value.ads[0].title, 'عرض خاص');
  assert.equal(value.media.length, 2);
  assert.equal(value.media[0].kind, 'image');
  assert.equal(value.media[1].id, 'video-1');
});

test('storefront rejects invalid mime, oversized media and malformed base64', () => {
  assert.throws(() => normalizeStorefront({
    banner_mime: 'text/plain', banner_base64: b64('x'),
  }), { status: 422 });
  assert.throws(() => normalizeStorefront({
    media: [{ kind: 'image', mime: 'video/mp4', data_base64: b64('x') }],
  }), { status: 422 });
  assert.throws(() => normalizeStorefront({
    media: [{ kind: 'image', mime: 'image/png', data_base64: 'not-base64!' }],
  }), { status: 422 });
  assert.throws(() => normalizeStorefront({
    ads: Array.from({ length: 21 }, () => ({ title: 'x' })),
  }), { status: 422 });
  assert.throws(() => normalizeStorefront({
    location_url: 'javascript:alert(1)',
  }), { status: 422 });
});

test('storefront defaults are empty and safe', () => {
  const value = normalizeStorefront({});
  assert.equal(value.storeName, '');
  assert.equal(value.locationUrl, '');
  assert.equal(value.isOpen, false);
  assert.deepEqual(value.ads, []);
  assert.deepEqual(value.media, []);
  assert.equal(value.bannerBase64, null);
});

test('storefront keeps the merchant id when no storefront row exists yet', async () => {
  const queries = [];
  const pool = {
    query: async (sql) => {
      if (sql.startsWith('SELECT enabled FROM commercial_service_flags')) return { rows: [{enabled:true}], rowCount:1 };
      if (sql.includes('SELECT require_subscription') || sql.includes('pg_advisory_xact_lock') || sql.includes('FROM account_subscriptions') || sql.includes('FROM merchant_subscriptions') || sql.includes('FROM admin_media_moderation')) return {rows:[],rowCount:0};
      queries.push(sql);
      if (sql.includes('FROM merchant_relationships')) return { rowCount: 1, rows: [{}] };
      if (sql.includes('FROM merchant_profiles')) {
        return {
          rowCount: 1,
          rows: [{
            merchant_id: 'm1', verified_display_name: 'متجر السدر',
            store_name: null, governorate: null, market: null,
            location_url: null, is_open: null, banner_mime: null,
            banner_base64: null, ads: null, media: null, updated_at: null,
          }],
        };
      }
      throw new Error('unexpected query');
    },
  };
  const service = new StorefrontService({ pool: policyFixture(pool),tx:fn=>fn(policyFixture(pool)) });
  const merchant = await service.merchant({ id: 'm1' });
  assert.equal(merchant.merchant_id, 'm1');
  assert.equal(merchant.store_name, 'متجر السدر');
  assert.deepEqual(merchant.ads, []);
  assert.deepEqual(merchant.media, []);
  const customer = await service.customer({ id: 'c1' }, 'm1');
  assert.equal(customer.merchant_id, 'm1');
  assert.ok(queries.some((sql) => sql.includes('mp.merchant_id')));
});


test('public storefront directory lists published stores with booking availability', async () => {
  const calls = [];
  const pool = {
    query: async (sql, params) => {
      calls.push({ sql, params });
      return {
        rows: [{
          merchant_id: 'm1', store_name: '', governorate: 'صنعاء',
          market: 'سوق معين', is_open: true, accepts_bookings: true,
          updated_at: '2026-12-04T19:40:43.842Z', verified_display_name: 'متجر السدر',
        }],
      };
    },
  };
  const service = new StorefrontService({ pool: policyFixture(pool),tx:fn=>fn(policyFixture(pool)) });
  const result = await service.listPublic({ id: 'c1' }, { limit: 10 });
  assert.equal(result.items[0].store_name, 'متجر السدر');
  assert.equal(result.items[0].accepts_bookings, true);
  assert.equal(result.next_cursor, null);
  assert.deepEqual(calls[0].params, [10]);
  assert.ok(calls[0].sql.includes('merchant_storefronts'));
});

test('public storefront detail returns published storefront without a relationship', async () => {
  const pool = {
    query: async (sql, params) => {
      assert.ok(sql.includes('FROM merchant_storefronts s'));
      assert.deepEqual(params, ['m1']);
      return {
        rows: [{
          merchant_id: 'm1', verified_display_name: 'متجر السدر',
          store_name: 'متجر مخصص', governorate: 'عدن', market: 'المنصورة',
          location_url: 'https://maps.example.com/store', is_open: true,
          banner_mime: null, banner_base64: null, ads: [], media: [],
          updated_at: null,
        }],
      };
    },
  };
  const service = new StorefrontService({ pool: policyFixture(pool),tx:fn=>fn(policyFixture(pool)) });
  const detail = await service.publicDetail({ id: 'c1' }, 'm1');
  assert.equal(detail.merchant_id, 'm1');
  assert.equal(detail.store_name, 'متجر مخصص');
  assert.equal(detail.location_url, 'https://maps.example.com/store');
});

test('public storefront detail hides unpublished stores', async () => {
  const pool = { query: async () => ({ rows: [] }) };
  const service = new StorefrontService({ pool: policyFixture(pool),tx:fn=>fn(policyFixture(pool)) });
  await assert.rejects(service.publicDetail({ id: 'c1' }, 'm1'), {
    status: 404,
  });
});
