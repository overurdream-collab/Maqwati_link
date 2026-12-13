import assert from 'node:assert/strict';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {performance} from 'node:perf_hooks';
import {Client} from 'pg';
import {isolatedMigrations} from './isolated-migrations.mjs';

const customers = Number(process.env.FIN_SCALE_CUSTOMERS ?? 100000);
assert(Number.isInteger(customers) && customers >= 100 && customers <= 100000 && customers % 100 === 0);
const url = new URL(process.env.FIN_SCALE_DATABASE_URL);
assert.equal(url.hostname, '127.0.0.1');
assert.equal(url.pathname, '/maqwati_scale');
const db = new Client({connectionString:url.href});
const start = performance.now();
const report = {status:'failed', customers, target_operations:customers * 8, expected_merchants:100,
  provenance:'Synthetic SQL batches on PostgreSQL; all production constraints and triggers enabled. Not an HTTP load test.'};
const evidence = new URL('../../.audit/financial-cycle/', import.meta.url);
mkdirSync(evidence, {recursive:true});
const q = (sql, args) => db.query(sql,args);
try {
  await db.connect();
  assert.equal((await q("SELECT to_regclass('public.merchant_profiles') AS t")).rows[0].t,null,'Require a fresh isolated database');
  report.postgres = (await q('SHOW server_version')).rows[0].server_version;
  for (const file of isolatedMigrations.finance) await q(readFileSync(new URL('../sql/'+file,import.meta.url),'utf8'));
  await q(`CREATE TEMP TABLE scale_customers AS
    SELECT i, 'customer-scale-'||i AS customer_id, 'merchant-scale-'||(1+(i-1)%100) AS merchant_id,
      md5('contact-'||i)::uuid AS contact_id, md5('relationship-'||i)::uuid AS rel,
      '+199900' || lpad(i::text, 6, '0') AS phone FROM generate_series(1,$1::int) i`,[customers]);
  await q(`CREATE UNIQUE INDEX ON scale_customers(i);
    ANALYZE scale_customers;
    INSERT INTO merchant_profiles(merchant_id,verified_display_name)
      SELECT DISTINCT merchant_id,'Synthetic merchant' FROM scale_customers`);
  for (let offset=0; offset<customers; offset+=500) {
    await q('BEGIN');
    await q(`INSERT INTO merchant_contacts(id,merchant_id,display_name,normalized_phone)
      SELECT contact_id,merchant_id,'Synthetic customer',phone FROM scale_customers WHERE i>$1 AND i<=$2`,[offset,offset+500]);
    await q(`INSERT INTO customer_phone_evidence(id,customer_id,normalized_phone,proof_reference)
      SELECT md5('proof-'||i)::uuid,customer_id,phone,'proof-'||i FROM scale_customers WHERE i>$1 AND i<=$2`,[offset,offset+500]);
    await q(`INSERT INTO merchant_relationships(id,merchant_id,customer_id,contact_id,status,decided_at)
      SELECT rel,merchant_id,customer_id,contact_id,'approved',now() FROM scale_customers WHERE i>$1 AND i<=$2`,[offset,offset+500]);
    await q(`INSERT INTO verified_contact_links(merchant_id,contact_id,customer_id,proof_reference)
      SELECT merchant_id,contact_id,customer_id,'proof-'||i FROM scale_customers WHERE i>$1 AND i<=$2`,[offset,offset+500]);
    await q('COMMIT');
    await q('BEGIN');
    await q(`INSERT INTO relationship_operations(id,relationship_id,merchant_id,customer_id,created_by,created_by_role,
        operation_type,amount,currency,occurred_at,created_at,status,decided_at,decided_by,approval_method,idempotency_key,request_digest)
      SELECT md5('op-'||i||'-'||k)::uuid,rel,merchant_id,customer_id,
        CASE WHEN k IN (4,6,7) THEN customer_id ELSE merchant_id END,
        CASE WHEN k IN (4,6,7) THEN 'customer' ELSE 'merchant' END,
        CASE WHEN k IN (2,4,6,7) THEN 'payment' ELSE 'debt' END,
        CASE k WHEN 1 THEN i + 0.0001 WHEN 2 THEN 0.0002 WHEN 3 THEN 2.3456 WHEN 4 THEN 0.1234 WHEN 5 THEN 7.2468 WHEN 6 THEN 1.1111 WHEN 7 THEN 1.2300 ELSE 3.0001 END,
        CASE WHEN k<=2 THEN 'YER' WHEN k<=4 THEN 'SAR' ELSE 'USD' END,
        TIMESTAMPTZ '2025-02-01 00:00:00Z', TIMESTAMPTZ '2025-02-01 00:00:00Z',
        CASE WHEN k<=6 THEN 'approved' WHEN k=7 THEN 'pending' ELSE 'rejected' END,
        CASE WHEN k<>7 THEN TIMESTAMPTZ '2025-02-02 00:00:00Z' END,
        CASE WHEN k IN (2,4,6) THEN merchant_id WHEN k<>7 THEN customer_id END,
        CASE WHEN k=2 THEN 'merchant_receipt' ELSE 'manual' END,'scale-'||i||'-'||k,repeat('a',64)
      FROM scale_customers CROSS JOIN generate_series(1,8) k WHERE i>$1 AND i<=$2`,[offset,offset+500]);
    await q("SET LOCAL maqwati.executor = 'synthetic-history-loader'");
    await q(`INSERT INTO financial_movements(id,source_operation_id,relationship_id,merchant_id,customer_id,amount,currency,type,posted_at,executed_by,posted_by)
      SELECT md5('movement-'||i||'-'||k)::uuid,o.id,rel,o.merchant_id,o.customer_id,o.amount,o.currency,o.operation_type,o.decided_at,o.executed_by,o.decided_by
      FROM scale_customers CROSS JOIN generate_series(1,6) AS slot(k), relationship_operations o
      WHERE o.id=md5('op-'||i||'-'||k)::uuid AND i>$1 AND i<=$2`,[offset,offset+500]);
    await q('COMMIT');
    if ((offset+500)%10000===0) console.log('Reconciliable synthetic customers committed:',offset+500);
  }
  const size=(await q(`SELECT
      (SELECT count(*)::int FROM merchant_relationships WHERE status='approved') AS customers,
      (SELECT count(DISTINCT customer_id)::int FROM merchant_relationships) AS distinct_customers,
      (SELECT count(*)::int FROM merchant_profiles) AS merchants,
      (SELECT count(*)::int FROM relationship_operations) AS operations,
      (SELECT count(*)::int FROM financial_requests) AS projected_requests,
      (SELECT count(*)::int FROM financial_movements) AS posted,
      (SELECT count(DISTINCT source_operation_id)::int FROM financial_movements) AS unique_sources`)).rows[0];
  report.counts=size;
  assert.deepEqual(size,{customers,distinct_customers:customers,merchants:100,operations:customers*8,
    projected_requests:customers*8,posted:customers*6,unique_sources:customers*6});
  const invalid=(await q(`SELECT count(*)::int AS n FROM relationship_operations o
    LEFT JOIN financial_movements f ON f.source_operation_id=o.id
    LEFT JOIN financial_requests p ON p.source='operation' AND p.id=o.id
    JOIN merchant_relationships r ON r.id=o.relationship_id
    WHERE (f.id IS NOT NULL) IS DISTINCT FROM (o.status='approved')
      OR p.status IS DISTINCT FROM o.status OR p.movement_id IS DISTINCT FROM f.id
      OR ROW(p.amount,p.currency,p.type,p.merchant_id,p.contact_id) IS DISTINCT FROM ROW(o.amount,o.currency,o.operation_type,o.merchant_id,r.contact_id)
      OR (f.id IS NOT NULL AND ROW(f.amount,f.currency,f.type,f.merchant_id,f.customer_id,f.relationship_id,f.executed_by,f.posted_by)
        IS DISTINCT FROM ROW(o.amount,o.currency,o.operation_type,o.merchant_id,o.customer_id,o.relationship_id,o.created_by,'synthetic-history-loader'))`)).rows[0].n;
  report.invalid_postings_or_projections=invalid;
  assert.equal(invalid,0);
  // Fixture oracle: prescribed values, not a sum over ledger or projections.
  await q(`CREATE TEMP TABLE expected AS
    WITH lines AS (
      SELECT roles.role,roles.subject,v.* FROM scale_customers c
      CROSS JOIN LATERAL (VALUES ('merchant',c.merchant_id),('customer',c.customer_id),('contact',c.contact_id::text)) roles(role,subject)
      CROSS JOIN LATERAL (VALUES
        ('YER', c.i+0.0001,0.0002,0,0,0,0,2,0,0,0,0),
        ('SAR', 2.3456,0.1234,0,0,0,0,2,0,0,0,0),
        ('USD', 7.2468,1.1111,0,1.2300,3.0001,0,2,1,1,1,0)
      ) v(currency,ad,ap,pd,pp,rd,rp,ac,pc,rc,nm,nc)
    )
    SELECT role,subject,currency,sum(ad) ad,sum(ap) ap,sum(pd) pd,sum(pp) pp,sum(rd) rd,sum(rp) rp,
      sum(ac) ac,sum(pc) pc,sum(rc) rc,sum(nm) nm,sum(nc) nc FROM lines GROUP BY role,subject,currency`);
  const reconciliation=(await q(`SELECT COALESCE(e.role,f.role) AS role,count(*)::int AS checked,
      count(*) FILTER (WHERE e.role IS NULL OR f.role IS NULL OR
        ROW(e.ad,e.ap,e.pd,e.pp,e.rd,e.rp,e.ac,e.pc,e.rc,e.nm,e.nc)
        IS DISTINCT FROM ROW(f.approved_debts,f.approved_payments,f.pending_debts,f.pending_payments,
          f.rejected_debts,f.rejected_payments,f.approved_count,f.pending_count,f.rejected_count,f.needs_merchant,f.needs_customer))::int AS mismatches
    FROM expected e FULL JOIN (SELECT * FROM financial_totals WHERE role IN ('merchant','customer','contact')) f USING(role,subject,currency)
    GROUP BY 1 ORDER BY 1`)).rows;
  report.reconciliation=reconciliation;
  assert.deepEqual(reconciliation,[{role:'contact',checked:customers*3,mismatches:0},
    {role:'customer',checked:customers*3,mismatches:0},{role:'merchant',checked:300,mismatches:0}]);
  report.currencies=(await q(`SELECT currency,sum(approved_debts)::text AS approved_debts,sum(approved_payments)::text AS approved_payments,sum(approved_debts-approved_payments)::text AS approved_balance
    FROM financial_totals WHERE role='merchant' GROUP BY currency ORDER BY currency`)).rows;
  report.status='passed';
} catch(error) {
  report.error_code=error.code ?? error.name;
  throw error;
} finally {
  report.elapsed_seconds=(performance.now()-start)/1000;
  writeFileSync(new URL('many-accounts.json',evidence),JSON.stringify(report,null,2)+'\n');
  console.log(JSON.stringify(report,null,2));
  await db.end();
}
