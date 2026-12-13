import { readHomeBanners, normalizeHomeBannerUpdate, updateHomeBanners } from '../home_banners.mjs';
import { EngagementService } from '../engagement.mjs';
import { randomUUID, createHash } from 'node:crypto';
import { ApiError } from '../validation.mjs';
import { StaffService } from '../staff.mjs';
import { planSettings, SubscriptionService } from '../subscriptions.mjs';
import { COMMERCIAL_SERVICES } from '../commercial_policy.mjs';

const bad = (message) => new ApiError(400, 'invalid_admin_input', message);
const absent = () => new ApiError(404, 'not_found', 'السجل غير موجود.');
const conflict = () =>
  new ApiError(
    409,
    'admin_conflict',
    'تغير السجل. حدّث الصفحة ثم أعد المحاولة.',
  );
const uuid = (value) => {
  if (
    !/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(
      value ?? '',
    )
  )
    throw bad('معرّف غير صالح.');
  return value;
};
const text = (value, min, max) => {
  if (
    typeof value !== 'string' ||
    value.trim().length < min ||
    value.trim().length > max
  )
    throw bad('تحقق من الحقول النصية.');
  return value.trim();
};
const boolean = (value) => {
  if (typeof value !== 'boolean') throw bad('حالة غير صالحة.');
  return value;
};
function version(value) {
  if (!Number.isSafeInteger(value) || value < 1)
    throw bad('نسخة السجل غير صالحة.');
  return value;
}
function paging(params) {
  const offset = Number(params.get('offset') ?? 0);
  if (!Number.isSafeInteger(offset) || offset < 0 || offset > 100000)
    throw bad('صفحة غير صالحة.');
  const q = params.get('q') ?? '';
  if (q.length > 100) throw bad('نص البحث طويل.');
  return {
    offset,
    limit: 20,
    search: '%' + q.trim().replace(/[\\%_]/g, '\\$&') + '%',
  };
}
async function tx(pool, callback) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const value = await callback(client);
    await client.query('COMMIT');
    return value;
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    client.release();
  }
}
async function audit(db, actor, action, entity, before, after, reason) {
  await db.query(
    `INSERT INTO admin_audit_events(id,actor,action,entity_id,before_value,after_value,reason)
    VALUES($1,$2,$3,$4,$5::jsonb,$6::jsonb,$7)`,
    [
      randomUUID(),
      actor,
      action,
      entity,
      JSON.stringify(before),
      JSON.stringify(after),
      text(reason, 3, 500),
    ],
  );
}

export class AdminService {
  homeBanners() {
    return readHomeBanners(this.finance);
  }

  async publishHomeBanners(actor, body) {
    const before = await this.homeBanners();
    const config = await normalizeHomeBannerUpdate(body, before.items);
    return tx(this.finance, db => updateHomeBanners(db, actor, config));
  }

  constructor({ finance, identity }) {
    this.finance = finance;
    this.identity = identity;
    this.engagement = new EngagementService({
      pool: finance,
      tx: (callback) => tx(finance, callback),
    });
    this.staff = new StaffService({
      pool: finance,
      tx: (callback) => tx(finance, callback),
    });
    this.billing = new SubscriptionService({
      pool: finance,
      tx: (callback) => tx(finance, callback),
    });
  }

  async syncCommercialProfiles(actor, body) {
    text(body.reason, 3, 500);
    return tx(this.finance, async (db) => {
      const cutoff = new Date();
      let cursor = '',
        count = 0;
      for (;;) {
        const rows = (
          await this.identity.query(
            'SELECT subject::text,role,display_name,phone,created_at FROM identity_accounts WHERE finance_provisioned_at IS NOT NULL AND subject::text>$1 AND created_at<=$2 ORDER BY subject::text LIMIT 500',
            [cursor, cutoff],
          )
        ).rows;
        for (const row of rows)
          await db.query(
            'INSERT INTO subscription_account_profiles(subject,account_type,account_name,phone,registered_at) VALUES($1,$2,$3,$4,$5) ON CONFLICT(subject,account_type) DO UPDATE SET account_name=EXCLUDED.account_name,phone=COALESCE(subscription_account_profiles.phone,EXCLUDED.phone)',
            [
              row.subject,
              row.role,
              row.display_name,
              row.phone,
              row.created_at,
            ],
          );
        count += rows.length;
        if (rows.length < 500) break;
        cursor = rows.at(-1).subject;
      }
      await audit(
        db,
        actor,
        'commercial.profiles.synced',
        'profiles',
        null,
        { count },
        body.reason,
      );
      return { count };
    });
  }
  async overview() {
    const [finance, identities, currencies, activity] = await Promise.all([
      this.finance.query(`SELECT
        (SELECT count(*)::int FROM merchant_profiles) AS merchants,
        (SELECT count(*)::int FROM merchant_storefronts) AS stores,
        (SELECT count(*)::int FROM bookings WHERE status NOT IN ('collected','cancelled')) AS open_bookings,
        (SELECT count(*)::int FROM merchant_relationships WHERE status='pending') AS pending_relationships,
        (SELECT count(*)::int FROM merchant_subscriptions WHERE status='active' AND ends_at>now()) AS subscriptions,
        (SELECT count(*)::int FROM commercial_plans WHERE enabled) AS plans`),
      this.identity.query(`SELECT count(*)::int AS accounts,
        count(*) FILTER(WHERE role='customer')::int AS customers FROM identity_accounts`),
      this.finance.query(`SELECT currency,
        COALESCE(sum(amount) FILTER(WHERE type='debt'),0)::text AS debts,
        COALESCE(sum(amount) FILTER(WHERE type='payment'),0)::text AS payments,
        sum(CASE WHEN type='debt' THEN amount ELSE -amount END)::text AS balance
        FROM financial_movements GROUP BY currency ORDER BY currency`),
      this.finance
        .query(`SELECT to_char(d,'YYYY-MM-DD') AS day,count(f.id)::int AS count
        FROM generate_series(current_date-13,current_date,'1 day') d
        LEFT JOIN financial_movements f ON f.posted_at>=d AND f.posted_at<d+interval '1 day'
        GROUP BY d ORDER BY d`),
    ]);
    return {
      ...finance.rows[0],
      ...identities.rows[0],
      currencies: currencies.rows,
      activity: activity.rows,
      updated_at: new Date().toISOString(),
    };
  }

  async list(kind, params) {
    const { offset, limit, search } = paging(params);
    let result;
    if (kind === 'accounts') {
      const role = params.get('role') || null;
      if (role && !['merchant', 'customer'].includes(role))
        throw bad('نوع حساب غير صالح.');
      result = await this.identity.query(
        `SELECT a.subject,a.phone,a.role,a.display_name,a.created_at,a.last_login_at,
        (SELECT count(*)::int FROM identity_sessions s WHERE s.subject=a.subject
          AND s.revoked_at IS NULL AND s.expires_at>now()) AS active_sessions,count(*) OVER()::int AS total
        FROM identity_accounts a WHERE ($1::text IS NULL OR a.role=$1)
          AND (COALESCE(a.display_name,'') ILIKE $2 OR a.phone ILIKE $2)
        ORDER BY a.created_at DESC,a.subject LIMIT $3 OFFSET $4`,
        [role, search, limit, offset],
      );
    } else if (kind === 'stores') {
      result = await this.finance.query(
        `SELECT s.merchant_id,s.store_name,s.governorate,s.market,s.is_open,s.updated_at,
        COALESCE(m.hidden,false) AS hidden,COALESCE(m.reason,'') AS moderation_reason,
        COALESCE(v.verified,false) AS content_verified,mp.verified_display_name,count(*) OVER()::int AS total
        FROM merchant_storefronts s JOIN merchant_profiles mp ON mp.merchant_id=s.merchant_id
        LEFT JOIN admin_store_moderation m ON m.merchant_id=s.merchant_id
        LEFT JOIN merchant_content_verification v ON v.merchant_id=s.merchant_id
        WHERE (s.store_name ILIKE $1 OR mp.verified_display_name ILIKE $1 OR s.market ILIKE $1)
        ORDER BY s.updated_at DESC,s.merchant_id LIMIT $2 OFFSET $3`,
        [search, limit, offset],
      );
    } else if (kind === 'bookings') {
      result = await this.finance.query(
        `SELECT b.id,b.merchant_id,b.customer_name,b.item,b.bundles,b.booking_day,
        b.pickup_time,b.status,mp.verified_display_name,count(*) OVER()::int AS total
        FROM bookings b JOIN merchant_profiles mp ON mp.merchant_id=b.merchant_id
        WHERE b.customer_name ILIKE $1 OR mp.verified_display_name ILIKE $1 OR b.item ILIKE $1
        ORDER BY b.created_at DESC,b.id LIMIT $2 OFFSET $3`,
        [search, limit, offset],
      );
    } else if (kind === 'movements') {
      result = await this.finance.query(
        `SELECT f.id,f.merchant_id,f.customer_id,f.currency,f.amount::text,f.type,f.posted_at,
        mp.verified_display_name,f.executed_by,(SELECT sm.name FROM staff_memberships sm WHERE sm.merchant_id=f.merchant_id AND sm.employee_id=f.executed_by AND sm.accepted_at<=f.posted_at ORDER BY sm.accepted_at DESC LIMIT 1) AS executor_name,count(*) OVER()::int AS total
        FROM financial_movements f JOIN merchant_profiles mp ON mp.merchant_id=f.merchant_id
        WHERE mp.verified_display_name ILIKE $1 OR f.merchant_id ILIKE $1
        ORDER BY f.posted_at DESC,f.id LIMIT $2 OFFSET $3`,
        [search, limit, offset],
      );
    } else if (kind === 'studio') {
      const mediaKind = params.get('kind') || null;
      if (mediaKind && !['image', 'video'].includes(mediaKind))
        throw bad('نوع وسيط غير صالح.');
      result = await this.finance.query(
        `SELECT i.*,s.store_name,s.media_review_version AS review_version,COALESCE(v.verified,false) AS content_verified,
        (m.reviewed_version IS NOT DISTINCT FROM s.media_review_version AND NOT COALESCE(m.hidden,true)) AS approved,
        (m.reviewed_version IS NOT DISTINCT FROM s.media_review_version AND COALESCE(m.hidden,false)) AS hidden,
        count(*) OVER()::int AS total FROM admin_studio_items i
        JOIN merchant_storefronts s ON s.merchant_id=i.merchant_id
        LEFT JOIN admin_media_moderation m ON m.merchant_id=i.merchant_id AND m.item_key=i.item_key
        LEFT JOIN merchant_content_verification v ON v.merchant_id=i.merchant_id
        WHERE (s.store_name ILIKE $1 OR COALESCE(i.caption,'') ILIKE $1) AND ($4::text IS NULL OR i.kind=$4)
        ORDER BY s.updated_at DESC,i.merchant_id,i.item_key LIMIT $2 OFFSET $3`,
        [search, limit, offset, mediaKind],
      );
    } else if (kind === 'subscriptions') {
      result = await this.finance.query(
        `WITH subscriptions AS (
        SELECT s.subject AS merchant_id,s.account_type,s.plan_snapshot,s.status,s.starts_at,s.ends_at,
          CASE WHEN s.account_type='merchant' THEN COALESCE(m.version,s.version) ELSE s.version END AS version,
          COALESCE(mp.verified_display_name,p.account_name,s.subject) AS verified_display_name
        FROM account_subscriptions s LEFT JOIN merchant_subscriptions m ON m.merchant_id=s.subject AND s.account_type='merchant'
        LEFT JOIN merchant_profiles mp ON mp.merchant_id=s.subject AND s.account_type='merchant'
        LEFT JOIN subscription_account_profiles p ON p.subject=s.subject AND p.account_type=s.account_type
        UNION ALL SELECT m.merchant_id,'merchant',m.plan_snapshot,m.status,m.starts_at,m.ends_at,m.version,mp.verified_display_name
        FROM merchant_subscriptions m JOIN merchant_profiles mp ON mp.merchant_id=m.merchant_id
        WHERE NOT EXISTS(SELECT 1 FROM account_subscriptions s WHERE s.subject=m.merchant_id AND s.account_type='merchant')
      ) SELECT *,count(*) OVER()::int AS total FROM subscriptions WHERE verified_display_name ILIKE $1 OR merchant_id ILIKE $1 ORDER BY ends_at DESC,merchant_id LIMIT $2 OFFSET $3`,
        [search, limit, offset],
      );
    } else if (kind === 'audit') {
      const source = params.get('source') || 'finance';
      if (!['finance', 'identity', 'domain'].includes(source))
        throw bad('مصدر سجل غير صالح.');
      const pool = source === 'identity' ? this.identity : this.finance;
      result =
        source === 'domain'
          ? await pool.query(
              `SELECT id,actor_id AS actor,action,entity_id,event_time AS created_at,metadata AS after_value,
            count(*) OVER()::int AS total FROM fin08_audit_events WHERE actor_id ILIKE $1 OR action ILIKE $1
            ORDER BY event_time DESC,id LIMIT $2 OFFSET $3`,
              [search, limit, offset],
            )
          : await pool.query(
              `SELECT *,count(*) OVER()::int AS total FROM admin_audit_events
            WHERE actor ILIKE $1 OR action ILIKE $1 OR reason ILIKE $1
            ORDER BY created_at DESC,id LIMIT $2 OFFSET $3`,
              [search, limit, offset],
            );
    } else throw absent();
    return {
      items: result.rows,
      total: result.rows[0]?.total ?? offset,
      offset,
      limit,
      has_more:
        result.rows.length === limit &&
        offset + limit < (result.rows[0]?.total ?? 0),
    };
  }

  async plans() {
    return {
      items: (
        await this.finance.query(
          'SELECT *,price::text FROM commercial_plans ORDER BY created_at DESC,id LIMIT 500',
        )
      ).rows,
    };
  }
  async services() {
    return {
      items: (
        await this.finance.query(
          'SELECT * FROM commercial_service_flags ORDER BY id',
        )
      ).rows,
    };
  }
  async savePlan(actor, body, id) {
    const name = text(body.name, 2, 100);
    if (
      typeof body.price !== 'string' ||
      !/^\d{1,16}(?:\.\d{1,4})?$/.test(body.price) ||
      !['YER', 'SAR', 'USD'].includes(body.currency) ||
      !Number.isInteger(body.duration_days) ||
      body.duration_days < 1 ||
      body.duration_days > 3660 ||
      !Array.isArray(body.services) ||
      body.services.some((s) => !COMMERCIAL_SERVICES.includes(s))
    )
      throw bad('تحقق من السعر والعملة ومدة الباقة والخدمات.');
    const settings = planSettings(body);
    const enabled = boolean(body.enabled);
    return tx(this.finance, async (db) => {
      const before = id
        ? (
            await db.query(
              'SELECT *,price::text FROM commercial_plans WHERE id=$1 FOR UPDATE',
              [uuid(id)],
            )
          ).rows[0]
        : null;
      if (id && !before) throw absent();
      if (before && before.version !== version(body.version)) throw conflict();
      const planId = id ?? randomUUID();
      const values = [
        planId,
        name,
        body.price,
        body.currency,
        body.duration_days,
        JSON.stringify([...new Set(body.services)]),
        enabled,
      ];
      const after = (
        await db.query(
          `INSERT INTO commercial_plans(id,name,price,currency,duration_days,services,enabled)
        VALUES($1,$2,$3,$4,$5,$6::jsonb,$7) ON CONFLICT(id) DO UPDATE SET
        name=EXCLUDED.name,price=EXCLUDED.price,currency=EXCLUDED.currency,duration_days=EXCLUDED.duration_days,
        services=EXCLUDED.services,enabled=EXCLUDED.enabled,version=commercial_plans.version+1,updated_at=now()
        RETURNING *,price::text`,
          values,
        )
      ).rows[0];
      await db.query(
        'UPDATE commercial_plans SET account_type=$2,tier=$3,features=$4::jsonb,limits=$5::jsonb,staff_permissions=$6::jsonb WHERE id=$1',
        [
          planId,
          settings.account_type,
          settings.tier,
          JSON.stringify(settings.features),
          JSON.stringify(settings.limits),
          JSON.stringify(settings.staff_permissions),
        ],
      );
      Object.assign(after, settings);
      await audit(
        db,
        actor,
        before ? 'plan.updated' : 'plan.created',
        planId,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }

  async assignPlan(actor, merchantId, body) {
    text(merchantId, 1, 200);
    return tx(this.finance, async (db) => {
      // Serialize assignments even when this merchant has no subscription yet.
      const merchant = await db.query(
        'SELECT merchant_id FROM merchant_profiles WHERE merchant_id=$1 FOR UPDATE',
        [merchantId],
      );
      if (!merchant.rowCount) throw absent();
      const plan = (
        await db.query(
          'SELECT *,price::text FROM commercial_plans WHERE id=$1 AND enabled FOR SHARE',
          [uuid(body.plan_id)],
        )
      ).rows[0];
      if (!plan) throw bad('اختر باقة مفعلة.');
      const before =
        (
          await db.query(
            'SELECT * FROM merchant_subscriptions WHERE merchant_id=$1',
            [merchantId],
          )
        ).rows[0] ?? null;
      // Full historical snapshots are retained in the append-only audit table.
      const after = (
        await db.query(
          `INSERT INTO merchant_subscriptions(merchant_id,plan_id,plan_snapshot,status,starts_at,ends_at)
        VALUES($1,$2,$3::jsonb,'active',now(),now()+$4*interval '1 day')
        ON CONFLICT(merchant_id) DO UPDATE SET plan_id=EXCLUDED.plan_id,plan_snapshot=EXCLUDED.plan_snapshot,
        status='active',starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,
        version=merchant_subscriptions.version+1,updated_at=now() RETURNING *`,
          [merchantId, plan.id, JSON.stringify(plan), plan.duration_days],
        )
      ).rows[0];
      await audit(
        db,
        actor,
        'subscription.assigned',
        merchantId,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async subscriptionStatus(actor, merchantId, body) {
    if (body.account_type === 'customer')
      return this.customerSubscriptionStatus(actor, merchantId, body);
    if (!['active', 'paused', 'cancelled'].includes(body.status))
      throw bad('حالة اشتراك غير صالحة.');
    return tx(this.finance, async (db) => {
      const before = (
        await db.query(
          'SELECT *,ends_at>now() AS current FROM merchant_subscriptions WHERE merchant_id=$1 FOR UPDATE',
          [merchantId],
        )
      ).rows[0];
      if (!before) throw absent();
      if (before.version !== version(body.version)) throw conflict();
      if (body.status === 'active' && !before.current)
        throw bad('انتهت المدة. فعّل باقة جديدة لتجديد الاشتراك.');
      const after = (
        await db.query(
          'UPDATE merchant_subscriptions SET status=$2,version=version+1,updated_at=now() WHERE merchant_id=$1 RETURNING *',
          [merchantId, body.status],
        )
      ).rows[0];
      await db.query(
        "UPDATE account_subscriptions SET status=$2,version=version+1 WHERE subject=$1 AND account_type='merchant'",
        [merchantId, body.status],
      );
      await audit(
        db,
        actor,
        'subscription.status',
        merchantId,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async customerSubscriptionStatus(actor, subject, body) {
    if (!['active', 'paused', 'cancelled'].includes(body.status))
      throw bad('حالة غير صالحة.');
    return tx(this.finance, async (db) => {
      const before = (
        await db.query(
          "SELECT *,ends_at>now() AS current FROM account_subscriptions WHERE subject=$1 AND account_type='customer' FOR UPDATE",
          [subject],
        )
      ).rows[0];
      if (!before) throw absent();
      if (before.version !== version(body.version)) throw conflict();
      if (body.status === 'active' && !before.current)
        throw bad('انتهت المدة. يلزم طلب تجديد معتمد.');
      const after = (
        await db.query(
          "UPDATE account_subscriptions SET status=$2,version=version+1 WHERE subject=$1 AND account_type='customer' RETURNING *",
          [subject, body.status],
        )
      ).rows[0];
      await audit(
        db,
        actor,
        'subscription.status',
        subject,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async setService(actor, id, body) {
    if (!COMMERCIAL_SERVICES.includes(id))
      throw bad('الخدمة غير قابلة للإيقاف من هذه اللوحة.');
    const enabled = boolean(body.enabled);
    return tx(this.finance, async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM commercial_service_flags WHERE id=$1 FOR UPDATE',
          [id],
        )
      ).rows[0];
      if (!before) throw absent();
      if (before.version !== version(body.version)) throw conflict();
      const after = (
        await db.query(
          'UPDATE commercial_service_flags SET enabled=$2,version=version+1,updated_at=now() WHERE id=$1 RETURNING *',
          [id, enabled],
        )
      ).rows[0];
      await audit(db, actor, 'service.updated', id, before, after, body.reason);
      return after;
    });
  }
  async revokeSessions(actor, subject, body) {
    return tx(this.identity, async (db) => {
      const account = (
        await db.query(
          'SELECT subject FROM identity_accounts WHERE subject=$1 FOR UPDATE',
          [uuid(subject)],
        )
      ).rows[0];
      if (!account) throw absent();
      const rows = await db.query(
        'UPDATE identity_sessions SET revoked_at=now() WHERE subject=$1 AND revoked_at IS NULL RETURNING id',
        [subject],
      );
      await audit(
        db,
        actor,
        'sessions.revoked',
        subject,
        { active: rows.rowCount },
        { active: 0 },
        body.reason,
      );
      return { revoked: rows.rowCount };
    });
  }
  async moderateStore(actor, merchantId, body) {
    const hidden = boolean(body.hidden);
    return tx(this.finance, async (db) => {
      if (
        !(
          await db.query(
            'SELECT merchant_id FROM merchant_storefronts WHERE merchant_id=$1 FOR UPDATE',
            [merchantId],
          )
        ).rowCount
      )
        throw absent();
      const before = (
        await db.query(
          'SELECT hidden,reason FROM admin_store_moderation WHERE merchant_id=$1',
          [merchantId],
        )
      ).rows[0] ?? { hidden: false };
      const after = { hidden, reason: text(body.reason, 3, 500) };
      await db.query(
        `INSERT INTO admin_store_moderation(merchant_id,hidden,reason) VALUES($1,$2,$3)
        ON CONFLICT(merchant_id) DO UPDATE SET hidden=EXCLUDED.hidden,reason=EXCLUDED.reason,updated_at=now()`,
        [merchantId, hidden, after.reason],
      );
      await audit(
        db,
        actor,
        'store.visibility',
        merchantId,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async setMerchantContentVerification(actor, merchantId, body) {
    const verified = boolean(body.verified);
    const reason = text(body.reason, 3, 500);
    return tx(this.finance, async db => {
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',
        [`merchant-commerce:${merchantId}`]);
      const store = await db.query('SELECT merchant_id FROM merchant_storefronts WHERE merchant_id=$1 FOR UPDATE',[merchantId]);
      if (!store.rowCount) throw absent();
      const before = (await db.query(
        'SELECT verified,reason FROM merchant_content_verification WHERE merchant_id=$1',[merchantId],
      )).rows[0] ?? null;
      await db.query(`INSERT INTO merchant_content_verification(merchant_id,verified,reason)
        VALUES($1,$2,$3) ON CONFLICT(merchant_id) DO UPDATE
        SET verified=EXCLUDED.verified,reason=EXCLUDED.reason,decided_at=clock_timestamp()`,[merchantId,verified,reason]);
      if (!verified) await db.query(
        'UPDATE admin_media_moderation SET reviewed_version=NULL WHERE merchant_id=$1 AND reviewed_version IS NOT NULL',
        [merchantId],
      );
      await audit(db, actor, 'merchant.content_verification', merchantId, before, { verified }, reason);
      return { verified };
    });
  }
  async studioContent(merchantId, itemKey, db = this.finance, reviewVersion = null) {
    const row = (
      await db.query(
        'SELECT banner_mime,banner_base64,media,ads,media_review_version FROM merchant_storefronts WHERE merchant_id=$1',
        [merchantId],
      )
    ).rows[0];
    if (!row) throw absent();
    if (reviewVersion !== null && row.media_review_version !== reviewVersion)
      throw new ApiError(409, 'stale_media_review', 'تغير المحتوى. حدّث القائمة وراجعه من جديد.');
    let item;
    if (itemKey === 'banner' && row.banner_base64)
      item = { mime: row.banner_mime, data: row.banner_base64 };
    else if (itemKey.startsWith('media:')) {
      const matches = row.media.filter((m) => 'media:' + m.id === itemKey);
      const media = matches.length === 1 ? matches[0] : null;
      if (media) item = { mime: media.mime, data: media.data_base64 };
    } else if (itemKey.startsWith('ad:')) {
      const matches = row.ads.filter(
        (a) =>
          a.image_base64 &&
          'ad:' + createHash('sha256').update(a.image_base64).digest('hex') ===
            itemKey,
      );
      const ad = matches.length === 1 ? matches[0] : null;
      if (ad) item = { mime: ad.image_mime, data: ad.image_base64 };
    }
    if (
      !item ||
      ![
        'image/jpeg',
        'image/png',
        'image/webp',
        'video/mp4',
        'video/webm',
        'video/quicktime',
      ].includes(item.mime)
    )
      throw absent();
    const data = Buffer.from(item.data, 'base64');
    if (data.length > 8_000_000) throw bad('حجم الوسيط يتجاوز الحد.');
    return { data, mime: item.mime };
  }
  async moderateMedia(actor, merchantId, itemKey, body) {
    const hidden = boolean(body.hidden);
    const revision = body.review_version;
    if (typeof revision !== 'string' || !/^[a-f0-9-]{36}$/.test(revision))
      throw bad('يلزم إصدار المحتوى الذي تمت مراجعته.');
    return tx(this.finance, async (db) => {
      await db.query(
        'SELECT merchant_id FROM merchant_storefronts WHERE merchant_id=$1 FOR UPDATE',
        [merchantId],
      );
      await this.studioContent(merchantId, itemKey, db, revision);
      if (!hidden && !(await db.query(
        'SELECT 1 FROM merchant_content_verification WHERE merchant_id=$1 AND verified',
        [merchantId],
      )).rowCount) throw new ApiError(409,'merchant_review_required','يجب توثيق التاجر للنشر أولًا.');

      const before = (
        await db.query(
          'SELECT hidden,reason,reviewed_version FROM admin_media_moderation WHERE merchant_id=$1 AND item_key=$2',
          [merchantId, itemKey],
        )
      ).rows[0] ?? null;
      const after = { hidden, reason: text(body.reason, 3, 500), reviewed_version: revision };
      await db.query(
        `INSERT INTO admin_media_moderation(merchant_id,item_key,hidden,reason,reviewed_version) VALUES($1,$2,$3,$4,$5)
        ON CONFLICT(merchant_id,item_key) DO UPDATE SET hidden=EXCLUDED.hidden,reason=EXCLUDED.reason,reviewed_version=EXCLUDED.reviewed_version,updated_at=now()`,
        [merchantId, itemKey, hidden, after.reason, revision],
      );
      await audit(
        db,
        actor,
        'media.visibility',
        merchantId + '/' + itemKey,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
}
