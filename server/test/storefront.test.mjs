import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeStorefront, StorefrontService } from '../src/storefront.mjs';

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
  const service = new StorefrontService({ pool });
  const merchant = await service.merchant({ id: 'm1' });
  assert.equal(merchant.merchant_id, 'm1');
  assert.equal(merchant.store_name, 'متجر السدر');
  assert.deepEqual(merchant.ads, []);
  assert.deepEqual(merchant.media, []);
  const customer = await service.customer({ id: 'c1' }, 'm1');
  assert.equal(customer.merchant_id, 'm1');
  assert.ok(queries.some((sql) => sql.includes('mp.merchant_id')));
});

