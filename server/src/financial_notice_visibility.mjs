// SQL uses the contact c and actor $1 from its enclosing read. A verified
// phone match identifies the customer; it is not relationship approval.
export const customerApprovedFinancialNotice = `
  financial_customer_for_contact(c.id)=$1 AND EXISTS (
    SELECT FROM merchant_relationships r
    WHERE r.contact_id=c.id AND r.merchant_id=c.merchant_id
      AND r.customer_id=$1 AND r.status='approved'
  )`;
