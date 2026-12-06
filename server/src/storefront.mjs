import { randomUUID } from 'node:crypto';
import { ApiError, assertText, page } from './validation.mjs';

const invalid = (message) => new ApiError(422, 'invalid_input', message);
const notFound = (message = 'Not found') => new ApiError(404, 'not_found', message);

const IMAGE_MIMES = new Set(['image/jpeg', 'image/png', 'image/webp']);
const VIDEO_MIMES = new Set(['video/mp4', 'video/webm', 'video/quicktime']);
const MAX_BANNER_BYTES = 3_000_000;
const MAX_IMAGE_BYTES = 2_500_000;
const MAX_VIDEO_BYTES = 8_000_000;
const MAX_TOTAL_MEDIA_BYTES = 10_000_000;
const MAX_TOTAL_ADS_BYTES = 6_000_000;
const MAX_ADS = 20;
const MAX_MEDIA = 12;

function optionalText(value, name, max) {
  if (value === undefined || value === null) return '';
  if (typeof value !== 'string') throw invalid(`${name} must be text`);
  const text = value.trim();
  if (text.length > max) throw invalid(`${name} is too long`);
  return text;
}

function optionalUrl(value) {
  const text = optionalText(value, 'location_url', 500);
  if (!text) return '';
  let parsed;
  try { parsed = new URL(text); } catch { throw invalid('location_url must be a valid URL'); }
  if (!['http:', 'https:'].includes(parsed.protocol)) {
    throw invalid('location_url must use http or https');
  }
  return text;
}

function optionalBoolean(value, name) {
  if (value === undefined || value === null) return false;
  if (typeof value !== 'boolean') throw invalid(`${name} must be a boolean`);
  return value;
}

function imageMime(value, name) {
  if (typeof value !== 'string' || !IMAGE_MIMES.has(value)) {
    throw invalid(`${name} must be image/jpeg, image/png or image/webp`);
  }
  return value;
}

function mediaMime(value, kind, name) {
  const allowed = kind === 'video' ? VIDEO_MIMES : IMAGE_MIMES;
  if (typeof value !== 'string' || !allowed.has(value)) {
    throw invalid(`${name} is not an allowed ${kind} mime type`);
  }
  return value;
}

function base64Value(value, name, maxBytes) {
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string' || value.length % 4 !== 0 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) {
    throw invalid(`${name} must be base64 text`);
  }
  const bytes = Buffer.from(value, 'base64');
  if (!bytes.length || bytes.length > maxBytes) {
    throw invalid(`${name} exceeds the allowed size`);
  }
  return value;
}

function expiresAt(value, name) {
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string' || !Number.isFinite(Date.parse(value))) {
    throw invalid(`${name} must be an ISO date`);
  }
  return new Date(value).toISOString();
}

export function normalizeStorefront(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw invalid('storefront body must be an object');
  }
  const bannerBase64 = base64Value(body.banner_base64, 'banner_base64', MAX_BANNER_BYTES);
  const bannerMime = bannerBase64 ? imageMime(body.banner_mime, 'banner_mime') : null;

  const rawAds = body.ads === undefined || body.ads === null ? [] : body.ads;
  if (!Array.isArray(rawAds) || rawAds.length > MAX_ADS) {
    throw invalid(`ads must be an array of at most ${MAX_ADS} items`);
  }
  let adsTotal = 0;
  const ads = rawAds.map((ad, index) => {
    if (!ad || typeof ad !== 'object' || Array.isArray(ad)) {
      throw invalid(`ads[${index}] must be an object`);
    }
    const image = base64Value(ad.image_base64, `ads[${index}].image_base64`, MAX_IMAGE_BYTES);
    if (image) {
      adsTotal += Buffer.from(image, 'base64').length;
      if (adsTotal > MAX_TOTAL_ADS_BYTES) throw invalid('storefront ads are too large');
    }
    return {
      title: assertText(ad.title, `ads[${index}].title`, 120),
      body: optionalText(ad.body, `ads[${index}].body`, 500),
      image_base64: image,
      image_mime: image ? imageMime(ad.image_mime, `ads[${index}].image_mime`) : null,
      expires_at: expiresAt(ad.expires_at, `ads[${index}].expires_at`),
    };
  });

  const rawMedia = body.media === undefined || body.media === null ? [] : body.media;
  if (!Array.isArray(rawMedia) || rawMedia.length > MAX_MEDIA) {
    throw invalid(`media must be an array of at most ${MAX_MEDIA} items`);
  }
  let total = 0;
  const media = rawMedia.map((item, index) => {
    if (!item || typeof item !== 'object' || Array.isArray(item)) {
      throw invalid(`media[${index}] must be an object`);
    }
    const kind = item.kind;
    if (kind !== 'image' && kind !== 'video') {
      throw invalid(`media[${index}].kind must be image or video`);
    }
    const data = base64Value(item.data_base64, `media[${index}].data_base64`,
      kind === 'video' ? MAX_VIDEO_BYTES : MAX_IMAGE_BYTES);
    if (!data) throw invalid(`media[${index}].data_base64 is required`);
    total += Buffer.from(data, 'base64').length;
    if (total > MAX_TOTAL_MEDIA_BYTES) throw invalid('storefront media is too large');
    const id = optionalText(item.id, `media[${index}].id`, 80) || randomUUID();
    if (!/^[A-Za-z0-9_-]{1,80}$/.test(id)) throw invalid(`media[${index}].id is invalid`);
    return {
      id,
      kind,
      mime: mediaMime(item.mime, kind, `media[${index}].mime`),
      caption: optionalText(item.caption, `media[${index}].caption`, 200),
      data_base64: data,
    };
  });

  return {
    storeName: optionalText(body.store_name, 'store_name', 160),
    governorate: optionalText(body.governorate, 'governorate', 80),
    market: optionalText(body.market, 'market', 120),
    locationUrl: optionalUrl(body.location_url),
    isOpen: optionalBoolean(body.is_open, 'is_open'),
    bannerMime,
    bannerBase64,
    ads,
    media,
  };
}

function storefrontJson(row, fallbackName) {
  return {
    merchant_id: row.merchant_id,
    store_name: row.store_name || fallbackName || '',
    governorate: row.governorate || '',
    market: row.market || '',
    location_url: row.location_url || '',
    is_open: row.is_open === true,
    banner: row.banner_base64
      ? { mime: row.banner_mime, base64: row.banner_base64 }
      : null,
    ads: Array.isArray(row.ads) ? row.ads : [],
    media: Array.isArray(row.media) ? row.media : [],
    updated_at: row.updated_at ?? null,
  };
}

function summaryJson(row) {
  return {
    merchant_id: row.merchant_id,
    store_name: row.store_name || row.verified_display_name || '',
    governorate: row.governorate || '',
    market: row.market || '',
    is_open: row.is_open === true,
    accepts_bookings: row.accepts_bookings === true,
    updated_at: row.updated_at ?? null,
  };
}

export class StorefrontService {
  constructor(store) {
    this.store = store;
  }

  async _profile(merchantId) {
    const { rows } = await this.store.pool.query(
      'SELECT verified_display_name FROM merchant_profiles WHERE merchant_id=$1',
      [merchantId],
    );
    return rows[0] ?? null;
  }

  async merchant(actor) {
    const { rows } = await this.store.pool.query(`
      SELECT s.store_name, s.governorate, s.market, s.location_url, s.is_open,
             s.banner_mime, s.banner_base64, s.ads, s.media, s.updated_at,
             mp.merchant_id, mp.verified_display_name
      FROM merchant_profiles mp
      LEFT JOIN merchant_storefronts s ON s.merchant_id=mp.merchant_id
      WHERE mp.merchant_id=$1`,
      [actor.id],
    );
    if (!rows.length) throw notFound('Merchant profile not found');
    return storefrontJson(rows[0], rows[0].verified_display_name);
  }

  async save(actor, body) {
    const value = normalizeStorefront(body);
    const { rows } = await this.store.pool.query(`
      INSERT INTO merchant_storefronts
        (merchant_id,store_name,governorate,market,location_url,is_open,
         banner_mime,banner_base64,ads,media,updated_at)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9::jsonb,$10::jsonb,now())
      ON CONFLICT (merchant_id) DO UPDATE SET
        store_name=EXCLUDED.store_name,
        governorate=EXCLUDED.governorate,
        market=EXCLUDED.market,
        location_url=EXCLUDED.location_url,
        is_open=EXCLUDED.is_open,
        banner_mime=EXCLUDED.banner_mime,
        banner_base64=EXCLUDED.banner_base64,
        ads=EXCLUDED.ads,
        media=EXCLUDED.media,
        updated_at=now()
      RETURNING *`,
      [actor.id, value.storeName, value.governorate, value.market,
        value.locationUrl, value.isOpen, value.bannerMime, value.bannerBase64,
        JSON.stringify(value.ads), JSON.stringify(value.media)],
    );
    const profile = await this._profile(actor.id);
    return storefrontJson(rows[0], profile?.verified_display_name);
  }

  async listPublic(actor, { limit } = {}) {
    const n = page(limit);
    const { rows } = await this.store.pool.query(`
      SELECT s.merchant_id, s.store_name, s.governorate, s.market, s.is_open,
             s.updated_at, mp.verified_display_name,
             COALESCE(bs.enabled, false) AS accepts_bookings
      FROM merchant_storefronts s
      JOIN merchant_profiles mp ON mp.merchant_id=s.merchant_id
      LEFT JOIN merchant_booking_settings bs ON bs.merchant_id=s.merchant_id
      ORDER BY s.is_open DESC, s.updated_at DESC, s.merchant_id ASC
      LIMIT $1`,
      [n],
    );
    return { items: rows.map(summaryJson), next_cursor: null };
  }

  async publicDetail(actor, merchantId) {
    const id = assertText(merchantId, 'merchant_id', 200);
    const { rows } = await this.store.pool.query(`
      SELECT s.store_name, s.governorate, s.market, s.location_url, s.is_open,
             s.banner_mime, s.banner_base64, s.ads, s.media, s.updated_at,
             mp.merchant_id, mp.verified_display_name
      FROM merchant_storefronts s
      JOIN merchant_profiles mp ON mp.merchant_id=s.merchant_id
      WHERE s.merchant_id=$1`,
      [id],
    );
    if (!rows.length) throw notFound('Published storefront not found');
    return storefrontJson(rows[0], rows[0].verified_display_name);
  }

  async customer(actor, merchantId) {
    const relationship = await this.store.pool.query(`
      SELECT 1 FROM merchant_relationships
      WHERE merchant_id=$1 AND customer_id=$2 AND status='approved'
      LIMIT 1`,
      [merchantId, actor.id],
    );
    if (!relationship.rowCount) {
      throw notFound('المتجر متاح فقط للعملاء المرتبطين بالتاجر بموافقة الطرفين');
    }
    const { rows } = await this.store.pool.query(`
      SELECT s.store_name, s.governorate, s.market, s.location_url, s.is_open,
             s.banner_mime, s.banner_base64, s.ads, s.media, s.updated_at,
             mp.merchant_id, mp.verified_display_name
      FROM merchant_profiles mp
      LEFT JOIN merchant_storefronts s ON s.merchant_id=mp.merchant_id
      WHERE mp.merchant_id=$1`,
      [merchantId],
    );
    if (!rows.length) throw notFound('Merchant profile not found');
    return storefrontJson(rows[0], rows[0].verified_display_name);
  }
}
