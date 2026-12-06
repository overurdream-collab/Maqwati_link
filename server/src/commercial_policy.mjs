import { requiresSubscription } from './subscription_enforcement.mjs';
import { ApiError } from './validation.mjs';
export const COMMERCIAL_SERVICES = ['bookings', 'storefront', 'media_upload'];

export async function commercialAvailability(db, merchantId, service) {
  if (!COMMERCIAL_SERVICES.includes(service))
    throw new Error('Unknown commercial service');
  const flag = await db.query(
    'SELECT enabled FROM commercial_service_flags WHERE id=$1',
    [service],
  );
  if (flag.rows[0]?.enabled !== true) return false;
  // Existing merchants without an assigned subscription keep existing access.
  const subscription = await db.query(
    `SELECT status,ends_at>now() AS current,COALESCE((SELECT p.plan_snapshot FROM effective_subscription_periods p WHERE p.subject=$1 AND p.account_type='merchant' AND p.starts_at<=now() AND p.ends_at>now() ORDER BY p.starts_at DESC,p.created_at DESC LIMIT 1),plan_snapshot) AS plan_snapshot
    FROM merchant_subscriptions WHERE merchant_id=$1`,
    [merchantId],
  );
  const row = subscription.rows[0];
  if(!row)return !(await requiresSubscription(db,{id:merchantId,role:'merchant'}));
  return (
    !row ||
    (row.status === 'active' &&
      row.current === true &&
      Array.isArray(row.plan_snapshot?.services) &&
      row.plan_snapshot.services.includes(service) && (service!=='storefront'||row.plan_snapshot.features?.store_visibility!==false))
  );
}

export async function requireCommercialService(db, merchantId, service) {
  if (!(await commercialAvailability(db, merchantId, service))) {
    throw new ApiError(
      403,
      'service_unavailable',
      'هذه الخدمة غير متاحة حاليًا. راجع حالة الخدمة أو الباقة.',
    );
  }
}
