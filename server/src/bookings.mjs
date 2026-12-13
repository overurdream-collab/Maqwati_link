import { fromTenThousandths, toTenThousandths } from './decimal.mjs';
import { commercialAvailability } from './commercial_policy.mjs';
import { createHash, randomUUID } from 'node:crypto';
import {
  ApiError,
  assertText,
  currency,
  decodeCursor,
  encodeCursor,
  idempotencyKey,
  money,
  page,
  uuid,
} from './validation.mjs';

const invalid = (message) => new ApiError(422, 'invalid_input', message);
const conflict = (message) => new ApiError(409, 'conflict', message);

const STATUSES = [
  'awaiting_confirmation',
  'confirmed',
  'preparing',
  'ready',
  'collected',
  'cancelled',
];
const SETTLEMENTS = ['unknown', 'paid', 'unpaid'];
const BOOKING_CUTOFF_HOUR_SANAA = 15;
const MERCHANT_TRANSITIONS = {
  awaiting_confirmation: ['confirmed', 'cancelled'],
  confirmed: ['preparing', 'collected', 'cancelled'],
  preparing: ['ready', 'collected', 'cancelled'],
  ready: ['collected', 'cancelled'],
  collected: [],
  cancelled: [],
};
const CUSTOMER_CANCELLABLE = new Set(['awaiting_confirmation', 'confirmed']);

const BOOKING_COLUMNS = `
  b.id, b.merchant_id, mp.verified_display_name AS merchant_display_name,
  b.customer_id, b.customer_name, b.customer_phone, b.item, b.bundles,
  to_char(b.booking_day, 'YYYY-MM-DD') AS booking_day, b.pickup_time, b.note,
  b.unit_price, b.currency, b.settlement, b.status, b.created_by_role,
  b.created_at, b.created_at::text AS cursor_created_at, b.updated_at, b.debt_operation_id,
  (SELECT status FROM relationship_operations o WHERE o.id=b.debt_operation_id) AS debt_status`;

function bookingJson(row) {
  return {
    booking_id: row.id,
    merchant_id: row.merchant_id,
    merchant_display_name: row.merchant_display_name,
    customer_id: row.customer_id,
    customer_name: row.customer_name,
    customer_phone: row.customer_phone,
    item: row.item,
    bundles: row.bundles,
    booking_day: row.booking_day,
    pickup_time: row.pickup_time,
    note: row.note,
    unit_price: row.unit_price == null ? null : String(row.unit_price),
    currency: row.currency,
    settlement: row.settlement,
    status: row.status,
    created_by_role: row.created_by_role,
    created_at: row.created_at,
    updated_at: row.updated_at,
    debt_status: row.debt_status ?? null,
  };
}

function settingsJson(row, merchantId) {
  return {
    merchant_id: merchantId,
    enabled: row?.enabled ?? false,
    all_day: row?.all_day ?? false,
    opens_at_minute: row?.opens_at_minute ?? 480,
    closes_at_minute: row?.closes_at_minute ?? 1200,
    updated_at: row?.updated_at ?? null,
  };
}

function bool(value, name) {
  if (typeof value !== 'boolean') throw invalid(`${name} must be a boolean`);
  return value;
}

function minute(value, name) {
  if (!Number.isInteger(value) || value < 0 || value > 1439) {
    throw invalid(`${name} must be an integer from 0 to 1439`);
  }
  return value;
}

function dayValue(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    throw invalid('booking_day must be YYYY-MM-DD');
  }
  const [year, month, day] = value.split('-').map(Number);
  const parsed = new Date(Date.UTC(year, month - 1, day));
  if (parsed.getUTCFullYear() !== year ||
      parsed.getUTCMonth() !== month - 1 ||
      parsed.getUTCDate() !== day ||
      year < 2000 || year > 2100) {
    throw invalid('booking_day is not a valid date');
  }
  return value;
}

function pickupValue(value) {
  if (typeof value !== 'string' ||
      !/^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/.test(value)) {
    throw invalid('pickup_time must be HH:MM');
  }
  return value;
}

function bundleValue(value) {
  if (!Number.isInteger(value) || value < 1 || value > 10000) {
    throw invalid('bundles must be an integer from 1 to 10000');
  }
  return value;
}

function settlementValue(value) {
  if (value === undefined || value === null) return 'unknown';
  if (!SETTLEMENTS.includes(value)) throw invalid('unsupported settlement');
  return value;
}

function statusValue(value) {
  if (!STATUSES.includes(value)) throw invalid('unsupported booking status');
  return value;
}

function optionalNote(value) {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') throw invalid('note must be text');
  const note = value.trim();
  if (!note) return null;
  if (note.length > 500) throw invalid('note must be at most 500 characters');
  return note;
}

function optionalPrice(value) {
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string') {
    throw invalid('unit_price must be a decimal string');
  }
  return money(value);
}

function digest(fields) {
  return createHash('sha256').update(JSON.stringify(fields)).digest('hex');
}

export class BookingService {
  constructor(store) {
    this.store = store;
    this.now = store.now;
  }

  _sanaa(now = this.now()) {
    return new Date(now.getTime() + 3 * 60 * 60 * 1000);
  }

  _today(now = this.now()) {
    const local = this._sanaa(now);
    return `${local.getUTCFullYear()}-${String(local.getUTCMonth() + 1).padStart(2, '0')}-${String(local.getUTCDate()).padStart(2, '0')}`;
  }

  _effectiveBookingDay(requestedDay, now) {
    const sanaa = this._sanaa(now);
    if (requestedDay !== this._today(now) || sanaa.getUTCHours() < BOOKING_CUTOFF_HOUR_SANAA) {
      return requestedDay;
    }
    sanaa.setUTCDate(sanaa.getUTCDate() + 1);
    return dayValue(sanaa.toISOString().slice(0,10));
  }

  _windowOpen(settings, now = this.now()) {
    if (!settings.enabled) return false;
    if (settings.all_day) return true;
    if (settings.opens_at_minute === settings.closes_at_minute) return false;
    const local = this._sanaa(now);
    const minute = local.getUTCHours() * 60 + local.getUTCMinutes();
    if (settings.opens_at_minute < settings.closes_at_minute) {
      return minute >= settings.opens_at_minute &&
        minute < settings.closes_at_minute;
    }
    return minute >= settings.opens_at_minute ||
      minute < settings.closes_at_minute;
  }

  async _settings(c, merchantId) {
    const { rows } = await c.query(
      `SELECT merchant_id,enabled,all_day,opens_at_minute,closes_at_minute,updated_at
       FROM merchant_booking_settings WHERE merchant_id=$1`,
      [merchantId],
    );
    const result = settingsJson(rows[0], merchantId);
    result.enabled = result.enabled && await commercialAvailability(c, merchantId, 'bookings');
    return result;
  }

  async _assertIntake(c, merchantId, bookingDay, now) {
    const settings = await this._settings(c, merchantId);
    if (bookingDay < this._today(now)) {
      throw invalid('لا يمكن إنشاء حجز ليوم مضى');
    }
    if (!settings.enabled) {
      throw conflict('باب الحجوزات مغلق حالياً');
    }
    if (!settings.all_day &&
        settings.opens_at_minute === settings.closes_at_minute) {
      throw conflict('ساعات استقبال الحجوزات غير صحيحة');
    }
    if (!this._windowOpen(settings, now)) {
      throw conflict('الوقت خارج ساعات استقبال الحجوزات');
    }
  }

  async _relationship(c, merchantId, customerId) {
    const { rows } = await c.query(`
      SELECT r.id AS relationship_id, r.merchant_id, r.customer_id,
        r.contact_id, ct.display_name, ct.normalized_phone
      FROM merchant_relationships r
      JOIN merchant_contacts ct
        ON ct.id=r.contact_id AND ct.merchant_id=r.merchant_id
      JOIN verified_contact_links vl
        ON vl.merchant_id=r.merchant_id AND vl.contact_id=r.contact_id
        AND vl.customer_id=r.customer_id
      JOIN customer_phone_evidence ev
        ON ev.proof_reference=vl.proof_reference
        AND ev.customer_id=vl.customer_id
        AND ev.normalized_phone=ct.normalized_phone
        AND ev.revoked_at IS NULL
      WHERE r.merchant_id=$1 AND r.customer_id=$2 AND r.status='approved'
        AND (SELECT COUNT(DISTINCT e.customer_id) FROM customer_phone_evidence e
             WHERE e.normalized_phone=ct.normalized_phone
               AND e.revoked_at IS NULL)=1`,
      [merchantId, customerId],
    );
    if (!rows.length) {
      throw new ApiError(404, 'not_found',
        'الحجز متاح فقط للعملاء المرتبطين بالتاجر بموافقة الطرفين');
    }
    return rows[0];
  }

  async _byId(c, id, { merchantId, customerId } = {}) {
    const params = [id];
    let scope = '';
    if (merchantId !== undefined) {
      params.push(merchantId);
      scope = ' AND b.merchant_id=$2';
    } else if (customerId !== undefined) {
      params.push(customerId);
      scope = ' AND b.customer_id=$2';
    }
    const { rows } = await c.query(`
      SELECT ${BOOKING_COLUMNS}
      FROM bookings b
      JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
      WHERE b.id=$1${scope}`,
      params,
    );
    return rows[0] ? bookingJson(rows[0]) : null;
  }

  async _byKey(c, role, actorId, key) {
    const { rows } = await c.query(`
      SELECT ${BOOKING_COLUMNS}, b.request_digest
      FROM bookings b
      JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
      WHERE b.created_by_role=$1 AND b.created_by=$2 AND b.idempotency_key=$3`,
      [role, actorId, key],
    );
    return rows[0] ?? null;
  }

  async _create(actor, body, key, role) {
    const requestKey = idempotencyKey(key);
    const merchantId = role === 'merchant'
      ? assertText(actor.id, 'merchant_id', 200)
      : assertText(body.merchant_id, 'merchant_id', 200);
    const customerId = role === 'customer'
      ? assertText(actor.id, 'customer_id', 200)
      : assertText(body.customer_id, 'customer_id', 200);
    const item = assertText(body.item, 'item', 160);
    const bundles = bundleValue(body.bundles);
    const requestedDay = dayValue(body.booking_day);
    const pickupTime = pickupValue(body.pickup_time);
    const note = optionalNote(body.note);
    const unitPrice = optionalPrice(body.unit_price);
    const unit = currency(body.currency ?? 'YER');
    const settlement = settlementValue(body.settlement);
    const requestDigest = digest([
      role,
      merchantId,
      customerId,
      item,
      bundles,
      requestedDay,
      pickupTime,
      note,
      unitPrice,
      unit,
      settlement,
    ]);
    const now = this.now();

    return this.store.tx(async (c) => {
      // Serialize concurrent retries for the same idempotency key so one
      // request creates the booking and the other receives the same record.
      await c.query(
        'SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))',
        [`booking:${role}:${actor.id}:${requestKey}`],
      );
      const existing = await this._byKey(c, role, actor.id, requestKey);
      if (existing) {
        if (existing.request_digest.trim() !== requestDigest) {
          throw conflict('نفس مفتاح التكرار استُخدم لطلب حجز مختلف');
        }
        return { booking: bookingJson(existing), replayed: true };
      }

      await c.query('SELECT pg_advisory_xact_lock_shared(hashtextextended($1,0))',
        [`merchant-commerce:${merchantId}`]);
      if (!(await c.query('SELECT 1 FROM merchant_content_verification WHERE merchant_id=$1 AND verified',
        [merchantId])).rowCount)
        throw new ApiError(409,'merchant_verification_required','التاجر غير موثّق لاستقبال الطلبات الجديدة.');
      const relationship = await this._relationship(c, merchantId, customerId);
      await this._assertIntake(c, merchantId, requestedDay, now);
      const bookingDay = this._effectiveBookingDay(requestedDay, now);

      const id = randomUUID();
      await c.query(`
        INSERT INTO bookings
          (id,relationship_id,merchant_id,customer_id,contact_id,
           customer_name,customer_phone,item,bundles,booking_day,pickup_time,
           note,unit_price,currency,settlement,status,created_by_role,created_by,
           idempotency_key,request_digest,created_at,updated_at)
        VALUES
          ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10::date,$11,$12,$13,$14,$15,
           'awaiting_confirmation',$16,$17,$18,$19,$20,$20)`,
        [
          id, relationship.relationship_id, merchantId, customerId,
          relationship.contact_id, relationship.display_name,
          relationship.normalized_phone, item, bundles, bookingDay, pickupTime,
          note, unitPrice, unit, settlement, role, actor.id, requestKey,
          requestDigest, now,
        ]);
      await this.store.audit(c, actor.id, 'booking', id, 'created', {
        merchant_id: merchantId,
        customer_id: customerId,
        created_by_role: role,
        booking_day: bookingDay,
        ...(bookingDay !== requestedDay ? {requested_booking_day:requestedDay} : {}),
      });
      const booking = await this._byId(c, id, { merchantId });
      return { booking, replayed: false };
    });
  }

  createMerchant(actor, body, key) {
    return this._create(actor, body, key, 'merchant');
  }

  createCustomer(actor, body, key) {
    return this._create(actor, body, key, 'customer');
  }

  async settings(actor) {
    return this._settings(this.store.pool, actor.id);
  }

  async customerMerchantSettings(actor, merchantId) {
    await this._relationship(this.store.pool, merchantId, actor.id);
    const settings = await this._settings(this.store.pool, merchantId);
    const verification = await this.store.pool.query(
      'SELECT 1 FROM merchant_content_verification WHERE merchant_id=$1 AND verified',[merchantId],
    );
    return verification.rowCount ? settings : { ...settings, enabled: false };
  }

  async updateSettings(actor, body) {
    const current = await this.settings(actor);
    const enabled = body.enabled === undefined
      ? current.enabled
      : bool(body.enabled, 'enabled');
    const allDay = body.all_day === undefined
      ? current.all_day
      : bool(body.all_day, 'all_day');
    const opens = body.opens_at_minute === undefined
      ? current.opens_at_minute
      : minute(body.opens_at_minute, 'opens_at_minute');
    const closes = body.closes_at_minute === undefined
      ? current.closes_at_minute
      : minute(body.closes_at_minute, 'closes_at_minute');
    if (!allDay && opens === closes) {
      throw invalid('ساعات الاستقبال يجب أن تختلف ما لم يكن اليوم كاملاً');
    }
    return this.store.tx(async (c) => {
      await c.query(`
        INSERT INTO merchant_booking_settings
          (merchant_id,enabled,all_day,opens_at_minute,closes_at_minute,updated_at)
        VALUES($1,$2,$3,$4,$5,now())
        ON CONFLICT (merchant_id) DO UPDATE SET
          enabled=EXCLUDED.enabled,
          all_day=EXCLUDED.all_day,
          opens_at_minute=EXCLUDED.opens_at_minute,
          closes_at_minute=EXCLUDED.closes_at_minute,
          updated_at=now()`,
        [actor.id, enabled, allDay, opens, closes]);
      await this.store.audit(c, actor.id, 'merchant_booking_settings',
        actor.id, 'updated', { enabled, all_day: allDay,
          opens_at_minute: opens, closes_at_minute: closes });
      return this._settings(c, actor.id);
    });
  }

  async arrivals(actor, limit = '50') {
    if (!actor || !['merchant', 'customer'].includes(actor.role)) {
      throw new ApiError(403, 'forbidden', 'Booking participant required');
    }
    if (!/^[1-9][0-9]?$/.test(String(limit)) || Number(limit) > 50) {
      throw invalid('Booking arrivals limit must be between 1 and 50');
    }
    const ownedBy = actor.role === 'merchant' ? 'merchant_id' : 'customer_id';
    // A scoped bounded projection, across all pickup dates. Audit lookup is
    // indexed by entity and emission time. Do not project private booking details.
    const { rows } = await this.store.pool.query(`
      WITH recent AS MATERIALIZED (
        SELECT id, merchant_id, status, created_at, updated_at, created_by_role, item
        FROM bookings WHERE ${ownedBy} = $1
        ORDER BY updated_at DESC, id DESC LIMIT $2
      )
      SELECT b.id, b.status, b.created_at, b.updated_at, b.created_by_role,
        b.item, mp.verified_display_name AS merchant_name,
        CASE
          WHEN b.updated_at = b.created_at THEN b.created_by_role
          WHEN a.action = 'status_changed' THEN 'merchant'
          WHEN a.action IN ('cancelled','customer_confirmed') THEN 'customer'
          ELSE NULL
        END AS updated_by_role
      FROM recent b
      JOIN merchant_profiles mp ON mp.merchant_id = b.merchant_id
      LEFT JOIN LATERAL (
        SELECT action FROM fin08_audit_events
        WHERE entity_type = 'booking' AND entity_id = b.id::text
          AND event_time = b.updated_at AND action IN ('status_changed','cancelled','customer_confirmed')
        ORDER BY id DESC LIMIT 1
      ) a ON b.updated_at <> b.created_at
      ORDER BY b.updated_at DESC, b.id DESC`, [actor.id, Number(limit)]);
    return { scope: 'booking_arrivals', items: rows };
  }

  async listMerchant(actor, { day, status, limit, cursor }) {
    const bookingDay = dayValue(day);
    const bookingStatus = status === undefined || status === null || status === ''
      ? null
      : statusValue(status);
    const n = page(limit);
    const decoded = decodeCursor(cursor, this.store.cursorSecret);
    if (decoded && (decoded.scope !== 'merchant_bookings' ||
        decoded.actor !== actor.id || decoded.day !== bookingDay)) {
      throw invalid('Cursor is invalid for this account or list');
    }
    const snapshot = decoded?.snapshot ?? (await this.store.pool.query(
      'SELECT clock_timestamp()::text AS captured_at')).rows[0].captured_at;
    const { rows } = await this.store.pool.query(`
      SELECT ${BOOKING_COLUMNS}
      FROM bookings b
      JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
      WHERE b.merchant_id=$1 AND b.booking_day=$2::date
        AND b.created_at <= $3::timestamptz
        AND ($4::text IS NULL OR
          (b.pickup_time,b.created_at,b.id)>($4::text,$5::timestamptz,$6::uuid))
        AND ($7::text IS NULL OR b.status=$7)
      ORDER BY b.pickup_time ASC,b.created_at ASC,b.id ASC LIMIT $8`,
      [actor.id, bookingDay, snapshot, decoded?.pickupTime ?? null,
        decoded?.createdAt ?? null, decoded?.id ?? null, bookingStatus, n + 1]);
    const more = rows.length > n;
    const items = rows.slice(0, n).map(bookingJson);
    const last = rows[n - 1];
    const nextCursor = more ? encodeCursor({
      scope: 'merchant_bookings',
      actor: actor.id,
      day: bookingDay,
      snapshot,
      pickupTime: last.pickup_time,
      createdAt: last.cursor_created_at,
      id: last.id,
    }, this.store.cursorSecret) : null;
    return { items, next_cursor: nextCursor };
  }

  async listCustomer(actor, { status, limit, cursor }) {
    const bookingStatus = status === undefined || status === null || status === ''
      ? null
      : statusValue(status);
    const n = page(limit);
    const decoded = decodeCursor(cursor, this.store.cursorSecret);
    if (decoded && (decoded.scope !== 'customer_bookings' ||
        decoded.actor !== actor.id)) {
      throw invalid('Cursor is invalid for this account or list');
    }
    const snapshot = decoded?.snapshot ?? (await this.store.pool.query(
      'SELECT clock_timestamp()::text AS captured_at')).rows[0].captured_at;
    const { rows } = await this.store.pool.query(`
      SELECT ${BOOKING_COLUMNS}
      FROM bookings b
      JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
      WHERE b.customer_id=$1
        AND b.created_at <= $2::timestamptz
        AND ($3::timestamptz IS NULL OR
          (b.created_at,b.id)<($3::timestamptz,$4::uuid))
        AND ($5::text IS NULL OR b.status=$5)
      ORDER BY b.created_at DESC,b.id DESC LIMIT $6`,
      [actor.id, snapshot, decoded?.createdAt ?? null, decoded?.id ?? null,
        bookingStatus, n + 1]);
    const more = rows.length > n;
    const items = rows.slice(0, n).map(bookingJson);
    const last = rows[n - 1];
    const nextCursor = more ? encodeCursor({
      scope: 'customer_bookings',
      actor: actor.id,
      snapshot,
      createdAt: last.cursor_created_at,
      id: last.id,
    }, this.store.cursorSecret) : null;
    return { items, next_cursor: nextCursor };
  }

  async updateMerchantStatus(actor, bookingId, body) {
    const id = uuid(bookingId, 'booking_id');
    const next = statusValue(body.status);
    return this.store.tx(async (c) => {
      const { rows } = await c.query(
        `SELECT id,status,created_by_role FROM bookings WHERE id=$1 AND merchant_id=$2 FOR UPDATE`,
        [id, actor.id]);
      const current = rows[0];
      if (!current) throw new ApiError(404, 'not_found', 'Booking not found');
      if (next === 'confirmed' && current.created_by_role !== 'customer') {
        throw conflict('بانتظار موافقة العميل على هذا الحجز');
      }
      if (next === current.status) {
        return this._byId(c, id, { merchantId: actor.id });
      }
      if (!MERCHANT_TRANSITIONS[current.status].includes(next)) {
        throw conflict('لا يمكن الانتقال إلى هذه الحالة من الحالة الحالية');
      }
      await c.query(
        `UPDATE bookings SET status=$2,updated_at=now() WHERE id=$1`,
        [id, next]);
      await this.store.audit(c, actor.id, 'booking', id, 'status_changed', {
        from: current.status,
        to: next,
      });
      return this._byId(c, id, { merchantId: actor.id });
    });
  }

  async confirmCustomer(actor, bookingId, body) {
    if (actor.role !== 'customer') throw new ApiError(403,'forbidden','Customer required');
    const id = uuid(bookingId, 'booking_id');
    const bundles = bundleValue(body.bundles);
    return this.store.tx(async c => {
      const row = (await c.query(
        'SELECT * FROM bookings WHERE id=$1 AND customer_id=$2 FOR UPDATE',
        [id, actor.id])).rows[0];
      if (!row) throw new ApiError(404,'not_found','Booking not found');
      if (row.created_by_role !== 'merchant') throw conflict('لا يمكنك اعتماد حجز أرسلته أنت');
      if (row.status === 'confirmed' && row.bundles === bundles) {
        return this._byId(c,id,{customerId: actor.id});
      }
      if (row.status !== 'awaiting_confirmation') throw conflict('الحجز لا ينتظر الموافقة');
      const rel = await this.store.ledger.relationship(c,actor,row.relationship_id,{lock:true,write:true});
      if (rel.status !== 'approved') throw conflict('لا توجد علاقة معتمدة');
      await c.query("UPDATE bookings SET status='confirmed',bundles=$2,updated_at=now() WHERE id=$1",
        [id,bundles]);
      await this.store.audit(c,actor.id,'booking',id,'customer_confirmed',{bundles});
      return this._byId(c,id,{customerId: actor.id});
    });
  }

  async merchantBatch(actor, body) {
    if (actor.role !== 'merchant') throw new ApiError(403,'forbidden','Merchant required');
    const action = body.action;
    if (!['approve','deliver','debt'].includes(action)) throw invalid('إجراء غير مدعوم');
    if (!Array.isArray(body.booking_ids) || !body.booking_ids.length || body.booking_ids.length > 100) {
      throw invalid('حدد من حجز واحد إلى 100 حجز');
    }
    const ids = body.booking_ids.map(id => uuid(id,'booking_id').toLowerCase());
    if (new Set(ids).size !== ids.length) throw invalid('قائمة الحجوزات تحتوي تكراراً');
    const prices = new Map();
    if (body.unit_prices !== undefined) {
      if (action !== 'debt' || body.unit_prices === null ||
          typeof body.unit_prices !== 'object' || Array.isArray(body.unit_prices)) {
        throw invalid('أسعار الوحدات متاحة عند تحويل الحجوزات فقط');
      }
      const selected = new Set(ids);
      for (const [rawId, value] of Object.entries(body.unit_prices)) {
        const id = uuid(rawId,'booking_id');
        if (!selected.has(id) || prices.has(id)) throw invalid('الحجز غير محدد أو مكرر');
        const price = optionalPrice(value);
        if (price == null) throw invalid('أدخل سعر وحدة صالحاً');
        prices.set(id,price);
      }
    }
    if (action === 'debt' && body.confirm_unpaid !== true) {
      throw invalid('أكد أن الأصناف سُلّمت ولم تُسدّد');
    }

    return this.store.tx(async c => {
      const {rows} = await c.query(
        'SELECT * FROM bookings WHERE merchant_id=$1 AND id=ANY($2::uuid[]) ORDER BY id FOR UPDATE',
        [actor.id,ids]);
      if (rows.length !== ids.length) throw new ApiError(404,'not_found','أحد الحجوزات غير متاح');
      // Ledger locks phone ownership; acquire it in canonical order before any
      // per-customer write or shared quota lock across the entire batch.
      if (action === 'debt') {
        const phones = (await c.query(`
          SELECT DISTINCT normalized_phone FROM merchant_contacts
          WHERE merchant_id=$1 AND id=ANY($2::uuid[]) ORDER BY normalized_phone`,
          [actor.id,rows.map(row => row.contact_id)])).rows;
        for (const phone of phones) await this.store.lockPhone(c,phone.normalized_phone);
      }
      for (const row of rows) {
        if (action === 'debt') {
          const price = prices.get(row.id);
          if (row.debt_operation_id) {
            if (price != null && toTenThousandths(price) !== toTenThousandths(row.unit_price)) {
              throw conflict('سبق تحويل الحجز بسعر مختلف');
            }
            continue;
          }
          if (row.status !== 'collected' || row.settlement === 'paid') {
            throw conflict('لا يُحوّل إلا حجز تم تسليمه ولم يُسدّد');
          }
          if (price != null && row.unit_price != null &&
              toTenThousandths(price) !== toTenThousandths(row.unit_price)) {
            throw conflict('لا يمكن استبدال سعر الحجز عند التحويل');
          }
          const unitPrice = row.unit_price ?? price;
          if (unitPrice == null) throw conflict('حدد سعر الوحدة للحجز قبل تحويله');
          const amount = money(fromTenThousandths(toTenThousandths(unitPrice) * BigInt(row.bundles)));
          const result = await this.store.ledger.createBookingDebt(c,actor,row.relationship_id,{
            amount,currency:row.currency,description:`حجز: ${row.item} × ${row.bundles}`,
          },`booking-debt:${row.id}:${randomUUID()}`);
          if (result.status !== 'pending' || result.ledger_posted) throw conflict('تعذر حفظ الطلب معلقاً');
          await c.query(
            "UPDATE bookings SET debt_operation_id=$2,unit_price=$3,settlement='unpaid' WHERE id=$1",
            [row.id,result.operation_id,unitPrice]);
          await this.store.audit(c,actor.id,'booking',row.id,'debt_requested',{operation_id:result.operation_id});
          continue;
        }
        const next = action === 'approve' ? 'confirmed' : 'collected';
        if (action === 'approve' && row.created_by_role !== 'customer') {
          throw conflict('حجوزات التاجر تنتظر موافقة العميل');
        }
        if (row.status === next) continue;
        if (!MERCHANT_TRANSITIONS[row.status].includes(next)) {
          throw conflict(action === 'approve' ? 'أحد الحجوزات لا ينتظر الاعتماد' : 'اعتمد الحجز قبل التسليم');
        }
        await c.query('UPDATE bookings SET status=$2,updated_at=now() WHERE id=$1',[row.id,next]);
        await this.store.audit(c,actor.id,'booking',row.id,'status_changed',{from:row.status,to:next});
      }
      const result = await c.query(`
        SELECT ${BOOKING_COLUMNS} FROM bookings b
        JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
        WHERE b.merchant_id=$1 AND b.id=ANY($2::uuid[]) ORDER BY b.id`,[actor.id,ids]);
      return {items:result.rows.map(bookingJson),next_cursor:null};
    });
  }

  async cancelCustomer(actor, bookingId) {
    const id = uuid(bookingId, 'booking_id');
    return this.store.tx(async (c) => {
      const { rows } = await c.query(
        `SELECT id,status FROM bookings WHERE id=$1 AND customer_id=$2 FOR UPDATE`,
        [id, actor.id]);
      const current = rows[0];
      if (!current) throw new ApiError(404, 'not_found', 'Booking not found');
      if (!CUSTOMER_CANCELLABLE.has(current.status)) {
        throw conflict('لا يمكن إلغاء الحجز في حالته الحالية');
      }
      await c.query(
        `UPDATE bookings SET status='cancelled',updated_at=now() WHERE id=$1`,
        [id]);
      await this.store.audit(c, actor.id, 'booking', id, 'cancelled', {
        from: current.status,
      });
      return this._byId(c, id, { customerId: actor.id });
    });
  }
}
