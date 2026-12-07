BEGIN;
CREATE OR REPLACE FUNCTION financial_claim_delegation_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='UPDATE' AND ROW(NEW.approval_method,NEW.auto_policy_version) IS DISTINCT FROM ROW(OLD.approval_method,OLD.auto_policy_version) THEN
  RAISE EXCEPTION 'Decision authorization provenance is immutable' USING ERRCODE='23514';
 END IF;
 IF NEW.approval_method='delegated_policy' AND NOT EXISTS(
  SELECT 1 FROM merchant_claims c JOIN merchant_relationships r ON r.contact_id=c.contact_id AND r.merchant_id=c.merchant_id
  JOIN relationship_auto_approval_policies p ON p.relationship_id=r.id
  WHERE c.id=NEW.claim_id AND c.operation_type='debt' AND c.merchant_id=NEW.merchant_id
    AND r.customer_id=NEW.customer_id AND r.status='approved' AND p.enabled
    AND p.version=NEW.auto_policy_version AND c.occurred_at>=p.effective_at AND NEW.decision='accept'
 ) THEN RAISE EXCEPTION 'Invalid future debt delegation' USING ERRCODE='23514'; END IF;
 IF NEW.approval_method='manual' AND NEW.auto_policy_version IS NOT NULL THEN
  RAISE EXCEPTION 'Manual decision cannot claim delegated provenance' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER financial_claim_delegation BEFORE INSERT OR UPDATE ON customer_claim_decisions FOR EACH ROW EXECUTE FUNCTION financial_claim_delegation_guard();
CREATE OR REPLACE FUNCTION financial_relationship_requester_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.created_by_role IS DISTINCT FROM OLD.created_by_role THEN RAISE EXCEPTION 'Relationship requester is immutable' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER financial_relationship_requester BEFORE UPDATE ON merchant_relationships FOR EACH ROW EXECUTE FUNCTION financial_relationship_requester_guard();
CREATE OR REPLACE FUNCTION financial_recorded_provenance_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF ROW(NEW.id,NEW.created_at,NEW.occurred_at) IS DISTINCT FROM ROW(OLD.id,OLD.created_at,OLD.occurred_at) THEN
  RAISE EXCEPTION 'Original financial identity and recording time are immutable' USING ERRCODE='23514';
 END IF;
 IF TG_TABLE_NAME='relationship_operations' THEN
  IF ROW(NEW.created_by,NEW.created_by_role,NEW.approval_method,NEW.auto_policy_version) IS DISTINCT FROM ROW(OLD.created_by,OLD.created_by_role,OLD.approval_method,OLD.auto_policy_version) THEN
   RAISE EXCEPTION 'Original financial actor and authorization provenance are immutable' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER financial_claim_recorded_provenance BEFORE UPDATE ON merchant_claims FOR EACH ROW EXECUTE FUNCTION financial_recorded_provenance_guard();
CREATE TRIGGER financial_operation_recorded_provenance BEFORE UPDATE ON relationship_operations FOR EACH ROW EXECUTE FUNCTION financial_recorded_provenance_guard();
COMMIT;
