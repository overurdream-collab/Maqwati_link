BEGIN;
-- Finance/commercial database only. No writes to approved financial ledgers.
ALTER TABLE commercial_plans ADD COLUMN IF NOT EXISTS account_type text NOT NULL DEFAULT 'merchant' CHECK(account_type IN ('merchant','customer'));
ALTER TABLE commercial_plans ADD COLUMN IF NOT EXISTS tier text CHECK(tier IN ('basic','silver','gold'));
ALTER TABLE commercial_plans ADD COLUMN IF NOT EXISTS features jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(features)='object');
ALTER TABLE commercial_plans ADD COLUMN IF NOT EXISTS limits jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(limits)='object');
CREATE UNIQUE INDEX IF NOT EXISTS commercial_plan_tier ON commercial_plans(account_type,tier) WHERE tier IS NOT NULL;

CREATE TABLE IF NOT EXISTS subscription_payment_accounts (
  id uuid PRIMARY KEY, provider text NOT NULL, recipient text NOT NULL, label text NOT NULL,
  instructions text NOT NULL DEFAULT '', enabled boolean NOT NULL DEFAULT true,
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(provider,recipient)
);
CREATE TABLE IF NOT EXISTS subscription_policy (
  id boolean PRIMARY KEY DEFAULT true CHECK(id),
  renewal_mode text CHECK(renewal_mode IN ('append','replace')),
  upgrade_mode text CHECK(upgrade_mode IN ('immediate','after_current')),
  version integer NOT NULL DEFAULT 1
);
INSERT INTO subscription_policy(id) VALUES(true) ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS subscription_requests (
  id uuid PRIMARY KEY, subject text NOT NULL, account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),
  plan_id uuid NOT NULL REFERENCES commercial_plans(id), plan_snapshot jsonb NOT NULL,
  kind text NOT NULL CHECK(kind IN ('new','renewal','upgrade')),
  payment_account_id uuid NOT NULL REFERENCES subscription_payment_accounts(id),
  payment_account_snapshot jsonb NOT NULL,
  status text NOT NULL DEFAULT 'new' CHECK(status IN ('new','reviewing','verifying','clarification','active','rejected','cancelled')),
  reference text, deposit_date date, receipt_mime text, receipt bytea,
  user_message text, admin_message text,
  idempotency_key text NOT NULL, request_digest text NOT NULL,
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(subject,account_type,idempotency_key),
  CHECK((receipt IS NULL AND receipt_mime IS NULL) OR (octet_length(receipt) BETWEEN 12 AND 5000000 AND receipt_mime IN ('image/jpeg','image/png','image/webp')))
);
CREATE INDEX IF NOT EXISTS subscription_requests_owner ON subscription_requests(subject,account_type,created_at DESC,id DESC);
CREATE TABLE IF NOT EXISTS subscription_deposits (
  id uuid PRIMARY KEY, verified_for_request uuid NOT NULL REFERENCES subscription_requests(id), payment_account_id uuid NOT NULL REFERENCES subscription_payment_accounts(id),
  reference text NOT NULL CHECK(length(reference) BETWEEN 1 AND 160),
  internal_reference boolean NOT NULL DEFAULT false,
  amount numeric(20,4) NOT NULL CHECK(amount>=0), currency text NOT NULL CHECK(currency IN ('YER','SAR','USD')),
  deposit_date date NOT NULL, verified_by text NOT NULL, evidence text NOT NULL CHECK(length(trim(evidence)) BETWEEN 3 AND 500),
  status text NOT NULL CHECK(status IN ('verified','used')),
  used_by_request uuid UNIQUE REFERENCES subscription_requests(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(payment_account_id,reference),
  CHECK((status='used')=(used_by_request IS NOT NULL))
);
-- One accepted request, one immutable subscription period, one deposit.
CREATE TABLE IF NOT EXISTS account_subscription_periods (
  id uuid PRIMARY KEY, subject text NOT NULL, account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),
  request_id uuid UNIQUE REFERENCES subscription_requests(id),
  deposit_id uuid UNIQUE REFERENCES subscription_deposits(id),
  plan_snapshot jsonb NOT NULL,
  starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS subscription_period_owner ON account_subscription_periods(subject,account_type,starts_at,ends_at);
CREATE TABLE IF NOT EXISTS account_subscriptions (
  subject text NOT NULL, account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),
  plan_snapshot jsonb NOT NULL, status text NOT NULL CHECK(status IN ('active','paused','cancelled')),
  starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
  version integer NOT NULL DEFAULT 1, PRIMARY KEY(subject,account_type)
);
CREATE TABLE IF NOT EXISTS subscription_notifications (
  id uuid PRIMARY KEY, subject text NOT NULL, account_type text NOT NULL,
  request_id uuid NOT NULL REFERENCES subscription_requests(id), kind text NOT NULL,
  message text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), read_at timestamptz,
  UNIQUE(request_id,kind)
);
CREATE TABLE IF NOT EXISTS subscription_usage (
  subject text NOT NULL, account_type text NOT NULL, period_key text NOT NULL,
  metric text NOT NULL, count integer NOT NULL CHECK(count>=0),
  PRIMARY KEY(subject,account_type,period_key,metric)
);
-- Keep prior subscription history and bank evidence immutable to ordinary writes.
DROP TRIGGER IF EXISTS subscription_period_immutable ON account_subscription_periods;
CREATE TRIGGER subscription_period_immutable BEFORE UPDATE OR DELETE ON account_subscription_periods FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();

CREATE OR REPLACE FUNCTION prevent_used_deposit_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF OLD.status='used' THEN RAISE EXCEPTION 'Consumed subscription deposits are immutable'; END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS deposit_used_immutable ON subscription_deposits;
CREATE TRIGGER deposit_used_immutable BEFORE UPDATE OR DELETE ON subscription_deposits FOR EACH ROW EXECUTE FUNCTION prevent_used_deposit_change();

CREATE TABLE IF NOT EXISTS subscription_usage_tokens(subject text NOT NULL, account_type text NOT NULL, period_key text NOT NULL, metric text NOT NULL, token text NOT NULL, PRIMARY KEY(subject,account_type,period_key,metric,token));
CREATE TABLE IF NOT EXISTS subscription_period_supersessions (
  period_id uuid PRIMARY KEY REFERENCES account_subscription_periods(id),
  by_request uuid NOT NULL REFERENCES subscription_requests(id), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE OR REPLACE VIEW effective_subscription_periods AS SELECT p.* FROM account_subscription_periods p WHERE NOT EXISTS(SELECT 1 FROM subscription_period_supersessions s WHERE s.period_id=p.id);
CREATE TABLE IF NOT EXISTS subscription_account_profiles(subject text NOT NULL,account_type text NOT NULL CHECK(account_type IN ('merchant','customer')),account_name text,registered_at timestamptz NOT NULL,PRIMARY KEY(subject,account_type));
ALTER TABLE subscription_requests ADD COLUMN IF NOT EXISTS account_name text;
CREATE TABLE IF NOT EXISTS subscription_trial_policies(account_type text PRIMARY KEY CHECK(account_type IN ('merchant','customer')),enabled boolean NOT NULL DEFAULT false,plan_id uuid REFERENCES commercial_plans(id),duration_days integer CHECK(duration_days BETWEEN 1 AND 3660),eligible_since timestamptz,reminder_hours integer CHECK(reminder_hours BETWEEN 0 AND 8760),limits jsonb NOT NULL DEFAULT '{}'::jsonb,version integer NOT NULL DEFAULT 1);
INSERT INTO subscription_trial_policies(account_type) VALUES('merchant'),('customer') ON CONFLICT DO NOTHING;
CREATE TABLE IF NOT EXISTS subscription_trials(subject text NOT NULL,account_type text NOT NULL,plan_snapshot jsonb NOT NULL,starts_at timestamptz NOT NULL,ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),PRIMARY KEY(subject,account_type));
DROP TRIGGER IF EXISTS subscription_trial_immutable ON subscription_trials;
CREATE TRIGGER subscription_trial_immutable BEFORE UPDATE OR DELETE ON subscription_trials FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
CREATE OR REPLACE FUNCTION immutable_subscription_quote() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF ROW(NEW.id,NEW.subject,NEW.account_type,NEW.plan_id,NEW.plan_snapshot,NEW.kind,NEW.payment_account_id,NEW.payment_account_snapshot,NEW.idempotency_key,NEW.request_digest) IS DISTINCT FROM ROW(OLD.id,OLD.subject,OLD.account_type,OLD.plan_id,OLD.plan_snapshot,OLD.kind,OLD.payment_account_id,OLD.payment_account_snapshot,OLD.idempotency_key,OLD.request_digest) THEN RAISE EXCEPTION 'Subscription quote identity and financial snapshot are immutable'; END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS subscription_quote_immutable ON subscription_requests;
CREATE TRIGGER subscription_quote_immutable BEFORE UPDATE ON subscription_requests FOR EACH ROW EXECUTE FUNCTION immutable_subscription_quote();
CREATE OR REPLACE FUNCTION prevent_used_deposit_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' OR OLD.status='used' THEN RAISE EXCEPTION 'Verified or consumed subscription deposits are immutable'; END IF;
 IF ROW(NEW.id,NEW.payment_account_id,NEW.reference,NEW.internal_reference,NEW.amount,NEW.currency,NEW.deposit_date,NEW.verified_by,NEW.evidence,NEW.verified_for_request) IS DISTINCT FROM ROW(OLD.id,OLD.payment_account_id,OLD.reference,OLD.internal_reference,OLD.amount,OLD.currency,OLD.deposit_date,OLD.verified_by,OLD.evidence,OLD.verified_for_request) THEN RAISE EXCEPTION 'Verified deposit evidence is immutable'; END IF;
 RETURN NEW;
END $$;
ALTER TABLE subscription_policy ADD COLUMN IF NOT EXISTS max_pending_requests integer NOT NULL DEFAULT 10 CHECK(max_pending_requests BETWEEN 1 AND 100);
CREATE TABLE IF NOT EXISTS subscription_proofs(id uuid PRIMARY KEY,request_id uuid NOT NULL REFERENCES subscription_requests(id),submitted_by text NOT NULL,reference text,deposit_date date NOT NULL,mime text NOT NULL CHECK(mime IN ('image/png','image/jpeg','image/webp')),data bytea NOT NULL CHECK(octet_length(data) BETWEEN 12 AND 5000000),sha256 text NOT NULL,request_version integer NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(request_id,request_version));
DROP TRIGGER IF EXISTS subscription_proof_immutable ON subscription_proofs;
CREATE TRIGGER subscription_proof_immutable BEFORE UPDATE OR DELETE ON subscription_proofs FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
ALTER TABLE subscription_policy ADD COLUMN IF NOT EXISTS require_subscription boolean NOT NULL DEFAULT false;
ALTER TABLE subscription_policy ADD COLUMN IF NOT EXISTS enforcement_since timestamptz;
ALTER TABLE subscription_notifications ALTER COLUMN request_id DROP NOT NULL;
ALTER TABLE subscription_notifications ADD COLUMN IF NOT EXISTS source_event text;
CREATE UNIQUE INDEX IF NOT EXISTS subscription_notification_source ON subscription_notifications(source_event) WHERE source_event IS NOT NULL;

-- Approved by the owner: renewal appends, upgrade starts immediately without proration.
UPDATE subscription_policy SET renewal_mode=COALESCE(renewal_mode,'append'),upgrade_mode=COALESCE(upgrade_mode,'immediate') WHERE id=true;

COMMIT;
