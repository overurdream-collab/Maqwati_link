import { randomUUID } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { ApiError, normalizePhone, uuid } from './validation.mjs';
import { STAFF_PERMISSIONS } from './staff_permissions.mjs';
import { actorContext } from './actor_context.mjs';
import { reserveUsage } from './subscription_limits.mjs';
import { subscriptionAudit } from './subscriptions.mjs';
const fail = () =>
  new ApiError(
    403,
    'staff_forbidden',
    'لا تملك صلاحية هذه العملية في مساحة المتجر.',
  );
const invalid = (message) => new ApiError(422, 'invalid_staff', message);
const conflict = () =>
  new ApiError(
    409,
    'staff_conflict',
    'تغيرت العضوية أو بلغت الباقة حدها. حدّث الصفحة.',
  );
function text(v, min = 2, max = 160) {
  if (typeof v !== 'string' || v.trim().length < min || v.trim().length > max)
    throw invalid('تحقق من الاسم والسبب.');
  return v.trim();
}
export function staffPermissions(value) {
  if (
    !Array.isArray(value) ||
    value.length > Object.keys(STAFF_PERMISSIONS).length ||
    value.some((p) => !Object.hasOwn(STAFF_PERMISSIONS, p))
  )
    throw invalid('صلاحيات غير صالحة.');
  return [...new Set(value)];
}
function requiredPermissions(method, path, body) {
  const get = method === 'GET';
  if (path === '/v1/merchant/staff')
    return get
      ? ['staff.read', 'staff.manage', 'staff.permissions']
      : ['staff.manage'];
  if (path === '/v1/merchant/staff/activity') return ['staff.activity'];
  if (/^\/v1\/merchant\/staff\/roles(?:\/[a-f0-9-]{36})?$/.test(path))
    return get ? ['staff.read'] : ['staff.permissions'];
  if (/^\/v1\/merchant\/staff\/[a-f0-9-]{36}$/.test(path))
    return get
      ? ['staff.read']
      : body.permissions !== undefined || body.role_key !== undefined
        ? ['staff.permissions']
        : ['staff.manage'];
  if (/^\/v1\/merchant\/reports\/(ledger|staff-self)$/.test(path) && get)
    return [path.endsWith('staff-self') ? 'reports.own.read' : 'reports.read'];
  if(/^\/v1\/relationships\/[a-f0-9-]{36}\/operations\/[a-f0-9-]{36}\/evidence$/.test(path)&&get)return ['operations.read','operations.own.read','pending.read'];
  if (path === '/v1/merchant/contacts')
    return [get ? 'clients.read' : 'clients.create'];
  if (/^\/v1\/merchant\/contacts\/[a-f0-9-]{36}$/.test(path) && !get)
    return ['clients.edit'];
  if (/^\/v1\/merchant\/contacts\/[a-f0-9-]{36}\/claims$/.test(path) && get)
    return [
      'operations.read',
      'operations.own.read',
      'statements.read',
      'pending.read',
    ];
  if (path === '/v1/merchant/claims' && !get)
    return [body.type === 'payment' ? 'payments.create' : 'debts.create'];
  if (path === '/v1/merchant/relationships' && get) return ['clients.read'];
  if (path === '/v1/merchant/claims/summary' && get) return ['reports.read'];
  if (path === '/v1/merchant/amendments' && get) return ['pending.read'];
  if (
    /^\/v1\/merchant\/amendments\/[a-f0-9-]{36}\/decision$/.test(path) &&
    !get
  )
    return ['merchant.decisions'];
  if (path === '/v1/merchant/storefront')
    return get
      ? ['store.read', 'store.edit', 'offers.edit', 'media.edit']
      : ['store.edit', 'offers.edit', 'media.edit'];
  if (path === '/v1/merchant/booking-settings')
    return get ? ['bookings.read', 'store.read'] : ['bookings.manage'];
  if (/^\/v1\/merchant\/bookings(?:\/[a-f0-9-]{36}\/status)?$/.test(path))
    return [get ? 'bookings.read' : 'bookings.manage'];
  if (/^\/v1\/relationships\/[a-f0-9-]{36}\/operations$/.test(path))
    return get
      ? ['operations.read', 'operations.own.read', 'pending.read']
      : [body.type === 'payment' ? 'payments.create' : 'debts.create'];
  if (
    /^\/v1\/relationships\/[a-f0-9-]{36}\/operations\/(?:[a-f0-9-]{36}|batch-decisions)(?:\/decision)?$/.test(
      path,
    ) &&
    !get
  )
    return ['merchant.decisions'];
  if (/^\/v1\/relationships\/[a-f0-9-]{36}\/balances$/.test(path) && get)
    return ['balances.read'];
  if (/^\/v1\/relationships\/[a-f0-9-]{36}\/statement$/.test(path) && get)
    return ['statements.read'];
  if (/^\/v1\/relationships\/[a-f0-9-]{36}\/credit-limits$/.test(path) && get)
    return ['balances.read'];
  throw fail();
}
export class StaffService {
  constructor(store) {
    this.store = store;
  }
  async ownerPlan(db, merchantId) {
    const row = (
      await db.query(
        `SELECT s.status,s.ends_at>now() AS current,COALESCE((SELECT p.plan_snapshot FROM effective_subscription_periods p WHERE p.subject=$1 AND p.account_type='merchant' AND p.starts_at<=now() AND p.ends_at>now() ORDER BY p.starts_at DESC,p.created_at DESC LIMIT 1),s.plan_snapshot) AS plan_snapshot FROM merchant_subscriptions s WHERE s.merchant_id=$1`,
        [merchantId],
      )
    ).rows[0];
    return row?.status === 'active' && row.current ? row.plan_snapshot : null;
  }
  async verifiedEmployee(db, actor, phone) {
    const profile = (
      await db.query(
        'SELECT phone FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
        [actor.id, actor.role],
      )
    ).rows[0];
    if (!profile?.phone || (phone && profile.phone !== phone)) return false;
    if (actor.role === 'customer') {
      const proof = await db.query(
        'SELECT 1 FROM customer_phone_evidence e WHERE customer_id=$1 AND normalized_phone=$2 AND revoked_at IS NULL AND (SELECT count(DISTINCT customer_id) FROM customer_phone_evidence WHERE normalized_phone=$2 AND revoked_at IS NULL)=1 LIMIT 1',
        [actor.id, profile.phone],
      );
      if (!proof.rowCount) return false;
    }
    return true;
  }
  async effective(db, row) {
    const plan = await this.ownerPlan(db, row.merchant_id);
    const allowed = plan?.staff_permissions;
    return Array.isArray(allowed)
      ? row.permissions.filter((p) => allowed.includes(p))
      : [];
  }
  async resolve(original, workspace, method, path, body) {
    if (
      !original ||
      typeof workspace !== 'string' ||
      !/^[a-f0-9-]{36}$/i.test(workspace) ||
      !['merchant', 'customer'].includes(original.role)
    )
      throw fail();
    const row = (
      await this.store.pool.query(
        "SELECT * FROM staff_memberships WHERE merchant_id=$1 AND employee_id=$2 AND status='active'",
        [workspace, original.id],
      )
    ).rows[0];
    if (
      !row ||
      !(await this.verifiedEmployee(this.store.pool, original, row.phone))
    )
      throw fail();
    const permissions = await this.effective(this.store.pool, row),
      required = requiredPermissions(method, path, body);
    if (!required.some((p) => permissions.includes(p))) throw fail();
    const context = actorContext.getStore();
    if (!context)
      throw new Error('Request-local authorization context required');
    context.staff = { ...row, permissions, required };
    context.principalId = original.id;
    context.principalRole = original.role;
    context.ownerId = workspace;
    context.method = method;
    context.path = path;
    await this.store.pool.query(
      'UPDATE staff_memberships SET last_seen_at=now() WHERE id=$1',
      [row.id],
    );
    await this.store.pool.query(
      'INSERT INTO staff_activity(id,merchant_id,membership_id,actor_id,method,route,outcome) VALUES($1,$2,$3,$4,$5,$6,$7)',
      [
        randomUUID(),
        workspace,
        row.id,
        original.id,
        method,
        path,
        'authorized_request',
      ],
    );
    return { id: workspace, role: 'merchant', principal_id: original.id };
  }
  async recheck(db, context) {
    const row = (
      await db.query(
        "SELECT * FROM staff_memberships WHERE id=$1 AND employee_id=$2 AND merchant_id=$3 AND status='active' FOR SHARE",
        [context.staff.id, context.principalId, context.ownerId],
      )
    ).rows[0];
    if (
      !row ||
      !(await this.verifiedEmployee(
        db,
        { id: context.principalId, role: context.principalRole },
        row.phone,
      ))
    )
      throw fail();
    const permissions = await this.effective(db, row);
    if (!context.staff.required.some((p) => permissions.includes(p)))
      throw fail();
    context.staff = { ...row, permissions, required: context.staff.required };
  }
  async mine(actor) {
    const profile = (
      await this.store.pool.query(
        'SELECT phone FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
        [actor.id, actor.role],
      )
    ).rows[0];
    const result = await this.store.pool.query(
      `SELECT m.*,mp.verified_display_name AS merchant_name FROM staff_memberships m JOIN merchant_profiles mp ON mp.merchant_id=m.merchant_id WHERE m.employee_id=$1 OR (m.status='invited' AND m.phone=$2) ORDER BY m.created_at DESC,m.id`,
      [actor.id, profile?.phone ?? null],
    );
    for (const row of result.rows) {
      row.effective_permissions = await this.effective(this.store.pool, row);
      delete row.phone;
    }
    return {
      items: result.rows,
      verified_phone_available: !!profile?.phone,
      permission_labels: STAFF_PERMISSIONS,
    };
  }
  async accept(actor, id) {
    return this.store.tx(async (db) => {
      const row = (
        await db.query(
          "SELECT * FROM staff_memberships WHERE id=$1 AND status='invited' FOR UPDATE",
          [uuid(id, 'membership_id')],
        )
      ).rows[0];
      if (!row) throw fail();
      const profile = (
        await db.query(
          'SELECT phone FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
          [actor.id, actor.role],
        )
      ).rows[0];
      if (
        !profile?.phone ||
        profile.phone !== row.phone ||
        row.merchant_id === actor.id ||
        !(await this.verifiedEmployee(db, actor, row.phone))
      )
        throw fail();
      if (!(await this.ownerPlan(db, row.merchant_id))) throw fail();
      await reserveUsage(
        db,
        { id: row.merchant_id, role: 'merchant' },
        'active_staff',
        1,
        { stock: true },
      );
      const after = (
        await db.query(
          "UPDATE staff_memberships SET employee_id=$2,status='active',accepted_at=now(),version=version+1 WHERE id=$1 RETURNING id,merchant_id,status,version",
          [row.id, actor.id],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor.id,
        'staff.invitation.accepted',
        row.id,
        { status: row.status },
        after,
        'قبول دعوة من حساب مستقل ذي هاتف موثق',
      );
      return after;
    });
  }
  async list(actor) {
    const [members, roles, templates, plan] = await Promise.all([
      this.store.pool.query(
        'SELECT * FROM staff_memberships WHERE merchant_id=$1 ORDER BY created_at DESC,id DESC LIMIT 200',
        [actor.id],
      ),
      this.store.pool.query(
        'SELECT * FROM merchant_staff_roles WHERE merchant_id=$1 ORDER BY created_at,id',
        [actor.id],
      ),
      this.store.pool.query('SELECT * FROM staff_role_templates ORDER BY id'),
      this.ownerPlan(this.store.pool, actor.id),
    ]);
    for (const row of members.rows)
      row.effective_permissions = row.permissions.filter((p) =>
        plan?.staff_permissions?.includes(p),
      );
    return {
      items: members.rows,
      roles: roles.rows,
      templates: templates.rows,
      allowed_permissions: (plan?.staff_permissions ?? []).filter(
        (p) =>
          !actorContext.getStore()?.staff ||
          actorContext.getStore().staff.permissions.includes(p),
      ),
      management_permissions: actorContext.getStore()?.staff?.permissions ?? [
        '*',
      ],
      limits: plan?.limits ?? {},
      permission_labels: STAFF_PERMISSIONS,
    };
  }
  async assignPermissions(db, merchantId, permissions) {
    const values = staffPermissions(permissions),
      plan = await this.ownerPlan(db, merchantId);
    if (
      !plan ||
      !Array.isArray(plan.staff_permissions) ||
      values.some((p) => !plan.staff_permissions.includes(p))
    )
      throw fail();
    const delegated = actorContext.getStore()?.staff;
    if (delegated && values.some((p) => !delegated.permissions.includes(p)))
      throw fail();
    return values;
  }
  async invite(actor, body) {
    const name = text(body.name),
      phone = normalizePhone(body.phone);
    if (
      !['cashier', 'finance_manager', 'store_manager', 'custom'].includes(
        body.role_key,
      )
    )
      throw invalid('اختر دورًا وظيفيًا.');
    return this.store.tx(async (db) => {
      const permissions = await this.assignPermissions(
        db,
        actor.id,
        body.permissions,
      );
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
        `staff:${actor.id}`,
      ]);
      await reserveUsage(db, actor, 'total_staff', 1, { stock: true });
      const result = (
        await db.query(
          "INSERT INTO staff_memberships(id,merchant_id,phone,name,role_key,permissions,status) VALUES($1,$2,$3,$4,$5,$6::jsonb,'invited') RETURNING *",
          [
            randomUUID(),
            actor.id,
            phone,
            name,
            body.role_key,
            JSON.stringify(permissions),
          ],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actorContext.getStore()?.principalId ?? actor.id,
        'staff.invited',
        result.id,
        null,
        { ...result },
        body.reason,
      );
      return result;
    });
  }
  async update(actor, id, body) {
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM staff_memberships WHERE id=$1 AND merchant_id=$2 FOR UPDATE',
          [uuid(id, 'membership_id'), actor.id],
        )
      ).rows[0];
      if (!before) throw fail();
      if (before.version !== body.version || before.status === 'removed')
        throw conflict();
      const delegated = actorContext.getStore()?.staff;
      if (delegated?.id === before.id)
        throw invalid('لا يغيّر الموظف صلاحيات عضويته أو حالتها بنفسه.');
      const permissions =
        body.permissions === undefined
          ? before.permissions
          : await this.assignPermissions(db, actor.id, body.permissions);
      const status = body.status ?? before.status;
      if (
        !['active', 'disabled', 'removed'].includes(status) ||
        (status === 'active' && !before.employee_id)
      )
        throw invalid(
          'حالة العضوية غير صالحة. قبول الدعوة من صاحبها مطلوب أولًا.',
        );
      if (
        status !== before.status &&
        delegated &&
        !delegated.permissions.includes('staff.manage')
      )
        throw fail();
      if (
        permissions !== before.permissions &&
        delegated &&
        !delegated.permissions.includes('staff.permissions')
      )
        throw fail();
      if (status === 'active' && before.status !== 'active')
        await reserveUsage(db, actor, 'active_staff', 1, { stock: true });
      const role = body.role_key ?? before.role_key;
      if (
        !['cashier', 'finance_manager', 'store_manager', 'custom'].includes(
          role,
        )
      )
        throw invalid('نوع الدور غير صالح.');
      const after = (
        await db.query(
          'UPDATE staff_memberships SET permissions=$3::jsonb,status=$4,role_key=$5,version=version+1 WHERE id=$1 AND merchant_id=$2 RETURNING *',
          [id, actor.id, JSON.stringify(permissions), status, role],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actorContext.getStore()?.principalId ?? actor.id,
        'staff.membership.updated',
        id,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async role(actor, body, id) {
    const name = text(body.name);
    return this.store.tx(async (db) => {
      const permissions = await this.assignPermissions(
        db,
        actor.id,
        body.permissions,
      );
      const before = id
        ? (
            await db.query(
              'SELECT * FROM merchant_staff_roles WHERE id=$1 AND merchant_id=$2 FOR UPDATE',
              [uuid(id, 'role_id'), actor.id],
            )
          ).rows[0]
        : null;
      if (id && (!before || before.version !== body.version)) throw conflict();
      if (!id)
        await reserveUsage(db, actor, 'custom_roles', 1, { stock: true });
      const row = (
        await db.query(
          'INSERT INTO merchant_staff_roles(id,merchant_id,name,permissions) VALUES($1,$2,$3,$4::jsonb) ON CONFLICT(id) DO UPDATE SET name=EXCLUDED.name,permissions=EXCLUDED.permissions,version=merchant_staff_roles.version+1 RETURNING *',
          [id ?? randomUUID(), actor.id, name, JSON.stringify(permissions)],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actorContext.getStore()?.principalId ?? actor.id,
        'staff.role.saved',
        row.id,
        before,
        row,
        body.reason,
      );
      return row;
    });
  }
  async activity(actor) {
    return {
      items: (
        await this.store.pool.query(
          'SELECT * FROM staff_activity WHERE merchant_id=$1 ORDER BY created_at DESC,id DESC LIMIT 200',
          [actor.id],
        )
      ).rows,
    };
  }
  async reports(actor, own, params) {
    const from = params.get('from') || null,
      to = params.get('to') || null;
    for (const value of [from, to])
      if (
        value &&
        (!/^\d{4}-\d{2}-\d{2}$/.test(value) ||
          Number.isNaN(Date.parse(value)) ||
          new Date(value).toISOString().slice(0, 10) !== value)
      )
        throw invalid('تاريخ تقرير غير صالح.');
    if (from && to && from > to) throw invalid('نطاق التقرير غير صالح.');
    const employee = own
      ? (actorContext.getStore()?.principalId ?? actor.id)
      : null;
    const data = await this.store.pool.query(
      `SELECT currency,count(*)::int AS count,COALESCE(sum(amount) FILTER(WHERE type='debt'),0)::text AS debts,COALESCE(sum(amount) FILTER(WHERE type='payment'),0)::text AS payments,COALESCE(sum(CASE WHEN type='debt' THEN amount ELSE -amount END),0)::text AS balance FROM financial_movements WHERE merchant_id=$1 AND ($2::date IS NULL OR posted_at>=($2::date::timestamp AT TIME ZONE 'Asia/Aden')) AND ($3::date IS NULL OR posted_at<(($3::date+1)::timestamp AT TIME ZONE 'Asia/Aden')) AND ($4::text IS NULL OR executed_by=$4) GROUP BY currency ORDER BY currency`,
      [actor.id, from, to, employee],
    );
    return {
      scope: own ? 'employee_approved_ledger_only' : 'approved_ledger_only',
      from,
      to,
      currencies: data.rows,
    };
  }
  async adminStatus(actor, id, body) {
    if (!['active', 'disabled'].includes(body.status))
      throw invalid('حالة الموظف غير صالحة.');
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM staff_memberships WHERE id=$1 FOR UPDATE',
          [uuid(id, 'membership_id')],
        )
      ).rows[0];
      if (
        !before ||
        before.version !== body.version ||
        !before.employee_id ||
        before.status === 'removed'
      )
        throw conflict();
      if (body.status === 'active' && before.status !== 'active')
        await reserveUsage(
          db,
          { id: before.merchant_id, role: 'merchant' },
          'active_staff',
          1,
          { stock: true },
        );
      const after = (
        await db.query(
          'UPDATE staff_memberships SET status=$2,version=version+1 WHERE id=$1 RETURNING *',
          [id, body.status],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'staff.admin.status',
        id,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async adminList() {
    return {
      counts: (
        await this.store.pool.query(
          'SELECT status,count(*)::int AS count FROM staff_memberships GROUP BY status',
        )
      ).rows,
      items: (
        await this.store.pool.query(
          'SELECT m.*,p.verified_display_name AS merchant_name FROM staff_memberships m JOIN merchant_profiles p ON p.merchant_id=m.merchant_id ORDER BY m.created_at DESC,m.id LIMIT 200',
        )
      ).rows,
      templates: (
        await this.store.pool.query(
          'SELECT * FROM staff_role_templates ORDER BY id',
        )
      ).rows,
      permission_labels: STAFF_PERMISSIONS,
    };
  }
  async template(actor, id, body) {
    const permissions = staffPermissions(body.permissions),
      name = text(body.name);
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM staff_role_templates WHERE id=$1 FOR UPDATE',
          [id],
        )
      ).rows[0];
      if (!before || before.version !== body.version) throw conflict();
      const row = (
        await db.query(
          'UPDATE staff_role_templates SET name=$2,permissions=$3::jsonb,version=version+1 WHERE id=$1 RETURNING *',
          [id, name, JSON.stringify(permissions)],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'staff.template.updated',
        id,
        before,
        row,
        body.reason,
      );
      return row;
    });
  }
  assertStoreMutation(before, value) {
    const permissions = actorContext.getStore()?.staff?.permissions;
    if (!permissions) return;
    if (
      !permissions.includes('offers.edit') &&
      !isDeepStrictEqual(value.ads, before?.ads ?? [])
    )
      throw fail();
    if (
      !permissions.includes('media.edit') &&
      (!isDeepStrictEqual(value.media, before?.media ?? []) ||
        value.bannerBase64 !== (before?.banner_base64 ?? null))
    )
      throw fail();
    if (
      !permissions.includes('store.edit') &&
      [
        ['storeName', 'store_name'],
        ['governorate', 'governorate'],
        ['market', 'market'],
        ['locationUrl', 'location_url'],
        ['isOpen', 'is_open'],
      ].some(([a, b]) => value[a] !== before?.[b])
    )
      throw fail();
  }
}
