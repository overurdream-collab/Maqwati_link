import { businessDate } from './business_date.mjs';
import {
  requiresSubscription,
  subscriptionRequired,
} from './subscription_enforcement.mjs';
import { ApiError } from './validation.mjs';
// Every reservation is made inside the caller's transaction. Rollbacks return
// the quota; idempotency replays must be checked before calling this function.
export async function reserveUsage(
  db,
  actor,
  metric,
  amount = 1,
  { stock = false, token = null } = {},
) {
  if (!Number.isSafeInteger(amount) || amount < 0)
    throw new Error('Invalid quota reservation');
  if (!amount) return;
  await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
    `quota:${actor.role}:${actor.id}`,
  ]);
  const table =
    actor.role === 'merchant'
      ? 'merchant_subscriptions'
      : 'account_subscriptions';
  const where =
    actor.role === 'merchant'
      ? 'merchant_id=$1'
      : "subject=$1 AND account_type='customer'";
  const row = (
    await db.query(
      `SELECT status,COALESCE((SELECT p.starts_at FROM effective_subscription_periods p WHERE p.subject=$1 AND p.account_type='${actor.role}' AND p.starts_at<=now() AND p.ends_at>now() ORDER BY p.starts_at DESC,p.created_at DESC LIMIT 1),starts_at) AS starts_at,ends_at,ends_at>now() AS current,
    COALESCE((SELECT p.plan_snapshot FROM effective_subscription_periods p WHERE p.subject=$1 AND p.account_type='${actor.role}' AND p.starts_at<=now() AND p.ends_at>now() ORDER BY p.starts_at DESC,p.created_at DESC LIMIT 1),plan_snapshot) AS plan_snapshot
    FROM ${table} WHERE ${where}`,
      [actor.id],
    )
  ).rows[0];
  if (!row) {
    if (await requiresSubscription(db, actor)) throw subscriptionRequired();
    return;
  } // Existing unassigned users are grandfathered until explicit assignment.
  if (row.status !== 'active' || !row.current)
    throw new ApiError(
      403,
      'subscription_expired',
      'انتهى الاشتراك أو أوقف. تبقى السجلات السابقة والموافقات العالقة متاحة.',
    );
  const limit = row.plan_snapshot.limits?.[metric];
  if (limit == null) return;
  let used = 0;
  if (stock) {
    const query = {
      customers:
        'SELECT count(*)::int AS count FROM merchant_contacts WHERE merchant_id=$1',
      financial_merchants:
        "SELECT count(*)::int AS count FROM merchant_relationships WHERE customer_id=$1 AND status='approved'",
      active_staff:
        "SELECT count(*)::int AS count FROM staff_memberships WHERE merchant_id=$1 AND status='active'",
      total_staff:
        "SELECT count(*)::int AS count FROM staff_memberships WHERE merchant_id=$1 AND status<>'removed'",
      custom_roles:
        'SELECT count(*)::int AS count FROM merchant_staff_roles WHERE merchant_id=$1',
    }[metric];
    if (!query) throw new Error('Unknown stock quota');
    used = (await db.query(query, [actor.id])).rows[0].count;
  }
  const period =
    metric === 'daily_images' ? businessDate() : row.starts_at.toISOString();
  if (stock) {
    if (used + amount > limit)
      throw new ApiError(
        403,
        'subscription_limit',
        'بلغت الحد المسموح في باقتك. يمكنك طلب الترقية.',
      );
    return;
  }
  if (token) {
    const exists = await db.query(
      'SELECT 1 FROM subscription_usage_tokens WHERE subject=$1 AND account_type=$2 AND period_key=$3 AND metric=$4 AND token=$5',
      [actor.id, actor.role, period, metric, token],
    );
    if (exists.rowCount) return;
  }
  const result = await db.query(
    `INSERT INTO subscription_usage(subject,account_type,period_key,metric,count) SELECT $1::text,$2::text,$3::text,$4::text,$5::integer WHERE $5::integer<=$6::integer ON CONFLICT(subject,account_type,period_key,metric) DO UPDATE SET count=subscription_usage.count+EXCLUDED.count WHERE subscription_usage.count+EXCLUDED.count<=$6::integer RETURNING count`,
    [actor.id, actor.role, period, metric, amount, limit],
  );
  if (!result.rowCount)
    throw new ApiError(
      403,
      'subscription_limit',
      'بلغت الحد المسموح في باقتك. يمكنك طلب الترقية.',
    );
  if (token)
    await db.query(
      'INSERT INTO subscription_usage_tokens(subject,account_type,period_key,metric,token) VALUES($1,$2,$3,$4,$5)',
      [actor.id, actor.role, period, metric, token],
    );
}
