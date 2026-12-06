import { randomUUID } from 'node:crypto';
import { ApiError } from './validation.mjs';
import { planSettings, subscriptionAudit } from './subscriptions.mjs';
export async function trialStatus(db, actor) {
  const policy = (
    await db.query(
      'SELECT * FROM subscription_trial_policies WHERE account_type=$1',
      [actor.role],
    )
  ).rows[0];
  const used = (
    await db.query(
      'SELECT * FROM subscription_trials WHERE subject=$1 AND account_type=$2',
      [actor.id, actor.role],
    )
  ).rows[0];
  const profile = (
    await db.query(
      'SELECT registered_at FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
      [actor.id, actor.role],
    )
  ).rows[0];
  const current = (
    await db.query(
      `SELECT plan_snapshot FROM effective_subscription_periods WHERE subject=$1 AND account_type=$2 AND starts_at<=now() AND ends_at>now() ORDER BY starts_at DESC,created_at DESC LIMIT 1`,
      [actor.id, actor.role],
    )
  ).rows[0];
  const eligible = !!(
    policy?.enabled &&
    profile &&
    policy.eligible_since &&
    profile.registered_at >= policy.eligible_since &&
    !used
  );
  const remaining = used
    ? Math.max(0, Math.floor((used.ends_at.getTime() - Date.now()) / 1000))
    : 0;
  return {
    eligible,
    used: !!used,
    starts_at: used?.starts_at ?? null,
    ends_at: used?.ends_at ?? null,
    remaining_seconds: remaining,
    ending_soon: !!(
      current?.plan_snapshot.trial &&
      remaining > 0 &&
      remaining <= policy.reminder_hours * 3600
    ),
  };
}
export async function startTrial(service, actor) {
  return service.store.tx(async (db) => {
    await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
      `subscription:${actor.role}:${actor.id}`,
    ]);
    const status = await trialStatus(db, actor);
    if (status.used) return status;
    if (!status.eligible)
      throw new ApiError(
        403,
        'trial_ineligible',
        'الحساب غير مؤهل لتجربة جديدة.',
      );
    const policy = (
      await db.query(
        'SELECT * FROM subscription_trial_policies WHERE account_type=$1 FOR SHARE',
        [actor.role],
      )
    ).rows[0];
    const plan = (
      await db.query(
        'SELECT *,price::text FROM commercial_plans WHERE id=$1 AND account_type=$2 AND enabled FOR SHARE',
        [policy.plan_id, actor.role],
      )
    ).rows[0];
    if (
      !plan ||
      !policy.duration_days ||
      !policy.eligible_since ||
      policy.reminder_hours === null
    )
      throw new ApiError(
        409,
        'trial_unconfigured',
        'إعدادات التجربة غير مكتملة.',
      );
    if (
      (
        await db.query(
          'SELECT 1 FROM account_subscriptions WHERE subject=$1 AND account_type=$2',
          [actor.id, actor.role],
        )
      ).rowCount ||
      (actor.role === 'merchant' &&
        (
          await db.query(
            'SELECT 1 FROM merchant_subscriptions WHERE merchant_id=$1',
            [actor.id],
          )
        ).rowCount)
    )
      throw new ApiError(
        409,
        'trial_ineligible',
        'يوجد اشتراك قائم أو سابق؛ لا تنشأ تجربة جديدة.',
      );
    const snapshot = {
      ...plan,
      price: '0.0000',
      trial: true,
      duration_days: policy.duration_days,
      limits: { ...plan.limits, ...policy.limits },
    };
    const row = (
      await db.query(
        `INSERT INTO subscription_trials(subject,account_type,plan_snapshot,starts_at,ends_at) VALUES($1,$2,$3::jsonb,now(),now()+$4*interval '1 day') RETURNING *`,
        [actor.id, actor.role, JSON.stringify(snapshot), policy.duration_days],
      )
    ).rows[0];
    await db.query(
      `INSERT INTO account_subscription_periods(id,subject,account_type,plan_snapshot,starts_at,ends_at) VALUES($1,$2,$3,$4::jsonb,$5,$6)`,
      [
        randomUUID(),
        actor.id,
        actor.role,
        JSON.stringify(snapshot),
        row.starts_at,
        row.ends_at,
      ],
    );
    await db.query(
      `INSERT INTO account_subscriptions(subject,account_type,plan_snapshot,status,starts_at,ends_at) VALUES($1,$2,$3::jsonb,'active',$4,$5)`,
      [
        actor.id,
        actor.role,
        JSON.stringify(snapshot),
        row.starts_at,
        row.ends_at,
      ],
    );
    if (actor.role === 'merchant')
      await db.query(
        `INSERT INTO merchant_subscriptions(merchant_id,plan_id,plan_snapshot,status,starts_at,ends_at) VALUES($1,$2,$3::jsonb,'active',$4,$5)`,
        [
          actor.id,
          plan.id,
          JSON.stringify(snapshot),
          row.starts_at,
          row.ends_at,
        ],
      );
    await subscriptionAudit(
      db,
      actor.id,
      'subscription.trial.started',
      actor.id,
      null,
      { starts_at: row.starts_at, ends_at: row.ends_at, plan_id: plan.id },
      'بدء التجربة الوحيدة للحساب الموثق',
    );
    return { ...row, plan_snapshot: snapshot };
  });
}
export async function configureTrial(service, actor, body) {
  if (
    !['merchant', 'customer'].includes(body.account_type) ||
    typeof body.enabled !== 'boolean' ||
    !Number.isInteger(body.duration_days) ||
    body.duration_days < 1 ||
    body.duration_days > 3660 ||
    !Number.isInteger(body.reminder_hours) ||
    body.reminder_hours < 0 ||
    body.reminder_hours > 8760 ||
    typeof body.eligible_since !== 'string' ||
    Number.isNaN(Date.parse(body.eligible_since))
  )
    throw new ApiError(
      422,
      'invalid_trial',
      'أكمل مدة التجربة وتاريخ أهلية الحسابات والتنبيه.',
    );
  const { limits } = planSettings({
    account_type: body.account_type,
    limits: body.limits ?? {},
  });
  return service.store.tx(async (db) => {
    const before = (
      await db.query(
        'SELECT * FROM subscription_trial_policies WHERE account_type=$1 FOR UPDATE',
        [body.account_type],
      )
    ).rows[0];
    if (before.version !== body.version)
      throw new ApiError(409, 'trial_conflict', 'تغير إعداد التجربة.');
    const plan = (
      await db.query(
        'SELECT id FROM commercial_plans WHERE id=$1 AND account_type=$2',
        [body.plan_id, body.account_type],
      )
    ).rows[0];
    if (!plan)
      throw new ApiError(
        422,
        'invalid_trial',
        'اختر باقة تخص نوع الحساب نفسه.',
      );
    const after = (
      await db.query(
        'UPDATE subscription_trial_policies SET enabled=$2,plan_id=$3,duration_days=$4,eligible_since=$5,reminder_hours=$6,limits=$7::jsonb,version=version+1 WHERE account_type=$1 RETURNING *',
        [
          body.account_type,
          body.enabled,
          plan.id,
          body.duration_days,
          new Date(body.eligible_since),
          body.reminder_hours,
          JSON.stringify(limits),
        ],
      )
    ).rows[0];
    await subscriptionAudit(
      db,
      actor,
      'subscription.trial.configured',
      body.account_type,
      before,
      after,
      body.reason,
    );
    return after;
  });
}
