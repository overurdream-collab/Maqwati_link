BEGIN;
-- Finance database ONLY, after 015. Staff act for one verified merchant workspace.
ALTER TABLE subscription_account_profiles ADD COLUMN IF NOT EXISTS phone text;
CREATE UNIQUE INDEX IF NOT EXISTS subscriber_verified_phone ON subscription_account_profiles(phone) WHERE phone IS NOT NULL;
CREATE TABLE IF NOT EXISTS staff_role_templates(id text PRIMARY KEY,name text NOT NULL,permissions jsonb NOT NULL CHECK(jsonb_typeof(permissions)='array'),version integer NOT NULL DEFAULT 1);
INSERT INTO staff_role_templates(id,name,permissions) VALUES
('cashier','الكاشير','["clients.read","payments.create","operations.own.read"]'),
('finance_manager','المسؤول المالي','["clients.read","operations.read","balances.read","pending.read","statements.read","statements.export","reports.read"]'),
('store_manager','مدير المتجر','["store.read","store.edit","offers.edit","media.edit","bookings.read"]'),
('custom','موظف مخصص','[]') ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS merchant_staff_roles(id uuid PRIMARY KEY,merchant_id text NOT NULL REFERENCES merchant_profiles(merchant_id),name text NOT NULL,permissions jsonb NOT NULL CHECK(jsonb_typeof(permissions)='array'),version integer NOT NULL DEFAULT 1,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS staff_memberships(
 id uuid PRIMARY KEY,merchant_id text NOT NULL REFERENCES merchant_profiles(merchant_id),employee_id text,
 phone text NOT NULL,name text NOT NULL,role_key text NOT NULL,permissions jsonb NOT NULL CHECK(jsonb_typeof(permissions)='array'),
 status text NOT NULL CHECK(status IN ('invited','active','disabled','removed')),
 version integer NOT NULL DEFAULT 1,created_at timestamptz NOT NULL DEFAULT now(),accepted_at timestamptz,last_seen_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS staff_current_phone ON staff_memberships(merchant_id,phone) WHERE status<>'removed';
CREATE UNIQUE INDEX IF NOT EXISTS staff_current_person ON staff_memberships(merchant_id,employee_id) WHERE status<>'removed' AND employee_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS staff_employee_lookup ON staff_memberships(employee_id,status);
CREATE TABLE IF NOT EXISTS staff_activity(id uuid PRIMARY KEY,merchant_id text NOT NULL,membership_id uuid NOT NULL REFERENCES staff_memberships(id),actor_id text NOT NULL,method text NOT NULL,route text NOT NULL,outcome text NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS staff_activity_owner ON staff_activity(merchant_id,created_at DESC,id DESC);
DROP TRIGGER IF EXISTS staff_activity_immutable ON staff_activity;
CREATE TRIGGER staff_activity_immutable BEFORE UPDATE OR DELETE ON staff_activity FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
ALTER TABLE merchant_claims ADD COLUMN IF NOT EXISTS executed_by text;
ALTER TABLE relationship_operations ADD COLUMN IF NOT EXISTS executed_by text;
ALTER TABLE relationship_operations ADD COLUMN IF NOT EXISTS decision_executed_by text;
ALTER TABLE financial_movements ADD COLUMN IF NOT EXISTS executed_by text;
ALTER TABLE financial_movements ADD COLUMN IF NOT EXISTS posted_by text;
-- Existing rows retain unknown legacy executor; no historical identity is invented.
CREATE OR REPLACE FUNCTION record_financial_executor() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE principal text:=NULLIF(current_setting('maqwati.executor',true),'');
BEGIN
 IF TG_OP='INSERT' THEN
  IF TG_TABLE_NAME='financial_movements' THEN
   SELECT executed_by INTO NEW.executed_by FROM relationship_operations WHERE id=NEW.source_operation_id;
   IF NEW.executed_by IS NULL THEN SELECT executed_by INTO NEW.executed_by FROM merchant_claims WHERE id=NEW.source_claim_id; END IF;
   NEW.posted_by:=principal;
  ELSE NEW.executed_by:=COALESCE(principal,to_jsonb(NEW)->>'created_by',to_jsonb(NEW)->>'merchant_id'); END IF;
 ELSE
  IF NEW.executed_by IS DISTINCT FROM OLD.executed_by THEN RAISE EXCEPTION 'Recorded financial executor is immutable'; END IF;
  IF TG_TABLE_NAME='relationship_operations' THEN
   IF OLD.decision_executed_by IS NOT NULL AND NEW.decision_executed_by IS DISTINCT FROM OLD.decision_executed_by THEN RAISE EXCEPTION 'Recorded decision executor is immutable'; END IF;
   IF OLD.status='pending' AND NEW.status<>'pending' THEN NEW.decision_executed_by:=COALESCE(principal,NEW.decided_by); END IF;
  END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS claim_executor ON merchant_claims;
CREATE TRIGGER claim_executor BEFORE INSERT OR UPDATE ON merchant_claims FOR EACH ROW EXECUTE FUNCTION record_financial_executor();
DROP TRIGGER IF EXISTS operation_executor ON relationship_operations;
CREATE TRIGGER operation_executor BEFORE INSERT OR UPDATE ON relationship_operations FOR EACH ROW EXECUTE FUNCTION record_financial_executor();
DROP TRIGGER IF EXISTS movement_executor ON financial_movements;
CREATE TRIGGER movement_executor BEFORE INSERT ON financial_movements FOR EACH ROW EXECUTE FUNCTION record_financial_executor();
CREATE OR REPLACE FUNCTION protect_staff_identity() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.id<>OLD.id OR NEW.merchant_id<>OLD.merchant_id OR NEW.phone<>OLD.phone OR (OLD.employee_id IS NOT NULL AND NEW.employee_id IS DISTINCT FROM OLD.employee_id) THEN RAISE EXCEPTION 'Staff membership identity is immutable'; END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS staff_identity_immutable ON staff_memberships;
CREATE TRIGGER staff_identity_immutable BEFORE UPDATE ON staff_memberships FOR EACH ROW EXECUTE FUNCTION protect_staff_identity();
ALTER TABLE commercial_plans ADD COLUMN IF NOT EXISTS staff_permissions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(staff_permissions)='array');

COMMIT;
