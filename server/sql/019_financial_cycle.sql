BEGIN;
-- Rebuildable read model and commit-ordered change feed. Canonical facts remain
-- the guarded source requests, decisions and append-only financial_movements.
LOCK TABLE merchant_claims,relationship_operations,customer_claim_decisions,financial_movements IN SHARE ROW EXCLUSIVE MODE;
ALTER TABLE merchant_relationships ADD COLUMN IF NOT EXISTS created_by_role text NOT NULL DEFAULT 'merchant' CHECK(created_by_role IN ('merchant','customer'));
ALTER TABLE customer_claim_decisions ADD COLUMN IF NOT EXISTS approval_method text NOT NULL DEFAULT 'manual' CHECK(approval_method IN ('manual','delegated_policy'));
ALTER TABLE customer_claim_decisions ADD COLUMN IF NOT EXISTS auto_policy_version integer;
CREATE OR REPLACE VIEW financial_source_rows AS
 SELECT 'claim'::text AS source,cl.id,cl.merchant_id,cl.contact_id,cl.amount,cl.currency,cl.operation_type AS type,cl.description,cl.created_at,cl.occurred_at,cl.merchant_id AS created_by,'merchant'::text AS created_by_role,cl.executed_by,COALESCE(d.approval_method,'manual')::text AS approval_method,
 CASE WHEN fm.id IS NOT NULL THEN 'approved' WHEN cl.superseded_by_claim_id IS NOT NULL THEN 'superseded' WHEN d.decision='reject' THEN 'rejected' ELSE 'pending' END AS status,
 d.decision,EXISTS(SELECT 1 FROM financial_amendment_requests a WHERE a.original_claim_id=cl.id AND a.status='pending') AS amendment_pending,fm.id AS movement_id,fm.posted_at AS approved_at
 FROM merchant_claims cl LEFT JOIN customer_claim_decisions d ON d.claim_id=cl.id LEFT JOIN financial_movements fm ON fm.source_claim_id=cl.id
 UNION ALL
 SELECT 'operation',o.id,o.merchant_id,r.contact_id,o.amount,o.currency,o.operation_type,o.description,o.created_at,o.occurred_at,o.created_by,o.created_by_role,o.executed_by,o.approval_method,
 CASE WHEN fm.id IS NOT NULL THEN 'approved' WHEN o.status IN ('rejected','superseded') THEN o.status ELSE 'pending' END,
 CASE WHEN o.status='approved' THEN 'accept' WHEN o.status='rejected' THEN 'reject' END,
 EXISTS(SELECT 1 FROM financial_amendment_requests a WHERE a.original_operation_id=o.id AND a.status='pending'),fm.id,fm.posted_at
 FROM relationship_operations o JOIN merchant_relationships r ON r.id=o.relationship_id LEFT JOIN financial_movements fm ON fm.source_operation_id=o.id;
CREATE TABLE IF NOT EXISTS financial_requests(
 source text NOT NULL CHECK(source IN ('claim','operation')),id uuid NOT NULL,merchant_id text NOT NULL,contact_id uuid NOT NULL,
 amount numeric(20,4) NOT NULL,currency text NOT NULL,type text NOT NULL,description text,created_at timestamptz NOT NULL,occurred_at timestamptz NOT NULL,
 created_by text NOT NULL,created_by_role text NOT NULL,executed_by text,approval_method text NOT NULL,status text NOT NULL,decision text,amendment_pending boolean NOT NULL,movement_id uuid,approved_at timestamptz,
 PRIMARY KEY(source,id),FOREIGN KEY(merchant_id,contact_id) REFERENCES merchant_contacts(merchant_id,id)
);
CREATE INDEX IF NOT EXISTS financial_requests_merchant_page ON financial_requests(merchant_id,occurred_at DESC,id DESC,source);
CREATE INDEX IF NOT EXISTS financial_requests_contact_page ON financial_requests(contact_id,occurred_at DESC,id DESC,source);
CREATE INDEX IF NOT EXISTS financial_requests_merchant_status_page ON financial_requests(merchant_id,status,created_at DESC,id DESC,source);
CREATE INDEX IF NOT EXISTS financial_requests_contact_status_page ON financial_requests(contact_id,status,created_at DESC,id DESC,source);
CREATE INDEX IF NOT EXISTS merchant_contacts_owner_page ON merchant_contacts(merchant_id,created_at DESC,id DESC);
CREATE INDEX IF NOT EXISTS financial_relationship_contact ON merchant_relationships(merchant_id,contact_id);
CREATE INDEX IF NOT EXISTS financial_verified_customer_contact ON verified_contact_links(customer_id,contact_id);
CREATE TABLE IF NOT EXISTS financial_totals(
 role text NOT NULL,subject text NOT NULL,currency text NOT NULL,
 approved_debts numeric(38,4) NOT NULL DEFAULT 0,approved_payments numeric(38,4) NOT NULL DEFAULT 0,
 pending_debts numeric(38,4) NOT NULL DEFAULT 0,pending_payments numeric(38,4) NOT NULL DEFAULT 0,
 rejected_debts numeric(38,4) NOT NULL DEFAULT 0,rejected_payments numeric(38,4) NOT NULL DEFAULT 0,
 approved_count bigint NOT NULL DEFAULT 0,pending_count bigint NOT NULL DEFAULT 0,rejected_count bigint NOT NULL DEFAULT 0,
 needs_merchant bigint NOT NULL DEFAULT 0,needs_customer bigint NOT NULL DEFAULT 0,
 PRIMARY KEY(role,subject,currency)
);
CREATE TABLE IF NOT EXISTS financial_account_clocks(role text NOT NULL,subject text NOT NULL,version bigint NOT NULL DEFAULT 0,PRIMARY KEY(role,subject));
CREATE TABLE IF NOT EXISTS financial_changes(role text NOT NULL,subject text NOT NULL,version bigint NOT NULL,source text NOT NULL,entity_id text NOT NULL,contact_id uuid,committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(role,subject,version));
-- Transaction-local staging, drained atomically at commit. Sequence allocation
-- happens only after all affected account clocks are locked in canonical order.
-- Thus a later committed cursor cannot skip an earlier uncommitted change.
CREATE TABLE IF NOT EXISTS financial_pending_changes(txid bigint NOT NULL,role text NOT NULL,subject text NOT NULL,source text NOT NULL,entity_id text NOT NULL,contact_id uuid,PRIMARY KEY(txid,role,subject,source,entity_id));
CREATE TABLE IF NOT EXISTS financial_pending_totals(txid bigint NOT NULL,role text NOT NULL,subject text NOT NULL,currency text NOT NULL,status text NOT NULL,type text NOT NULL,amount numeric(38,4) NOT NULL,n bigint NOT NULL,needs_merchant bigint NOT NULL,needs_customer bigint NOT NULL);
CREATE INDEX IF NOT EXISTS financial_pending_totals_tx ON financial_pending_totals(txid);
CREATE OR REPLACE FUNCTION financial_customer_for_contact(cid uuid) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT v.customer_id FROM verified_contact_links v JOIN merchant_contacts c ON c.id=v.contact_id
 JOIN customer_phone_evidence e ON e.proof_reference=v.proof_reference AND e.customer_id=v.customer_id AND e.normalized_phone=c.normalized_phone AND e.revoked_at IS NULL
 WHERE v.contact_id=cid AND NOT EXISTS(SELECT 1 FROM customer_phone_evidence x WHERE x.normalized_phone=c.normalized_phone AND x.revoked_at IS NULL AND x.customer_id<>v.customer_id) LIMIT 1
$$;
CREATE OR REPLACE FUNCTION financial_stage_event(r text,s text,k text,e text,cid uuid) RETURNS void LANGUAGE sql AS $$
 INSERT INTO financial_pending_changes VALUES(txid_current(),r,s,k,e,cid) ON CONFLICT DO NOTHING
$$;
CREATE OR REPLACE FUNCTION financial_refresh_request(k text,uid uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE fresh financial_requests%ROWTYPE;prior financial_requests%ROWTYPE;v record;dest record;sign integer;cust text;
BEGIN
 SELECT * INTO fresh FROM financial_source_rows WHERE source=k AND id=uid;
 IF NOT FOUND THEN RETURN; END IF;
 SELECT * INTO prior FROM financial_requests WHERE source=k AND id=uid FOR UPDATE;
 IF FOUND AND to_jsonb(prior)=to_jsonb(fresh) THEN RETURN; END IF;
 cust:=financial_customer_for_contact(fresh.contact_id);
 FOR sign IN -1..1 BY 2 LOOP
  IF sign=-1 THEN IF prior.id IS NULL THEN CONTINUE; END IF;v:=prior; ELSE v:=fresh; END IF;
  IF v.status='superseded' THEN CONTINUE; END IF;
  FOR dest IN SELECT 'contact'::text AS role,v.contact_id::text AS subject UNION ALL SELECT 'merchant',v.merchant_id UNION ALL SELECT 'customer',cust WHERE cust IS NOT NULL UNION ALL SELECT 'contact_day',v.contact_id::text||':recorded:'||(v.occurred_at AT TIME ZONE 'Asia/Aden')::date::text UNION ALL SELECT 'contact_day',v.contact_id::text||':approved:'||(COALESCE(v.approved_at,v.created_at) AT TIME ZONE 'Asia/Aden')::date::text LOOP
   INSERT INTO financial_pending_totals VALUES(txid_current(),dest.role,dest.subject,v.currency,v.status,v.type,sign*v.amount,sign,
    CASE WHEN v.status='pending' AND (v.amendment_pending OR (v.created_by_role='customer' AND v.decision IS NULL)) THEN sign ELSE 0 END,
    CASE WHEN v.status='pending' AND NOT v.amendment_pending AND v.created_by_role='merchant' AND v.decision IS NULL THEN sign ELSE 0 END);
  END LOOP;
 END LOOP;
 INSERT INTO financial_requests SELECT fresh.* ON CONFLICT(source,id) DO UPDATE SET amount=EXCLUDED.amount,currency=EXCLUDED.currency,type=EXCLUDED.type,description=EXCLUDED.description,status=EXCLUDED.status,decision=EXCLUDED.decision,amendment_pending=EXCLUDED.amendment_pending,movement_id=EXCLUDED.movement_id,approved_at=EXCLUDED.approved_at,approval_method=EXCLUDED.approval_method;
 PERFORM financial_stage_event('merchant',fresh.merchant_id,k,uid::text,fresh.contact_id);
 IF cust IS NOT NULL THEN PERFORM financial_stage_event('customer',cust,k,uid::text,fresh.contact_id); END IF;
END $$;
CREATE OR REPLACE FUNCTION financial_source_changed() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_TABLE_NAME='merchant_claims' THEN PERFORM financial_refresh_request('claim',NEW.id);
 ELSIF TG_TABLE_NAME='relationship_operations' THEN PERFORM financial_refresh_request('operation',NEW.id);
 ELSIF TG_TABLE_NAME='customer_claim_decisions' THEN PERFORM financial_refresh_request('claim',NEW.claim_id);
 ELSIF TG_TABLE_NAME='financial_movements' THEN IF NEW.source_claim_id IS NOT NULL THEN PERFORM financial_refresh_request('claim',NEW.source_claim_id); ELSE PERFORM financial_refresh_request('operation',NEW.source_operation_id); END IF;
 ELSIF TG_TABLE_NAME='financial_amendment_requests' THEN IF NEW.original_claim_id IS NOT NULL THEN PERFORM financial_refresh_request('claim',NEW.original_claim_id); ELSE PERFORM financial_refresh_request('operation',NEW.original_operation_id); END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cycle_claim ON merchant_claims;
CREATE TRIGGER cycle_claim AFTER INSERT OR UPDATE ON merchant_claims FOR EACH ROW EXECUTE FUNCTION financial_source_changed();
DROP TRIGGER IF EXISTS cycle_operation ON relationship_operations;
CREATE TRIGGER cycle_operation AFTER INSERT OR UPDATE ON relationship_operations FOR EACH ROW EXECUTE FUNCTION financial_source_changed();
DROP TRIGGER IF EXISTS cycle_decision ON customer_claim_decisions;
CREATE TRIGGER cycle_decision AFTER INSERT OR UPDATE ON customer_claim_decisions FOR EACH ROW EXECUTE FUNCTION financial_source_changed();
DROP TRIGGER IF EXISTS cycle_movement ON financial_movements;
CREATE TRIGGER cycle_movement AFTER INSERT ON financial_movements FOR EACH ROW EXECUTE FUNCTION financial_source_changed();
DROP TRIGGER IF EXISTS cycle_amendment ON financial_amendment_requests;
CREATE TRIGGER cycle_amendment AFTER INSERT OR UPDATE ON financial_amendment_requests FOR EACH ROW EXECUTE FUNCTION financial_source_changed();
CREATE OR REPLACE FUNCTION financial_metadata_changed() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE cid uuid;mid text;cust text;oldcust text;record_id text;v record;
BEGIN
 IF TG_TABLE_NAME='merchant_contacts' THEN cid:=NEW.id;mid:=NEW.merchant_id;record_id:=cid::text;
 ELSIF TG_TABLE_NAME='merchant_relationships' THEN cid:=NEW.contact_id;mid:=NEW.merchant_id;record_id:=NEW.id::text;
 ELSIF TG_TABLE_NAME='verified_contact_links' THEN cid:=COALESCE(NEW.contact_id,OLD.contact_id);mid:=COALESCE(NEW.merchant_id,OLD.merchant_id);record_id:=cid::text;
  IF TG_OP<>'INSERT' THEN oldcust:=OLD.customer_id; END IF;
 END IF;
 cust:=financial_customer_for_contact(cid);
 PERFORM financial_stage_event('merchant',mid,'contact',cid::text,cid);
 IF cust IS NOT NULL THEN
  PERFORM financial_stage_event('customer',cust,'contact',cid::text,cid);
  IF TG_TABLE_NAME='verified_contact_links' THEN PERFORM financial_stage_event('customer',cust,'rebuild_totals',cust,cid); END IF;
 END IF;
 IF oldcust IS NOT NULL AND oldcust IS DISTINCT FROM cust THEN PERFORM financial_stage_event('customer',oldcust,'rebuild_totals',oldcust,cid);PERFORM financial_stage_event('customer',oldcust,'contact',cid::text,cid); END IF;
 RETURN COALESCE(NEW,OLD);
END $$;
DROP TRIGGER IF EXISTS cycle_contact ON merchant_contacts;
CREATE TRIGGER cycle_contact AFTER INSERT OR UPDATE ON merchant_contacts FOR EACH ROW EXECUTE FUNCTION financial_metadata_changed();
DROP TRIGGER IF EXISTS cycle_relationship ON merchant_relationships;
CREATE TRIGGER cycle_relationship AFTER INSERT OR UPDATE ON merchant_relationships FOR EACH ROW EXECUTE FUNCTION financial_metadata_changed();
DROP TRIGGER IF EXISTS cycle_link ON verified_contact_links;
CREATE TRIGGER cycle_link AFTER INSERT OR UPDATE OR DELETE ON verified_contact_links FOR EACH ROW EXECUTE FUNCTION financial_metadata_changed();
CREATE OR REPLACE FUNCTION financial_evidence_changed() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v record;
BEGIN
 FOR v IN SELECT DISTINCT c.id,c.merchant_id,l.customer_id FROM merchant_contacts c JOIN verified_contact_links l ON l.contact_id=c.id WHERE c.normalized_phone=COALESCE(NEW.normalized_phone,OLD.normalized_phone) LOOP
  PERFORM financial_stage_event('merchant',v.merchant_id,'contact',v.id::text,v.id);
  PERFORM financial_stage_event('customer',v.customer_id,'contact',v.id::text,v.id);
  PERFORM financial_stage_event('customer',v.customer_id,'rebuild_totals',v.customer_id,v.id);
 END LOOP;RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cycle_evidence ON customer_phone_evidence;
CREATE TRIGGER cycle_evidence AFTER INSERT OR UPDATE ON customer_phone_evidence FOR EACH ROW EXECUTE FUNCTION financial_evidence_changed();
-- Aggregate helper shared by initial backfill and commit-time delta application.
CREATE OR REPLACE VIEW financial_pending_sums AS
 SELECT txid,role,subject,currency,
 COALESCE(sum(amount) FILTER(WHERE status='approved' AND type='debt'),0) AS approved_debts,COALESCE(sum(amount) FILTER(WHERE status='approved' AND type='payment'),0) AS approved_payments,
 COALESCE(sum(amount) FILTER(WHERE status='pending' AND type='debt'),0) AS pending_debts,COALESCE(sum(amount) FILTER(WHERE status='pending' AND type='payment'),0) AS pending_payments,
 COALESCE(sum(amount) FILTER(WHERE status='rejected' AND type='debt'),0) AS rejected_debts,COALESCE(sum(amount) FILTER(WHERE status='rejected' AND type='payment'),0) AS rejected_payments,
 COALESCE(sum(n) FILTER(WHERE status='approved'),0)::bigint AS approved_count,COALESCE(sum(n) FILTER(WHERE status='pending'),0)::bigint AS pending_count,COALESCE(sum(n) FILTER(WHERE status='rejected'),0)::bigint AS rejected_count,sum(needs_merchant)::bigint AS needs_merchant,sum(needs_customer)::bigint AS needs_customer
 FROM financial_pending_totals GROUP BY txid,role,subject,currency;
CREATE OR REPLACE FUNCTION financial_flush_changes() RETURNS void LANGUAGE plpgsql AS $$
DECLARE v record;clock_value bigint;own_tx bigint:=txid_current();
BEGIN
 IF NOT EXISTS(SELECT 1 FROM financial_pending_changes WHERE txid=own_tx) THEN RETURN; END IF;
 -- Lock every affected aggregate key before changing any aggregate. This also
 -- covers all currencies of customer rebuilds, preventing cross-batch lock cycles.
 FOR v IN SELECT role,subject,currency FROM (
  SELECT DISTINCT role,subject,currency FROM financial_pending_totals WHERE txid=own_tx
  UNION SELECT 'customer',p.subject,u.currency FROM financial_pending_changes p CROSS JOIN(VALUES('YER'),('SAR'),('USD'))u(currency) WHERE p.txid=own_tx AND p.source='rebuild_totals'
 ) keys ORDER BY CASE role WHEN 'contact' THEN 1 WHEN 'contact_day' THEN 2 WHEN 'merchant' THEN 3 ELSE 4 END,role,subject,currency LOOP
  INSERT INTO financial_totals(role,subject,currency) VALUES(v.role,v.subject,v.currency) ON CONFLICT DO NOTHING;
  PERFORM 1 FROM financial_totals WHERE role=v.role AND subject=v.subject AND currency=v.currency FOR UPDATE;
 END LOOP;

 FOR v IN SELECT * FROM financial_pending_sums WHERE txid=own_tx ORDER BY CASE role WHEN 'contact' THEN 1 WHEN 'contact_day' THEN 2 WHEN 'merchant' THEN 3 ELSE 4 END,role,subject,currency LOOP
  INSERT INTO financial_totals VALUES(v.role,v.subject,v.currency,v.approved_debts,v.approved_payments,v.pending_debts,v.pending_payments,v.rejected_debts,v.rejected_payments,v.approved_count,v.pending_count,v.rejected_count,v.needs_merchant,v.needs_customer)
  ON CONFLICT(role,subject,currency) DO UPDATE SET approved_debts=financial_totals.approved_debts+EXCLUDED.approved_debts,approved_payments=financial_totals.approved_payments+EXCLUDED.approved_payments,pending_debts=financial_totals.pending_debts+EXCLUDED.pending_debts,pending_payments=financial_totals.pending_payments+EXCLUDED.pending_payments,rejected_debts=financial_totals.rejected_debts+EXCLUDED.rejected_debts,rejected_payments=financial_totals.rejected_payments+EXCLUDED.rejected_payments,approved_count=financial_totals.approved_count+EXCLUDED.approved_count,pending_count=financial_totals.pending_count+EXCLUDED.pending_count,rejected_count=financial_totals.rejected_count+EXCLUDED.rejected_count,needs_merchant=financial_totals.needs_merchant+EXCLUDED.needs_merchant,needs_customer=financial_totals.needs_customer+EXCLUDED.needs_customer;
 END LOOP;
 FOR v IN SELECT DISTINCT subject FROM financial_pending_changes WHERE txid=own_tx AND role='customer' AND source='rebuild_totals' ORDER BY subject LOOP
  -- Membership/phone changes are rare: rebuild from per-contact totals, never
  -- from the complete financial ledger. Normal financial writes use deltas.
  DELETE FROM financial_totals WHERE role='customer' AND subject=v.subject;
  INSERT INTO financial_totals SELECT 'customer',v.subject,t.currency,sum(t.approved_debts),sum(t.approved_payments),sum(t.pending_debts),sum(t.pending_payments),sum(t.rejected_debts),sum(t.rejected_payments),sum(t.approved_count),sum(t.pending_count),sum(t.rejected_count),sum(t.needs_merchant),sum(t.needs_customer)
  FROM financial_totals t JOIN verified_contact_links l ON t.role='contact' AND t.subject=l.contact_id::text WHERE l.customer_id=v.subject AND financial_customer_for_contact(l.contact_id)=v.subject GROUP BY t.currency;
 END LOOP;
 FOR v IN SELECT * FROM financial_pending_changes WHERE txid=own_tx ORDER BY role,subject,source,entity_id LOOP
  INSERT INTO financial_account_clocks VALUES(v.role,v.subject,0) ON CONFLICT DO NOTHING;
  UPDATE financial_account_clocks SET version=version+1 WHERE role=v.role AND subject=v.subject RETURNING version INTO clock_value;
  INSERT INTO financial_changes VALUES(v.role,v.subject,clock_value,v.source,v.entity_id,v.contact_id,clock_timestamp());
  PERFORM pg_notify('financial_commits',v.role||':'||v.subject);
 END LOOP;
 DELETE FROM financial_pending_totals WHERE txid=own_tx;
 DELETE FROM financial_pending_changes WHERE txid=own_tx;
END $$;
CREATE OR REPLACE FUNCTION financial_deferred_flush() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM financial_flush_changes();RETURN NULL;END $$;
DROP TRIGGER IF EXISTS financial_commit_flush ON financial_pending_changes;
CREATE CONSTRAINT TRIGGER financial_commit_flush AFTER INSERT ON financial_pending_changes DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION financial_deferred_flush();
-- Consistent rebuild, preserving all canonical sources and money.
TRUNCATE financial_requests,financial_totals;
INSERT INTO financial_requests SELECT * FROM financial_source_rows;
WITH owners AS MATERIALIZED(SELECT c.id,c.merchant_id,financial_customer_for_contact(c.id) AS customer_id FROM merchant_contacts c), expanded AS(
 SELECT dest.role,dest.subject,f.* FROM financial_requests f JOIN owners o ON o.id=f.contact_id
 CROSS JOIN LATERAL(SELECT 'contact'::text AS role,f.contact_id::text AS subject UNION ALL SELECT 'merchant',f.merchant_id UNION ALL SELECT 'customer',o.customer_id WHERE o.customer_id IS NOT NULL UNION ALL SELECT 'contact_day',f.contact_id::text||':recorded:'||(f.occurred_at AT TIME ZONE 'Asia/Aden')::date::text UNION ALL SELECT 'contact_day',f.contact_id::text||':approved:'||(COALESCE(f.approved_at,f.created_at) AT TIME ZONE 'Asia/Aden')::date::text) dest WHERE f.status<>'superseded'
)
INSERT INTO financial_totals SELECT role,subject,currency,
 COALESCE(sum(amount) FILTER(WHERE status='approved' AND type='debt'),0),COALESCE(sum(amount) FILTER(WHERE status='approved' AND type='payment'),0),COALESCE(sum(amount) FILTER(WHERE status='pending' AND type='debt'),0),COALESCE(sum(amount) FILTER(WHERE status='pending' AND type='payment'),0),COALESCE(sum(amount) FILTER(WHERE status='rejected' AND type='debt'),0),COALESCE(sum(amount) FILTER(WHERE status='rejected' AND type='payment'),0),count(*) FILTER(WHERE status='approved'),count(*) FILTER(WHERE status='pending'),count(*) FILTER(WHERE status='rejected'),count(*) FILTER(WHERE status='pending' AND (amendment_pending OR (created_by_role='customer' AND decision IS NULL))),count(*) FILTER(WHERE status='pending' AND NOT amendment_pending AND created_by_role='merchant' AND decision IS NULL)
 FROM expanded GROUP BY role,subject,currency;
CREATE INDEX IF NOT EXISTS financial_requests_recorded_period ON financial_requests(contact_id,currency,occurred_at DESC,id DESC,source);
CREATE INDEX IF NOT EXISTS financial_requests_approved_period ON financial_requests(contact_id,currency,approved_at DESC,id DESC,source) WHERE status='approved';
CREATE INDEX IF NOT EXISTS financial_requests_merchant_incoming ON financial_requests(merchant_id,created_at DESC,id DESC,source) WHERE status='pending' AND (amendment_pending OR (created_by_role='customer' AND decision IS NULL));
CREATE INDEX IF NOT EXISTS financial_requests_contact_incoming ON financial_requests(contact_id,created_at DESC,id DESC,source) WHERE status='pending' AND NOT amendment_pending AND created_by_role='merchant' AND decision IS NULL;
CREATE INDEX IF NOT EXISTS financial_requests_merchant_waiting ON financial_requests(merchant_id,created_at DESC,id DESC,source) WHERE status='pending' AND NOT amendment_pending AND created_by_role='merchant';
CREATE INDEX IF NOT EXISTS financial_requests_contact_waiting ON financial_requests(contact_id,created_at DESC,id DESC,source) WHERE status='pending' AND (amendment_pending OR created_by_role='customer');

CREATE INDEX IF NOT EXISTS financial_requests_merchant_recorded_period ON financial_requests(merchant_id,currency,occurred_at DESC,id DESC,source);
COMMIT;
