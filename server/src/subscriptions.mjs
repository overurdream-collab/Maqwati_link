import {assertReceiptImage} from './receipt_image.mjs';
import { businessDate } from './business_date.mjs';
import { STAFF_PERMISSIONS } from './staff_permissions.mjs';
import {
  trialStatus,
  startTrial,
  configureTrial,
} from './subscription_trials.mjs';
import { randomUUID, createHash } from 'node:crypto';
import { ApiError, idempotencyKey, uuid } from './validation.mjs';

const invalid = (message) => new ApiError(422, 'invalid_subscription', message);
const conflict = (message) =>
  new ApiError(409, 'subscription_conflict', message);
const absent = () => new ApiError(404, 'not_found', 'الطلب غير موجود.');
export const LIMITS = {
  customers: 'عدد العملاء',
  operations: 'العمليات خلال دورة الاشتراك',
  daily_images: 'صور العروض اليومية',
  active_staff: 'الموظفون النشطون',
  total_staff: 'إجمالي الموظفين',
  custom_roles: 'الأدوار المخصصة',
  financial_merchants: 'التجار المرتبطون ماليًا',
  browsed_stores: 'المتاجر العامة المتصفحة',
};
export const FEATURES = {
  store_visibility: 'ظهور المتجر',
  analytics: 'التحليلات',
  financial_assistant: 'المساعد المالي',
  alerts: 'التنبيهات',
  reports: 'التقارير',
  marketing: 'التسويق',
  advertising: 'الإعلانات',
  customer_ratings: 'تقييم العملاء',
  likes: 'الإعجاب',
  ratings: 'التقييم',
  sharing: 'المشاركة',
  favorites: 'المفضلة',
  following: 'المتابعة',
};
export function planSettings(body) {
  const account_type = body.account_type ?? 'merchant';
  const tier = body.tier ?? null;
  if (
    !['merchant', 'customer'].includes(account_type) ||
    (tier !== null && !['basic', 'silver', 'gold'].includes(tier))
  )
    throw invalid('نوع الحساب أو فئة الباقة غير صالح.');
  const limits = body.limits ?? {},
    features = body.features ?? {};
  for (const [value, allowed, check] of [
    [
      limits,
      LIMITS,
      (v) =>
        v === null || (Number.isSafeInteger(v) && v >= 0 && v <= 2147483647),
    ],
    [features, FEATURES, (v) => typeof v === 'boolean'],
  ]) {
    if (
      !value ||
      typeof value !== 'object' ||
      Array.isArray(value) ||
      Object.entries(value).some(
        ([k, v]) => !Object.hasOwn(allowed, k) || !check(v),
      )
    )
      throw invalid('إعدادات الميزات أو الحدود غير صالحة.');
  }
  const merchantOnly = [
    'customers',
    'daily_images',
    'active_staff',
    'total_staff',
    'custom_roles',
  ];
  if (
    Object.keys(limits).some((k) =>
      account_type === 'customer'
        ? merchantOnly.includes(k)
        : ['financial_merchants', 'browsed_stores'].includes(k),
    )
  )
    throw invalid('هذه الحدود لا تخص نوع الحساب المختار.');
  const staff_permissions = body.staff_permissions ?? [];
  if (
    !Array.isArray(staff_permissions) ||
    staff_permissions.some((p) => !Object.hasOwn(STAFF_PERMISSIONS, p)) ||
    (account_type === 'customer' && staff_permissions.length)
  )
    throw invalid('صلاحيات موظفي الباقة غير صالحة.');
  return {
    account_type,
    tier,
    limits,
    features,
    staff_permissions: [...new Set(staff_permissions)],
  };
}
function text(value, min = 1, max = 160) {
  if (
    typeof value !== 'string' ||
    value.trim().length < min ||
    value.trim().length > max ||
    /[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/u.test(value)
  )
    throw invalid('تحقق من الحقول النصية.');
  return value.trim();
}
export function reference(value) {
  if (value == null || value === '') return null;
  const normalized = text(value)
    .normalize('NFKC')
    .replace(/[٠-٩۰-۹]/g, (c) => String(c.charCodeAt(0) % 16))
    .replace(/\s+/g, '')
    .toUpperCase();
  if (!/^[A-Z0-9][A-Z0-9._/-]{0,159}$/.test(normalized))
    throw invalid('رقم المرجع غير صالح. استخدم حروفًا وأرقامًا وشرطات فقط.');
  return normalized;
}
function decimal(value) {
  if (typeof value !== 'string' || !/^\d{1,16}(\.\d{1,4})?$/.test(value))
    throw invalid('مبلغ غير صالح.');
  const [a, b = ''] = value.split('.');
  return BigInt(a) * 10000n + BigInt(b.padEnd(4, '0'));
}
function day(value) {
  if (
    typeof value !== 'string' ||
    !/^\d{4}-\d{2}-\d{2}$/.test(value) ||
    Number.isNaN(Date.parse(value)) ||
    new Date(value).toISOString().slice(0, 10) !== value ||
    value > businessDate()
  )
    throw invalid('تاريخ الإيداع غير صالح أو يقع في المستقبل.');
  return value;
}
export function receipt(body) {
  const encoded = body.receipt_base64,
    mime = body.receipt_mime;
  if (
    typeof encoded !== 'string' ||
    encoded.length > 6666668 ||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)
  )
    throw invalid('أرفق صورة إيصال صحيحة لا تتجاوز 5 ميجابايت.');
  const bytes = Buffer.from(encoded, 'base64');
  if (
    bytes.toString('base64') !== encoded ||
    bytes.length < 12 ||
    bytes.length > 5000000
  )
    throw invalid('حجم صورة الإيصال أو ترميزها غير صالح.');
  const allowed =
    mime === 'image/png'
      ? bytes
          .subarray(0, 8)
          .equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
      : mime === 'image/jpeg'
        ? bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
        : mime === 'image/webp' &&
          bytes.toString('ascii', 0, 4) === 'RIFF' &&
          bytes.toString('ascii', 8, 12) === 'WEBP';
  if (!allowed) throw invalid('نوع صورة الإيصال لا يطابق محتواها.');
  return { bytes, mime };
}
export async function subscriptionAudit(
  db,
  actor,
  action,
  id,
  before,
  after,
  reason,
) {
  await db.query(
    `INSERT INTO admin_audit_events(id,actor,action,entity_id,before_value,after_value,reason) VALUES($1,$2,$3,$4,$5::jsonb,$6::jsonb,$7)`,
    [
      randomUUID(),
      actor,
      action,
      id,
      JSON.stringify(before),
      JSON.stringify(after),
      text(reason, 3, 500),
    ],
  );
}
const participant = (actor) => {
  if (!actor || !['merchant', 'customer'].includes(actor.role))
    throw new ApiError(403, 'forbidden', 'حساب تاجر أو عميل موثق مطلوب.');
};
const summaryColumns =
  'id,subject,account_type,account_name,plan_id,plan_snapshot,kind,payment_account_id,payment_account_snapshot,status,reference,deposit_date,receipt_mime,user_message,admin_message,version,created_at,updated_at';
export class SubscriptionService {
  constructor(store) {
    this.store = store;
  }
  async startTrial(actor) {
    participant(actor);
    return startTrial(this, actor);
  }
  async configureTrial(actor, body) {
    return configureTrial(this, actor, body);
  }
  async catalog(actor) {
    participant(actor);
    const [plans, accounts] = await Promise.all([
      this.store.pool.query(
        "SELECT *,price::text FROM commercial_plans WHERE account_type=$1 AND tier IS NOT NULL AND enabled ORDER BY CASE tier WHEN 'basic' THEN 1 WHEN 'silver' THEN 2 ELSE 3 END",
        [actor.role],
      ),
      this.store.pool.query(
        'SELECT id,provider,recipient,label,instructions FROM subscription_payment_accounts WHERE enabled ORDER BY label,id',
      ),
    ]);
    return {
      items: plans.rows,
      payment_accounts: accounts.rows,
      limit_labels: LIMITS,
      feature_labels: FEATURES,
    };
  }
  async notifications(actor) {
    participant(actor);
    const trial = await trialStatus(this.store.pool, actor);
    if (trial.ending_soon)
      await this.store.pool.query(
        'INSERT INTO subscription_notifications(id,subject,account_type,kind,message,source_event) VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT DO NOTHING',
        [
          randomUUID(),
          actor.id,
          actor.role,
          'trial_ending',
          'تقترب نهاية الفترة التجريبية. اختر الباقة المناسبة؛ لا تحذف الأرصدة أو السجلات السابقة.',
          `trial-ending:${actor.role}:${actor.id}`,
        ],
      );
    return {
      items: (
        await this.store.pool.query(
          'SELECT id,kind,message,created_at FROM subscription_notifications WHERE subject=$1 AND account_type=$2 AND read_at IS NULL ORDER BY created_at DESC,id DESC LIMIT 20',
          [actor.id, actor.role],
        )
      ).rows,
    };
  }
  async acknowledge(actor, id) {
    participant(actor);
    uuid(id, 'notification_id');
    await this.store.pool.query(
      'UPDATE subscription_notifications SET read_at=COALESCE(read_at,now()) WHERE id=$1 AND subject=$2 AND account_type=$3',
      [id, actor.id, actor.role],
    );
    return { ok: true };
  }
  async mine(actor) {
    participant(actor);
    const [requests, periods, notifications, current] = await Promise.all([
      this.store.pool.query(
        `SELECT ${summaryColumns} FROM subscription_requests WHERE subject=$1 AND account_type=$2 ORDER BY created_at DESC,id DESC LIMIT 100`,
        [actor.id, actor.role],
      ),
      this.store.pool.query(
        'SELECT id,plan_snapshot,starts_at,ends_at,EXISTS(SELECT 1 FROM subscription_period_supersessions x WHERE x.period_id=account_subscription_periods.id) AS superseded FROM account_subscription_periods WHERE subject=$1 AND account_type=$2 ORDER BY starts_at DESC,id DESC LIMIT 100',
        [actor.id, actor.role],
      ),
      this.store.pool.query(
        'SELECT id,kind,message,created_at FROM subscription_notifications WHERE subject=$1 AND account_type=$2 ORDER BY created_at DESC,id DESC LIMIT 50',
        [actor.id, actor.role],
      ),
      this.store.pool.query(
        `SELECT * FROM account_subscriptions WHERE subject=$1 AND account_type=$2`,
        [actor.id, actor.role],
      ),
    ]);
    return {
      requests: requests.rows,
      periods: periods.rows,
      notifications: notifications.rows,
      subscription: current.rows[0] ?? null,
      trial: await trialStatus(this.store.pool, actor),
    };
  }
  async create(actor, body, requestKey) {
    participant(actor);
    const planId = uuid(body.plan_id, 'plan_id'),
      accountId = uuid(body.payment_account_id, 'payment_account_id'),
      key = idempotencyKey(requestKey);
    const kind = body.kind ?? 'new';
    if (!['new', 'renewal', 'upgrade'].includes(kind))
      throw invalid('نوع الطلب غير صالح.');
    const digest = createHash('sha256')
      .update(JSON.stringify([planId, accountId, kind]))
      .digest('hex');
    return this.store.tx(async (db) => {
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
        `subscription:${actor.role}:${actor.id}`,
      ]);
      const prior = (
        await db.query(
          `SELECT ${summaryColumns},request_digest FROM subscription_requests WHERE subject=$1 AND account_type=$2 AND idempotency_key=$3`,
          [actor.id, actor.role, key],
        )
      ).rows[0];
      if (prior) {
        if (prior.request_digest !== digest)
          throw conflict('أعيد استخدام مفتاح الطلب بمحتوى مختلف.');
        const { request_digest, ...out } = prior;
        return { ...out, replayed: true };
      }
      const cap = (
        await db.query(
          'SELECT max_pending_requests FROM subscription_policy WHERE id=true',
        )
      ).rows[0].max_pending_requests;
      const pending = (
        await db.query(
          "SELECT count(*)::int count FROM subscription_requests WHERE subject=$1 AND account_type=$2 AND status NOT IN ('active','rejected','cancelled')",
          [actor.id, actor.role],
        )
      ).rows[0].count;
      if (pending >= cap)
        throw conflict(
          'لديك طلبات مفتوحة كافية. تابعها أو ألغِ غير المطلوب قبل إنشاء طلب إضافي.',
        );
      const plan = (
        await db.query(
          'SELECT *,price::text FROM commercial_plans WHERE id=$1 AND account_type=$2 AND tier IS NOT NULL AND enabled FOR SHARE',
          [planId, actor.role],
        )
      ).rows[0];
      const account = (
        await db.query(
          'SELECT id,provider,recipient,label,instructions FROM subscription_payment_accounts WHERE id=$1 AND enabled FOR SHARE',
          [accountId],
        )
      ).rows[0];
      if (!plan || !account)
        throw invalid('اختر باقة وحساب إيداع مفعلين من القائمة.');
      const id = randomUUID();
      const row = (
        await db.query(
          `INSERT INTO subscription_requests(id,subject,account_type,plan_id,plan_snapshot,kind,payment_account_id,payment_account_snapshot,idempotency_key,request_digest) VALUES($1,$2,$3,$4,$5::jsonb,$6,$7,$8::jsonb,$9,$10) RETURNING ${summaryColumns}`,
          [
            id,
            actor.id,
            actor.role,
            plan.id,
            JSON.stringify(plan),
            kind,
            account.id,
            JSON.stringify(account),
            key,
            digest,
          ],
        )
      ).rows[0];
      await db.query(
        'UPDATE subscription_requests SET account_name=(SELECT account_name FROM subscription_account_profiles WHERE subject=$2 AND account_type=$3) WHERE id=$1',
        [id, actor.id, actor.role],
      );
      row.account_name = (
        await db.query(
          'SELECT account_name FROM subscription_requests WHERE id=$1',
          [id],
        )
      ).rows[0].account_name;
      await subscriptionAudit(
        db,
        actor.id,
        'subscription.request.created',
        id,
        null,
        { plan_id: plan.id, account_type: actor.role },
        'إنشاء طلب اشتراك من الحساب الموثق',
      );
      return { ...row, replayed: false };
    });
  }
  async submit(actor, id, body) {
    participant(actor);
    uuid(id, 'request_id');
    const image = receipt(body),
      ref = reference(body.reference),
      depositDate = day(body.deposit_date);
    await assertReceiptImage(image);
    return this.store.tx(async (db) => {
      const row = (
        await db.query(
          'SELECT * FROM subscription_requests WHERE id=$1 AND subject=$2 AND account_type=$3 FOR UPDATE',
          [id, actor.id, actor.role],
        )
      ).rows[0];
      if (!row) throw absent();
      if (
        !['new', 'clarification'].includes(row.status) ||
        row.version !== body.version
      )
        throw conflict('تغيرت حالة الطلب. حدّث الصفحة.');
      // A submitted reference is reserved within this canonical bank/account.
      if (ref) {
        await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
          `deposit:${row.payment_account_id}:${ref}`,
        ]);
        const duplicate = await db.query(
          `SELECT 1 FROM subscription_deposits WHERE payment_account_id=$1 AND reference=$2 AND verified_for_request IS DISTINCT FROM $3::uuid UNION ALL SELECT 1 FROM subscription_requests WHERE payment_account_id=$1 AND reference=$2 AND id<>$3 AND status NOT IN ('rejected','cancelled')`,
          [row.payment_account_id, ref, id],
        );
        if (duplicate.rowCount)
          throw conflict('مرجع الإيداع مستخدم أو قيد المراجعة لطلب آخر.');
      }
      await db.query(
        'INSERT INTO subscription_proofs(id,request_id,submitted_by,reference,deposit_date,mime,data,sha256,request_version) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)',
        [
          randomUUID(),
          id,
          actor.id,
          ref,
          depositDate,
          image.mime,
          image.bytes,
          createHash('sha256').update(image.bytes).digest('hex'),
          row.version,
        ],
      );
      const result = (
        await db.query(
          `UPDATE subscription_requests SET reference=$2,deposit_date=$3,receipt_mime=$4,receipt=$5,user_message=$6,status='reviewing',version=version+1,updated_at=now() WHERE id=$1 RETURNING ${summaryColumns}`,
          [
            id,
            ref,
            depositDate,
            image.mime,
            image.bytes,
            body.message ? text(body.message, 1, 500) : null,
          ],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor.id,
        'subscription.proof.submitted',
        id,
        { status: row.status },
        {
          status: result.status,
          reference: ref,
          receipt_sha256: createHash('sha256')
            .update(image.bytes)
            .digest('hex'),
        },
        'إرسال صورة الإيصال للمراجعة؛ لا تثبت وصول المبلغ',
      );
      return result;
    });
  }
  async cancel(actor, id, body) {
    participant(actor);
    uuid(id, 'request_id');
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT status,version FROM subscription_requests WHERE id=$1 AND subject=$2 AND account_type=$3 FOR UPDATE',
          [id, actor.id, actor.role],
        )
      ).rows[0];
      if (!before) throw absent();
      if (
        ['active', 'rejected', 'cancelled'].includes(before.status) ||
        before.version !== body.version
      )
        throw conflict('لا يمكن إلغاء الطلب بحالته الحالية.');
      const after = (
        await db.query(
          `UPDATE subscription_requests SET status='cancelled',version=version+1,updated_at=now() WHERE id=$1 RETURNING ${summaryColumns}`,
          [id],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor.id,
        'subscription.request.cancelled',
        id,
        before,
        { status: 'cancelled' },
        'إلغاء الطلب بواسطة صاحبه',
      );
      return after;
    });
  }
  async list(params) {
    const offset = Number(params.get('offset') ?? 0),
      status = params.get('status') || null;
    if (
      !Number.isSafeInteger(offset) ||
      offset < 0 ||
      offset > 100000 ||
      (status &&
        ![
          'new',
          'reviewing',
          'verifying',
          'clarification',
          'active',
          'rejected',
          'cancelled',
        ].includes(status))
    )
      throw invalid('تصفية الطلبات غير صالحة.');
    const [rows, counts] = await Promise.all([
      this.store.pool.query(
        `SELECT ${summaryColumns},count(*) OVER()::int AS total FROM subscription_requests WHERE ($1::text IS NULL OR status=$1) ORDER BY created_at DESC,id DESC LIMIT 20 OFFSET $2`,
        [status, offset],
      ),
      this.store.pool.query(
        'SELECT status,count(*)::int AS count FROM subscription_requests GROUP BY status',
      ),
    ]);
    return {
      items: rows.rows,
      total: rows.rows[0]?.total ?? offset,
      offset,
      limit: 20,
      has_more: offset + 20 < (rows.rows[0]?.total ?? 0),
      counts: counts.rows,
    };
  }
  async proofHistory(id) {
    return {
      items: (
        await this.store.pool.query(
          'SELECT id,reference,deposit_date,mime,sha256,created_at FROM subscription_proofs WHERE request_id=$1 ORDER BY created_at,id',
          [uuid(id, 'request_id')],
        )
      ).rows,
    };
  }
  async historicalProof(id) {
    const row = (
      await this.store.pool.query(
        'SELECT data,mime FROM subscription_proofs WHERE id=$1',
        [uuid(id, 'proof_id')],
      )
    ).rows[0];
    if (!row) throw absent();
    return row;
  }
  async proof(id) {
    const row = (
      await this.store.pool.query(
        'SELECT receipt AS data,receipt_mime AS mime FROM subscription_requests WHERE id=$1',
        [uuid(id, 'request_id')],
      )
    ).rows[0];
    if (!row?.data) throw absent();
    return row;
  }
  async review(actor, id, body) {
    if (
      !['reviewing', 'verifying', 'clarification', 'rejected'].includes(
        body.status,
      )
    )
      throw invalid('قرار مراجعة غير صالح.');
    return this.store.tx(async (db) => {
      const row = (
        await db.query(
          'SELECT status,version,subject,account_type FROM subscription_requests WHERE id=$1 FOR UPDATE',
          [uuid(id, 'request_id')],
        )
      ).rows[0];
      if (!row) throw absent();
      if (
        ['active', 'rejected', 'cancelled'].includes(row.status) ||
        row.version !== body.version
      )
        throw conflict('تغير الطلب أو انتهت مراجعته.');
      const message = text(body.reason, 3, 500);
      const after = (
        await db.query(
          `UPDATE subscription_requests SET status=$2,admin_message=$3,version=version+1,updated_at=now() WHERE id=$1 RETURNING ${summaryColumns}`,
          [id, body.status, message],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'subscription.request.reviewed',
        id,
        row,
        { status: body.status, message },
        message,
      );
      await db.query(
        `INSERT INTO subscription_notifications(id,subject,account_type,request_id,kind,message) VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT(request_id,kind) DO NOTHING`,
        [
          randomUUID(),
          row.subject,
          row.account_type,
          id,
          'review:' + after.version,
          message,
        ],
      );
      return after;
    });
  }
  async verifyDeposit(actor, id, body) {
    return this.store.tx(async (db) => {
      const request = (
        await db.query(
          'SELECT * FROM subscription_requests WHERE id=$1 FOR UPDATE',
          [uuid(id, 'request_id')],
        )
      ).rows[0];
      if (!request) throw absent();
      if (
        !['reviewing', 'verifying'].includes(request.status) ||
        !request.receipt ||
        request.version !== body.version
      )
        throw conflict('يجب أن يكون الطلب المرفق قيد المراجعة أو التحقق.');
      const ref = reference(body.reference),
        internal = body.internal_reference === true;
      if (!ref || (request.reference && ref !== request.reference))
        throw invalid('أدخل مرجع الإيداع المطابق أو مرجعًا داخليًا موثقًا.');
      if (!request.reference && !internal)
        throw invalid('الطلب بلا مرجع يتطلب سجل إيداع داخليًا موثقًا.');
      const amount = decimal(body.amount);
      if (
        !['YER', 'SAR', 'USD'].includes(body.currency) ||
        body.currency !== request.plan_snapshot.currency ||
        amount < decimal(request.plan_snapshot.price)
      )
        throw invalid(
          'قيمة الإيداع المتحقق منه لا تغطي السعر والعملة المثبتين.',
        );
      const depositDate = day(body.deposit_date),
        evidence = text(body.evidence, 3, 500);
      const row = (
        await db.query(
          `INSERT INTO subscription_deposits(id,payment_account_id,reference,internal_reference,amount,currency,deposit_date,verified_by,evidence,status,verified_for_request) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,'verified',$10) ON CONFLICT(payment_account_id,reference) DO NOTHING RETURNING id,reference,amount::text,currency,status`,
          [
            randomUUID(),
            request.payment_account_id,
            ref,
            internal,
            body.amount,
            body.currency,
            depositDate,
            actor,
            evidence,
            id,
          ],
        )
      ).rows[0];
      if (!row)
        throw conflict(
          'سُجل هذا الإيداع سابقًا. راجع سجل الإيداعات؛ لا تنشئ مرجعًا بديلًا لنفس التحويل.',
        );
      await subscriptionAudit(
        db,
        actor,
        'subscription.deposit.verified',
        row.id,
        null,
        { ...row, request_id: id, evidence },
        body.reason,
      );
      await db.query(
        `UPDATE subscription_requests SET status='verifying',version=version+1,updated_at=now() WHERE id=$1`,
        [id],
      );
      return row;
    });
  }
  async deposits() {
    return {
      items: (
        await this.store.pool.query(
          `SELECT id,verified_for_request,payment_account_id,reference,internal_reference,amount::text,currency,deposit_date,verified_by,status,used_by_request FROM subscription_deposits ORDER BY created_at DESC,id DESC LIMIT 500`,
        )
      ).rows,
    };
  }
  async approve(actor, id, body) {
    const depositId = uuid(body.deposit_id, 'deposit_id');
    return this.store.tx(async (db) => {
      const request = (
        await db.query(
          'SELECT * FROM subscription_requests WHERE id=$1 FOR UPDATE',
          [uuid(id, 'request_id')],
        )
      ).rows[0];
      if (!request) throw absent();
      const deposit = (
        await db.query(
          'SELECT * FROM subscription_deposits WHERE id=$1 FOR UPDATE',
          [depositId],
        )
      ).rows[0];
      if (!deposit) throw absent();
      if (request.status === 'active') {
        if (deposit.used_by_request === id)
          return { id, status: 'active', replayed: true };
        throw conflict('تم تفعيل الطلب بإيداع آخر.');
      }
      if (
        !['reviewing', 'verifying'].includes(request.status) ||
        !request.receipt ||
        request.version !== body.version ||
        deposit.verified_for_request !== id ||
        deposit.status !== 'verified' ||
        deposit.used_by_request ||
        deposit.payment_account_id !== request.payment_account_id ||
        deposit.currency !== request.plan_snapshot.currency ||
        decimal(deposit.amount) < decimal(request.plan_snapshot.price) ||
        (!deposit.internal_reference && deposit.reference !== request.reference)
      )
        throw conflict('حالة الطلب أو الإيداع لا تسمح بالتفعيل.');
      const policy = (
        await db.query('SELECT * FROM subscription_policy WHERE id=true')
      ).rows[0];
      if (!policy.renewal_mode || !policy.upgrade_mode)
        throw conflict('اضبط سياسة التجديد والترقية أولًا.');
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
        `subscription:${request.account_type}:${request.subject}`,
      ]);
      const prior = (
        await db.query(
          'SELECT * FROM account_subscriptions WHERE subject=$1 AND account_type=$2 FOR UPDATE',
          [request.subject, request.account_type],
        )
      ).rows[0];
      const legacy =
        request.account_type === 'merchant'
          ? (
              await db.query(
                'SELECT * FROM merchant_subscriptions WHERE merchant_id=$1 FOR UPDATE',
                [request.subject],
              )
            ).rows[0]
          : null;
      const old = prior ?? legacy;
      if (
        request.kind === 'new' &&
        old?.status === 'active' &&
        !old.plan_snapshot.trial &&
        old.ends_at > new Date()
      )
        throw conflict('يوجد اشتراك قائم. استخدم طلب تجديد أو ترقية.');
      if (
        request.kind === 'renewal' &&
        old &&
        old.plan_snapshot.id !== request.plan_id
      )
        throw conflict('اختر طلب ترقية لتغيير الباقة.');
      if (request.kind === 'upgrade' && old) {
        const ranks = { basic: 1, silver: 2, gold: 3 };
        if (
          (ranks[request.plan_snapshot.tier] ?? 0) <=
          (ranks[old.plan_snapshot.tier] ?? 0)
        )
          throw conflict('الترقية تتطلب فئة أعلى من الباقة الحالية.');
      }
      const timing = (
        await db.query(
          `SELECT now() AS now,CASE WHEN $1::boolean AND $2::timestamptz>now() THEN $2::timestamptz ELSE now() END AS starts_at`,
          [
            (request.kind === 'renewal' && policy.renewal_mode === 'append') ||
              (request.kind === 'upgrade' &&
                policy.upgrade_mode === 'after_current'),
            old?.ends_at ?? null,
          ],
        )
      ).rows[0];
      // Preserve an already-running legacy period before scheduling its successor.
      if (
        old &&
        old.ends_at > timing.now &&
        !(
          await db.query(
            'SELECT 1 FROM account_subscription_periods WHERE subject=$1 AND account_type=$2 LIMIT 1',
            [request.subject, request.account_type],
          )
        ).rowCount
      )
        await db.query(
          'INSERT INTO account_subscription_periods(id,subject,account_type,plan_snapshot,starts_at,ends_at) VALUES($1,$2,$3,$4::jsonb,$5,$6)',
          [
            randomUUID(),
            request.subject,
            request.account_type,
            JSON.stringify(old.plan_snapshot),
            old.starts_at,
            old.ends_at,
          ],
        );
      if (timing.starts_at <= timing.now)
        await db.query(
          'INSERT INTO subscription_period_supersessions(period_id,by_request) SELECT id,$3 FROM account_subscription_periods WHERE subject=$1 AND account_type=$2 AND ends_at>now() ON CONFLICT DO NOTHING',
          [request.subject, request.account_type, id],
        );
      const period = (
        await db.query(
          `INSERT INTO account_subscription_periods(id,subject,account_type,request_id,deposit_id,plan_snapshot,starts_at,ends_at) VALUES($1,$2,$3,$4,$5,$6::jsonb,$7,$7::timestamptz+$8*interval '1 day') RETURNING id,starts_at,ends_at`,
          [
            randomUUID(),
            request.subject,
            request.account_type,
            id,
            depositId,
            JSON.stringify(request.plan_snapshot),
            timing.starts_at,
            request.plan_snapshot.duration_days,
          ],
        )
      ).rows[0];
      const activeSnapshot =
        timing.starts_at > timing.now && old
          ? old.plan_snapshot
          : request.plan_snapshot;
      await db.query(
        `INSERT INTO account_subscriptions(subject,account_type,plan_snapshot,status,starts_at,ends_at) VALUES($1,$2,$3::jsonb,'active',$4,$5) ON CONFLICT(subject,account_type) DO UPDATE SET plan_snapshot=EXCLUDED.plan_snapshot,status='active',starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,version=account_subscriptions.version+1`,
        [
          request.subject,
          request.account_type,
          JSON.stringify(activeSnapshot),
          timing.starts_at > timing.now && old
            ? old.starts_at
            : period.starts_at,
          period.ends_at,
        ],
      );
      if (request.account_type === 'merchant')
        await db.query(
          `INSERT INTO merchant_subscriptions(merchant_id,plan_id,plan_snapshot,status,starts_at,ends_at) VALUES($1,$2,$3::jsonb,'active',$4,$5) ON CONFLICT(merchant_id) DO UPDATE SET plan_id=EXCLUDED.plan_id,plan_snapshot=EXCLUDED.plan_snapshot,status='active',starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,version=merchant_subscriptions.version+1,updated_at=now()`,
          [
            request.subject,
            activeSnapshot.id,
            JSON.stringify(activeSnapshot),
            timing.starts_at > timing.now && old
              ? old.starts_at
              : period.starts_at,
            period.ends_at,
          ],
        );
      await db.query(
        `UPDATE subscription_deposits SET status='used',used_by_request=$2 WHERE id=$1`,
        [depositId, id],
      );
      await db.query(
        `UPDATE subscription_requests SET status='active',version=version+1,updated_at=now() WHERE id=$1`,
        [id],
      );
      const message =
        'تم اعتماد طلب الاشتراك وتفعيل الباقة. البداية: ' +
        period.starts_at.toISOString() +
        '؛ النهاية: ' +
        period.ends_at.toISOString();
      await db.query(
        `INSERT INTO subscription_notifications(id,subject,account_type,request_id,kind,message) VALUES($1,$2,$3,$4,'activation',$5)`,
        [randomUUID(), request.subject, request.account_type, id, message],
      );
      await subscriptionAudit(
        db,
        actor,
        'subscription.request.activated',
        id,
        { status: request.status },
        { status: 'active', deposit_id: depositId, ...period },
        body.reason,
      );
      return { id, status: 'active', ...period, replayed: false };
    });
  }
  async settings() {
    return {
      trials: (
        await this.store.pool.query(
          'SELECT * FROM subscription_trial_policies ORDER BY account_type',
        )
      ).rows,
      policy: (
        await this.store.pool.query(
          'SELECT * FROM subscription_policy WHERE id=true',
        )
      ).rows[0],
      accounts: (
        await this.store.pool.query(
          'SELECT * FROM subscription_payment_accounts ORDER BY created_at,id',
        )
      ).rows,
    };
  }
  async policy(actor, body) {
    if (
      body.require_subscription !== undefined &&
      typeof body.require_subscription !== 'boolean'
    )
      throw invalid('حالة سياسة التقييد غير صالحة.');
    if (
      body.enforcement_since != null &&
      (typeof body.enforcement_since !== 'string' ||
        Number.isNaN(Date.parse(body.enforcement_since)))
    )
      throw invalid('تاريخ بدء تطبيق السياسة غير صالح.');
    if (
      !['append', 'replace'].includes(body.renewal_mode) ||
      !['immediate', 'after_current'].includes(body.upgrade_mode) ||
      (body.max_pending_requests !== undefined &&
        (!Number.isInteger(body.max_pending_requests) ||
          body.max_pending_requests < 1 ||
          body.max_pending_requests > 100))
    )
      throw invalid('سياسة غير صالحة.');
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM subscription_policy WHERE id=true FOR UPDATE',
        )
      ).rows[0];
      if (before.version !== body.version) throw conflict('تغيرت السياسة.');
      const after = (
        await db.query(
          'UPDATE subscription_policy SET renewal_mode=$1,upgrade_mode=$2,max_pending_requests=$3,require_subscription=$4,enforcement_since=$5,version=version+1 WHERE id=true RETURNING *',
          [
            body.renewal_mode,
            body.upgrade_mode,
            body.max_pending_requests ?? before.max_pending_requests,
            body.require_subscription ?? before.require_subscription,
            body.enforcement_since === undefined
              ? before.enforcement_since
              : body.enforcement_since
                ? new Date(body.enforcement_since)
                : null,
          ],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'subscription.policy.updated',
        'policy',
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async paymentAccountStatus(actor, id, body) {
    if (typeof body.enabled !== 'boolean')
      throw invalid('حالة حساب الإيداع غير صالحة.');
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM subscription_payment_accounts WHERE id=$1 FOR UPDATE',
          [uuid(id, 'payment_account_id')],
        )
      ).rows[0];
      if (!before) throw absent();
      if (before.version !== body.version)
        throw conflict('تغير حساب الاستلام.');
      const after = (
        await db.query(
          'UPDATE subscription_payment_accounts SET enabled=$2,version=version+1 WHERE id=$1 RETURNING *',
          [id, body.enabled],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'subscription.payment_account.status',
        id,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async paymentAccount(actor, body) {
    const provider = text(body.provider, 2, 100)
      .normalize('NFKC')
      .toLowerCase();
    const recipient = text(body.recipient, 3, 200)
      .normalize('NFKC')
      .replace(/\s+/g, '')
      .toUpperCase();
    const label = text(body.label, 2, 160),
      instructions = text(body.instructions, 3, 1000);
    return this.store.tx(async (db) => {
      const row = (
        await db.query(
          'INSERT INTO subscription_payment_accounts(id,provider,recipient,label,instructions) VALUES($1,$2,$3,$4,$5) ON CONFLICT(provider,recipient) DO NOTHING RETURNING *',
          [randomUUID(), provider, recipient, label, instructions],
        )
      ).rows[0];
      if (!row) throw conflict('حساب الاستلام مسجل سابقًا.');
      await subscriptionAudit(
        db,
        actor,
        'subscription.payment_account.created',
        row.id,
        null,
        row,
        body.reason,
      );
      return row;
    });
  }
}
