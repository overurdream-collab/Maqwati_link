-- Finance database ONLY. Does not alter money, consent or approved ledger rows.
CREATE TABLE IF NOT EXISTS admin_audit_events (
  id uuid PRIMARY KEY, actor text NOT NULL, action text NOT NULL, entity_id text NOT NULL,
  before_value jsonb NOT NULL, after_value jsonb NOT NULL,
  reason text NOT NULL CHECK (length(trim(reason)) BETWEEN 3 AND 500),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_audit_time ON admin_audit_events(created_at DESC,id DESC);
CREATE OR REPLACE FUNCTION admin_immutable_audit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Administrative audit events are immutable'; END $$;
DROP TRIGGER IF EXISTS admin_audit_immutable ON admin_audit_events;
CREATE TRIGGER admin_audit_immutable BEFORE UPDATE OR DELETE ON admin_audit_events
FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();

CREATE TABLE IF NOT EXISTS commercial_service_flags (
  id text PRIMARY KEY CHECK (id IN ('bookings','storefront','media_upload')),
  enabled boolean NOT NULL DEFAULT true, version integer NOT NULL DEFAULT 1,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO commercial_service_flags(id) VALUES ('bookings'),('storefront'),('media_upload')
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS commercial_plans (
  id uuid PRIMARY KEY, name text NOT NULL CHECK(length(trim(name)) BETWEEN 2 AND 100),
  price numeric(20,4) NOT NULL CHECK(price>=0),
  currency text NOT NULL CHECK(currency IN ('YER','SAR','USD')),
  duration_days integer NOT NULL CHECK(duration_days BETWEEN 1 AND 3660),
  services jsonb NOT NULL CHECK(jsonb_typeof(services)='array'),
  enabled boolean NOT NULL DEFAULT true, version integer NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS merchant_subscriptions (
  merchant_id text PRIMARY KEY REFERENCES merchant_profiles(merchant_id),
  plan_id uuid NOT NULL REFERENCES commercial_plans(id),
  plan_snapshot jsonb NOT NULL,
  status text NOT NULL CHECK(status IN ('active','paused','cancelled')),
  starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK(ends_at>starts_at),
  version integer NOT NULL DEFAULT 1, updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS admin_store_moderation (
  merchant_id text PRIMARY KEY REFERENCES merchant_profiles(merchant_id),
  hidden boolean NOT NULL, reason text NOT NULL, updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS admin_media_moderation (
  merchant_id text NOT NULL REFERENCES merchant_profiles(merchant_id),
  item_key text NOT NULL CHECK(length(item_key) BETWEEN 1 AND 100),
  hidden boolean NOT NULL, reason text NOT NULL, updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(merchant_id,item_key)
);

-- Metadata only: list queries never transfer all merchants' Base64 payloads.
CREATE OR REPLACE VIEW admin_studio_items AS
SELECT merchant_id,'banner'::text AS item_key,'image'::text AS kind,banner_mime AS mime,
  'بانر المتجر'::text AS caption,length(banner_base64) AS encoded_bytes
FROM merchant_storefronts WHERE banner_base64 IS NOT NULL
UNION ALL
SELECT s.merchant_id,'media:'||(m->>'id'),m->>'kind',m->>'mime',m->>'caption',length(m->>'data_base64')
FROM merchant_storefronts s CROSS JOIN LATERAL jsonb_array_elements(s.media) m
UNION ALL
SELECT s.merchant_id,'ad:'||encode(sha256(convert_to(a->>'image_base64','UTF8')),'hex'),
  'image',a->>'image_mime',a->>'title',length(a->>'image_base64')
FROM merchant_storefronts s CROSS JOIN LATERAL jsonb_array_elements(s.ads) a
WHERE a->>'image_base64' IS NOT NULL;
