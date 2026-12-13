-- Existing bookings remain unchanged. Link each converted booking to one
-- canonical operation without posting a movement or granting consent.
ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS debt_operation_id uuid REFERENCES relationship_operations(id);
CREATE UNIQUE INDEX IF NOT EXISTS bookings_debt_operation_once
  ON bookings(debt_operation_id) WHERE debt_operation_id IS NOT NULL;

CREATE OR REPLACE FUNCTION booking_debt_link_guard() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.debt_operation_id IS NOT NULL
     AND (NEW.debt_operation_id IS DISTINCT FROM OLD.debt_operation_id
          OR NEW.unit_price IS DISTINCT FROM OLD.unit_price
          OR NEW.bundles <> OLD.bundles
          OR NEW.currency <> OLD.currency
          OR NEW.settlement <> OLD.settlement) THEN
    RAISE EXCEPTION 'booking debt link and amount are immutable' USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.debt_operation_id IS NOT NULL AND
     (NEW.status <> 'collected' OR NEW.settlement <> 'unpaid' OR NEW.unit_price IS NULL
      OR NOT EXISTS (
        SELECT 1 FROM relationship_operations o
        WHERE o.id = NEW.debt_operation_id AND o.relationship_id = NEW.relationship_id
          AND o.merchant_id = NEW.merchant_id AND o.customer_id = NEW.customer_id
          AND o.operation_type = 'debt' AND o.created_by_role = 'merchant'
          AND o.approval_method = 'manual' AND o.currency = NEW.currency
          AND o.amount = NEW.unit_price * NEW.bundles
          AND (o.status = 'pending' OR (TG_OP = 'UPDATE' AND OLD.debt_operation_id = o.id))
      )) THEN
    RAISE EXCEPTION 'booking debt is not a matching manual request' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS bookings_debt_link_guard ON bookings;
CREATE TRIGGER bookings_debt_link_guard
  BEFORE INSERT OR UPDATE ON bookings
  FOR EACH ROW EXECUTE FUNCTION booking_debt_link_guard();
