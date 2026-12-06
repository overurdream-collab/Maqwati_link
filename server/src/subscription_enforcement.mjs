import { ApiError } from './validation.mjs';
export async function requiresSubscription(db, actor) {
  const policy = (
    await db.query(
      'SELECT require_subscription,enforcement_since FROM subscription_policy WHERE id=true',
    )
  ).rows[0];
  if (!policy?.require_subscription) return false;
  if (!policy.enforcement_since) return true;
  const profile = (
    await db.query(
      'SELECT registered_at FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
      [actor.id, actor.role],
    )
  ).rows[0];
  return !!(profile && profile.registered_at >= policy.enforcement_since);
}
export function subscriptionRequired() {
  return new ApiError(
    403,
    'subscription_expired',
    'اختر باقة أو تجربة مؤهلة لبدء عمليات جديدة. تبقى السجلات السابقة والموافقات العالقة متاحة.',
  );
}
