import { customerApprovedFinancialNotice } from './financial_notice_visibility.mjs';
import { ApiError, decodeCursor, encodeCursor, page } from './validation.mjs';

const scope = 'notification_inbox';
const cursorId = '00000000-0000-4000-8000-000000000000';
const bookingStatus = {
  confirmed: 'تم تأكيد الحجز.',
  preparing: 'الحجز قيد التجهيز.',
  ready: 'الحجز جاهز للاستلام.',
  collected: 'تم استلام الحجز.',
  cancelled: 'أُلغي الحجز.',
};

/// A read-only history projected from stored evidence, not reconstructed from
/// the latest booking status or a financial balance. The live heads-up and
/// acknowledgment flows retain their own existing behavior.
export async function readNotificationInbox(store, actor, params) {
  if (!actor || !['merchant', 'customer'].includes(actor.role))
    throw new ApiError(403, 'forbidden', 'Notification participant required');
  const limit = page(params.get('limit') ?? 30);
  const cursor = decodeCursor(params.get('cursor'), store.cursorSecret);
  if (cursor && (cursor.actor !== actor.id || cursor.role !== actor.role ||
    cursor.scope !== scope || typeof cursor.key !== 'string'))
    throw new ApiError(422, 'invalid_input', 'مؤشر التنبيهات يخص حساباً آخر.');
  const merchant = actor.role === 'merchant';
  const bookingOwner = merchant ? 'merchant_id' : 'customer_id';
  // Match the established staff invite visibility by verified phone or the
  // already-accepted employee ID plus the account profile's verified phone.
  // An absent private engagement configuration never widens visibility.
  const ownerHash = /^[a-f0-9]{64}$/i.test(store.privacySecret ?? '')
    ? store.engagement.owner(actor) : null;
  const { rows } = await store.pool.query(`
    WITH candidates AS (
      SELECT 'booking:'||a.id AS key,'booking' AS source,a.event_time AS happened,
        a.action AS kind,a.metadata->>'to' AS detail,NULL::text AS body,NULL::jsonb AS audience
      FROM bookings b
      JOIN fin08_audit_events a ON a.entity_type='booking' AND a.entity_id=b.id::text
      WHERE b.${bookingOwner}=$1 AND
        ((a.action='created' AND b.created_by_role<>$2) OR
         (a.action='status_changed' AND $2='customer') OR
         (a.action IN ('cancelled','customer_confirmed') AND $2='merchant'))
      UNION ALL
      SELECT 'relationship:'||r.id||':pending','financial',a.event_time,
        'relationship_requested',NULL,NULL,NULL
      FROM merchant_relationships r
      JOIN fin08_audit_events a ON a.entity_type='relationship' AND a.entity_id=r.id::text
      WHERE r.created_by_role<>$2 AND
        ${merchant ? 'r.merchant_id=$1' : 'r.customer_id=$1 AND financial_customer_for_contact(r.contact_id)=$1'}
        AND a.action IN ('merchant_requested','merchant_private_contact_invitation_delivered_pending',
          'customer_requested_relationship','customer_requested_financial_link')
      UNION ALL
      SELECT 'financial:'||f.version,'financial',f.committed_at,
        f.source,NULL,NULL,NULL
      FROM financial_changes f
      JOIN merchant_contacts c ON c.id=f.contact_id
      WHERE f.role=$2 AND f.subject=$1 AND f.source IN ('claim','operation','contact')
        AND ${merchant ? 'c.merchant_id=$1' : customerApprovedFinancialNotice}
        AND (f.source<>'contact' OR EXISTS (
          SELECT FROM merchant_relationships r WHERE r.contact_id=c.id AND r.merchant_id=c.merchant_id))
      UNION ALL
      SELECT 'subscription:'||n.id,'subscription',n.created_at,n.kind,NULL,n.message,NULL
      FROM subscription_notifications n
      WHERE n.subject=$1 AND n.account_type=$2
      UNION ALL
      SELECT 'engagement:'||n.id,'engagement',n.created_at,n.kind,NULL,n.message,s.audience
      FROM engagement_notifications n
      LEFT JOIN engagement_surveys s ON n.kind='survey' AND s.id=n.entity_id
      WHERE $3::text IS NOT NULL AND n.available_at<=now() AND
        ((n.subject=$1 AND n.account_type=$2) OR n.owner_hash=$3)
        AND (n.kind<>'survey' OR (s.status='published' AND s.starts_at<=now() AND s.ends_at>now()))
      UNION ALL
      SELECT 'staff:'||m.id,'staff',m.created_at,m.status,NULL,NULL,NULL
      FROM staff_memberships m
      JOIN subscription_account_profiles p ON p.subject=$1 AND p.account_type=$2
        AND p.phone=m.phone
      WHERE m.status='invited' OR (m.employee_id=$1 AND m.accepted_at IS NOT NULL)
    )
    SELECT key,source,happened,happened::text AS cursor_time,kind,detail,body,audience
      FROM candidates
      WHERE ($4::timestamptz IS NULL OR (happened,key)<($4::timestamptz,$5::text))
      ORDER BY happened DESC,key DESC LIMIT $6
  `, [actor.id, actor.role, ownerHash, cursor?.createdAt ?? null,
    cursor?.key ?? null, limit+1]);
  const selected = rows.slice(0, limit);
  const items = [];
  for (const row of selected) {
    // Audience policy can narrow access after issuance. Use the same check as
    // the engagement feed, including for records marked read in the past.
    if (row.source === 'engagement' && row.kind === 'survey' &&
      !(await store.engagement.matches(actor, { audience: row.audience }))) continue;
    const data = presentation(row);
    if (data) items.push({ id:row.key, received_at:row.happened, source:row.source, ...data });
  }
  const tail = selected.at(-1);
  return {
    scope,
    items,
    next_cursor: rows.length > limit ? encodeCursor({ scope,
      actor: actor.id, role: actor.role,
      id: cursorId, snapshot: new Date().toISOString(),
      createdAt: tail.cursor_time, key: tail.key,
    }, store.cursorSecret) : null,
  };
}

function presentation(row) {
  switch (row.source) {
    case 'booking': {
      if (row.kind === 'created') return { title:'حجز جديد', message:'وصل طلب حجز.' };
      const status = row.kind === 'customer_confirmed' ? 'confirmed' :
        row.kind === 'cancelled' ? 'cancelled' : row.detail;
      // Only show a stage if the source action actually recorded it.
      const message = bookingStatus[status];
      return typeof message === 'string' ? { title:'تحديث حالة الحجز', message } : null;
    }
    case 'financial':
      if (row.kind === 'relationship_requested') return {
        title:'وصل طلب ارتباط جديد',message:'افتح طلبات الارتباط في الرئيسية لمراجعة الطلب وحالته الحالية.',
      };
      return row.kind === 'contact'
        ? { title:'تحديث الارتباط المالي', message:'راجع الارتباطات في حسابك.' }
        : { title:'تحديث حركة مالية', message:'راجع تفاصيل العملية وحالتها الحالية في صفحة الحركة.' };
    case 'subscription': return { title:'تنبيه الاشتراك', message:row.body };
    case 'engagement': return { title:'تنبيه المشاركة', message:row.body };
    case 'staff': return { title:'دعوة عمل',message:'راجع الدعوات في مساحات العمل.' };
    default: return null;
  }
}
