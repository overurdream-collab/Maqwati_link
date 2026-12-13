import { ApiError } from './validation.mjs';

// Older clients omit this field. In the new review flow a reason is required
// in the form and verified by the server before any decision is committed.
export function rejectionReason(body, selected) {
  if (body.reason === undefined) return null;
  if (selected !== 'reject' || typeof body.reason !== 'string' ||
      body.reason.length > 500 || body.reason.trim().length < 3)
    throw new ApiError(422, 'invalid_rejection_reason', 'اكتب سبب رفض بين ٣ و٥٠٠ حرف.');
  return body.reason.trim();
}

export function reasonAudit(reason) {
  return reason === null ? {} : { decision_rejection_reason: reason };
}

export function reasonReceipt(reason) {
  return reason === null ? {} : { rejection_reason_recorded: true };
}

export async function assertSameRejectionReason(db, entity, id, reason) {
  if (reason === null) return;
  const found = await db.query(
    `SELECT metadata->>'decision_rejection_reason' AS reason FROM fin08_audit_events
     WHERE entity_type=$1 AND entity_id=$2 AND metadata ? 'decision_rejection_reason'
     ORDER BY event_time,id LIMIT 1`, [entity,id],
  );
  if (found.rows[0]?.reason !== reason)
    throw new ApiError(409,'rejection_reason_conflict','الطلب محسوم؛ لا يمكن استبدال سبب الرفض.');
}
