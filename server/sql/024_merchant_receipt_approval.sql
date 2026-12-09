-- Add merchant receipt provenance without rewriting historical financial records.
BEGIN;
ALTER TABLE relationship_operations DROP CONSTRAINT relationship_operations_approval_method_check,
  ADD CONSTRAINT relationship_operations_approval_method_check
    CHECK (approval_method IN ('manual','delegated_policy','merchant_receipt')),
  ADD CONSTRAINT merchant_receipt_operation_shape CHECK (
    approval_method <> 'merchant_receipt' OR
    (operation_type='payment' AND created_by_role='merchant'
      AND created_by=merchant_id AND status='approved' AND decided_at IS NOT NULL
      AND decided_by IS NOT NULL AND decided_by=created_by AND auto_policy_version IS NULL
      AND reversal_of_movement_id IS NULL AND replaces_operation_id IS NULL)
  );
ALTER TABLE customer_claim_decisions DROP CONSTRAINT customer_claim_decisions_approval_method_check,
  ADD CONSTRAINT customer_claim_decisions_approval_method_check
    CHECK (approval_method IN ('manual','delegated_policy','merchant_receipt'));

-- Legacy claims mark the *beneficiary* customer, not their consent.
-- The method cannot be changed after insertion (existing migration 021).
CREATE FUNCTION financial_guard_legacy_merchant_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF (NEW.decision <> 'accept' OR NEW.auto_policy_version IS NOT NULL OR NOT EXISTS(
  SELECT 1 FROM merchant_claims cl
  JOIN merchant_relationships r ON r.contact_id=cl.contact_id AND r.merchant_id=cl.merchant_id
  JOIN merchant_contacts c ON c.id=cl.contact_id AND c.merchant_id=cl.merchant_id
  JOIN verified_contact_links vl ON vl.merchant_id=c.merchant_id AND vl.contact_id=c.id
  JOIN customer_phone_evidence ev ON ev.proof_reference=vl.proof_reference
   AND ev.customer_id=vl.customer_id AND ev.normalized_phone=c.normalized_phone AND ev.revoked_at IS NULL
  WHERE cl.id=NEW.claim_id AND cl.operation_type='payment' AND cl.merchant_id=NEW.merchant_id
   AND r.customer_id=NEW.customer_id AND r.customer_id=vl.customer_id AND r.status='approved'
   AND (SELECT COUNT(DISTINCT owner.customer_id) FROM customer_phone_evidence owner
    WHERE owner.normalized_phone=c.normalized_phone AND owner.revoked_at IS NULL)=1
 )) THEN
  RAISE EXCEPTION 'Merchant receipt requires a payment for a verified approved relationship' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER financial_legacy_merchant_receipt BEFORE INSERT ON customer_claim_decisions
 FOR EACH ROW WHEN (NEW.approval_method='merchant_receipt')
 EXECUTE FUNCTION financial_guard_legacy_merchant_receipt();
COMMIT;
