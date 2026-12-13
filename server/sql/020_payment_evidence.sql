BEGIN;
CREATE TABLE IF NOT EXISTS financial_payment_evidence(
 operation_id uuid PRIMARY KEY REFERENCES relationship_operations(id),method text,wallet text,reference text,mime text,data bytea,sha256 text,created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(method IS NULL OR length(method) BETWEEN 1 AND 160),CHECK(wallet IS NULL OR length(wallet) BETWEEN 1 AND 160),CHECK(reference IS NULL OR length(reference) BETWEEN 1 AND 160),
 CHECK((data IS NULL AND mime IS NULL AND sha256 IS NULL) OR (octet_length(data) BETWEEN 12 AND 5000000 AND mime IN ('image/png','image/jpeg','image/webp') AND length(sha256)=64))
);
DROP TRIGGER IF EXISTS financial_evidence_immutable ON financial_payment_evidence;
CREATE TRIGGER financial_evidence_immutable BEFORE UPDATE OR DELETE ON financial_payment_evidence FOR EACH ROW EXECUTE FUNCTION admin_immutable_audit();
COMMIT;
