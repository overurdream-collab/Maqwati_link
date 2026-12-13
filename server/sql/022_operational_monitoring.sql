BEGIN;
-- Operational metadata only. No request bodies, identity, money, receipt or stack.
CREATE TABLE IF NOT EXISTS operational_incidents(
 id uuid PRIMARY KEY,fingerprint text NOT NULL,window_start timestamptz NOT NULL,
 service text NOT NULL,kind text NOT NULL,route text NOT NULL,release text NOT NULL,
 severity text NOT NULL CHECK(severity IN ('warning','error')),occurrences bigint NOT NULL DEFAULT 1,
 max_duration_ms integer NOT NULL DEFAULT 0,first_seen timestamptz NOT NULL DEFAULT now(),last_seen timestamptz NOT NULL DEFAULT now(),
 UNIQUE(fingerprint,window_start)
);
CREATE INDEX IF NOT EXISTS operational_incidents_recent ON operational_incidents(last_seen DESC);
CREATE TABLE IF NOT EXISTS operational_client_events(id uuid PRIMARY KEY,received_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS operational_alert_deliveries(
 incident_id uuid PRIMARY KEY REFERENCES operational_incidents(id),state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','sending','sent')),
 attempts integer NOT NULL DEFAULT 0,next_attempt_at timestamptz NOT NULL DEFAULT now(),lease_until timestamptz,sent_at timestamptz
);
CREATE INDEX IF NOT EXISTS operational_alert_due ON operational_alert_deliveries(next_attempt_at) WHERE state<>'sent';
COMMIT;
