-- Operational bookings only. A booking never creates debt, a payment, a ledger
-- movement, or customer financial consent. Converting a booking to a financial
-- obligation requires a separate merchant proposal and customer decision.
CREATE TABLE IF NOT EXISTS merchant_booking_settings (
  merchant_id text PRIMARY KEY REFERENCES merchant_profiles(merchant_id),
  enabled boolean NOT NULL DEFAULT false,
  all_day boolean NOT NULL DEFAULT false,
  opens_at_minute smallint NOT NULL DEFAULT 480
    CHECK (opens_at_minute BETWEEN 0 AND 1439),
  closes_at_minute smallint NOT NULL DEFAULT 1200
    CHECK (closes_at_minute BETWEEN 0 AND 1439),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (all_day OR opens_at_minute <> closes_at_minute)
);

-- The relationship identity is part of the foreign key so a booking can never
-- combine a different merchant, customer, or contact than the approved pairing.
CREATE UNIQUE INDEX IF NOT EXISTS merchant_relationships_booking_identity_idx
  ON merchant_relationships(id, merchant_id, customer_id, contact_id);

CREATE TABLE IF NOT EXISTS bookings (
  id uuid PRIMARY KEY,
  relationship_id uuid NOT NULL,
  merchant_id text NOT NULL,
  customer_id text NOT NULL,
  contact_id uuid NOT NULL,
  customer_name text NOT NULL
    CHECK (length(trim(customer_name)) BETWEEN 2 AND 160),
  customer_phone text NOT NULL
    CHECK (customer_phone ~ '^\+[1-9][0-9]{8,14}$'),
  item text NOT NULL CHECK (length(trim(item)) BETWEEN 1 AND 160),
  bundles integer NOT NULL CHECK (bundles BETWEEN 1 AND 10000),
  booking_day date NOT NULL,
  pickup_time text NOT NULL
    CHECK (pickup_time ~ '^(?:[01][0-9]|2[0-3]):[0-5][0-9]$'),
  note text CHECK (note IS NULL OR length(note) <= 500),
  unit_price numeric(20,4) CHECK (unit_price IS NULL OR unit_price > 0),
  currency text NOT NULL CHECK (currency IN ('YER','SAR','USD')),
  settlement text NOT NULL DEFAULT 'unknown'
    CHECK (settlement IN ('unknown','paid','unpaid')),
  status text NOT NULL DEFAULT 'awaiting_confirmation'
    CHECK (status IN ('awaiting_confirmation','confirmed','preparing','ready','collected','cancelled')),
  created_by_role text NOT NULL CHECK (created_by_role IN ('merchant','customer')),
  created_by text NOT NULL,
  idempotency_key text NOT NULL,
  request_digest char(64) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (created_by_role, created_by, idempotency_key),
  FOREIGN KEY (relationship_id, merchant_id, customer_id, contact_id)
    REFERENCES merchant_relationships(id, merchant_id, customer_id, contact_id),
  FOREIGN KEY (merchant_id, contact_id)
    REFERENCES merchant_contacts(merchant_id, id)
);

CREATE INDEX IF NOT EXISTS bookings_merchant_day_idx
  ON bookings(merchant_id, booking_day, pickup_time, created_at, id);
CREATE INDEX IF NOT EXISTS bookings_customer_idx
  ON bookings(customer_id, created_at DESC, id DESC);

-- Identity and provenance are immutable. Status may only move forward and a
-- cancelled/collected booking is terminal.
CREATE OR REPLACE FUNCTION bookings_guard_update() RETURNS trigger AS $$
BEGIN
  IF NEW.id <> OLD.id
     OR NEW.relationship_id <> OLD.relationship_id
     OR NEW.merchant_id <> OLD.merchant_id
     OR NEW.customer_id <> OLD.customer_id
     OR NEW.contact_id <> OLD.contact_id
     OR NEW.created_by_role <> OLD.created_by_role
     OR NEW.created_by <> OLD.created_by
     OR NEW.idempotency_key <> OLD.idempotency_key
     OR NEW.request_digest <> OLD.request_digest
     OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'booking identity is immutable' USING ERRCODE = 'check_violation';
  END IF;
  IF OLD.status IN ('collected','cancelled') AND NEW.status <> OLD.status THEN
    RAISE EXCEPTION 'terminal booking cannot change status' USING ERRCODE = 'check_violation';
  END IF;
  IF OLD.status = 'ready' AND NEW.status IN ('awaiting_confirmation','confirmed','preparing') THEN
    RAISE EXCEPTION 'booking status cannot move backwards' USING ERRCODE = 'check_violation';
  END IF;
  IF OLD.status = 'preparing' AND NEW.status IN ('awaiting_confirmation','confirmed') THEN
    RAISE EXCEPTION 'booking status cannot move backwards' USING ERRCODE = 'check_violation';
  END IF;
  IF OLD.status = 'confirmed' AND NEW.status = 'awaiting_confirmation' THEN
    RAISE EXCEPTION 'booking status cannot move backwards' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS bookings_guard_update ON bookings;
CREATE TRIGGER bookings_guard_update
  BEFORE UPDATE ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_guard_update();
