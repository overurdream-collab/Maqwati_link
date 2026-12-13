-- Identity database ONLY. Administrative session revocation is audited here.
CREATE TABLE IF NOT EXISTS admin_audit_events (
  id uuid PRIMARY KEY,
  actor text NOT NULL,
  action text NOT NULL,
  entity_id text NOT NULL,
  before_value jsonb NOT NULL,
  after_value jsonb NOT NULL,
  reason text NOT NULL CHECK (length(trim(reason)) BETWEEN 3 AND 500),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_audit_time ON admin_audit_events(created_at DESC,id DESC);
CREATE OR REPLACE FUNCTION admin_immutable_audit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Administrative audit events are immutable'; END $$;
DROP TRIGGER IF EXISTS admin_audit_immutable ON admin_audit_events;
CREATE TRIGGER admin_audit_immutable BEFORE UPDATE OR DELETE ON admin_audit_events
FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
