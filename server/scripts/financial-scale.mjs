import {spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync,mkdirSync,readdirSync} from 'node:fs';
import {randomBytes,randomUUID,generateKeyPairSync,createSign,createHash} from 'node:crypto';
import {performance} from 'node:perf_hooks';
import {availableParallelism} from 'node:os';
import assert from 'node:assert/strict';
import {Pool} from 'pg';
import {isolatedMigrations} from './isolated-migrations.mjs';
import {Fin08Store} from '../src/store.mjs';
import {createApi} from '../src/http.mjs';
import {createVerifier} from '../src/auth.mjs';
const count=Number(process.env.FINANCIAL_SCALE_ROWS??2000000);
if(!Number.isSafeInteger(count)||count<1000||count>3000000)throw new Error('Synthetic row count must be 1000..3000000');
const container='maqwati-financial-scale-'+randomUUID().slice(0,8),password=randomBytes(24).toString('base64url');
const output=new URL('../../.audit/financial-cycle/',import.meta.url);mkdirSync(output,{recursive:true});
function docker(...args){const r=spawnSync('docker',args,{encoding:'utf8',maxBuffer:1000000});if(r.status!==0)throw new Error('Isolated scale container operation failed: '+r.stderr);return r.stdout;}
const samples={};function measure(name,ms){(samples[name]??=[]).push(ms);}
function distribution(values){const sorted=[...values].sort((a,b)=>a-b);return {samples:sorted.length,p50_ms:sorted[Math.floor((sorted.length-1)*.5)],p95_ms:sorted[Math.floor((sorted.length-1)*.95)],p99_ms:sorted[Math.floor((sorted.length-1)*.99)],max_ms:sorted.at(-1)};}
let started=false,pool,store,api,runtimePool,connectionFailed=false;
function observePool(value){value.on('error',()=>{connectionFailed=true;});value.on('connect',client=>client.on('error',()=>{connectionFailed=true;}));return value;}
const sourceHash=createHash('sha256');
for(const folder of ['src','sql']){const directory=new URL('../'+folder+'/',import.meta.url);for(const name of readdirSync(directory,{recursive:true}).filter(n=>/\.(mjs|sql)$/.test(n)).sort()){sourceHash.update(folder+'/'+name+'\0');sourceHash.update(readFileSync(new URL(name,directory)));}}
const report={runtime_source_sha256:sourceHash.digest('hex'),environment:{node:process.version,available_parallelism:availableParallelism(),network:'local loopback, shared Cloud host'},created_at:new Date().toISOString(),fixture_approved_movements:count,storage:'Disposable PostgreSQL 16 on a 6 GiB tmpfs data directory with WAL on a disposable disk volume; fsync enabled. Mixed synthetic test storage, not a production disk benchmark.',setup:'Bulk synthetic history import is separate from the subsequently authenticated HTTP load. No live data, bank or SMS.',results:{}};
try{
 docker('run','-d','--name',container,'--tmpfs','/var/lib/postgresql/data:rw,nosuid,size=6442450944','--mount','type=volume,target=/var/lib/postgresql/wal','-e','POSTGRES_INITDB_WALDIR=/var/lib/postgresql/wal','--shm-size=256m','-e',`POSTGRES_PASSWORD=${password}`,'-p','127.0.0.1::5432','postgres:16-alpine','-c','shared_buffers=128MB','-c','work_mem=16MB','-c','max_wal_size=256MB','-c','min_wal_size=64MB');started=true;
 for(let i=0;i<90;i++){if(spawnSync('docker',['exec',container,'pg_isready','-h','127.0.0.1','-U','postgres'],{stdio:'ignore'}).status===0)break;await new Promise(r=>setTimeout(r,300));}
 const port=docker('port',container,'5432/tcp').trim().split(':').at(-1);if(!/^\d+$/.test(port))throw new Error('Invalid isolated port');
 pool=observePool(new Pool({connectionString:`postgres://postgres:${password}@127.0.0.1:${port}/postgres`,max:4}));
 for(const file of isolatedMigrations.finance)await pool.query(readFileSync(new URL('../sql/'+file,import.meta.url),'utf8'));
 const fixtureStore=new Fin08Store(pool,{cursorSecret:randomBytes(32).toString('hex')}),identity={id:'scale-isolated-identity',role:'identity_service'};
 const merchant={id:randomUUID(),role:'merchant'},customer={id:randomUUID(),role:'customer'};
 await fixtureStore.onboardMerchant(identity,{merchant_id:merchant.id,verified_display_name:'تاجر تحميل اصطناعي'});
 const contact=await fixtureStore.createContact(merchant,{name:'عميل تحميل اصطناعي',phone:'+967739888001'});
 await fixtureStore.verifyPhone(identity,{customer_id:customer.id,phone:contact.phone,proof_reference:randomUUID()});
 const rel=(await pool.query('SELECT id FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[merchant.id,customer.id])).rows[0].id;
 await fixtureStore.decideRelationship(customer,rel,{decision:'accept'});
 const seed=await pool.connect();
 const seedStarted=performance.now();
 try{
  // Only this private fixture-owner connection can bypass triggers for bulk
  // import. API credentials below are non-owner, non-superuser and cannot.
  await seed.query('SET session_replication_role=replica');
  await seed.query(`INSERT INTO relationship_operations(id,relationship_id,merchant_id,customer_id,created_by,created_by_role,operation_type,amount,currency,occurred_at,created_at,status,decided_at,decided_by,idempotency_key,request_digest,executed_by,decision_executed_by)
   SELECT overlay(overlay(md5('cycle-scale-op-'||g) placing '4' from 13 for 1) placing '8' from 17 for 1)::uuid,$1,$2,$3,CASE WHEN g%2=0 THEN $2 ELSE $3 END,CASE WHEN g%2=0 THEN 'merchant' ELSE 'customer' END,CASE WHEN g%2=0 THEN 'debt' ELSE 'payment' END,10+(g%991+1)::numeric/10000,(ARRAY['YER','SAR','USD'])[g%3+1],t,t,'approved',t+interval '1 hour',CASE WHEN g%2=0 THEN $3 ELSE $2 END,'scale-history-'||g,repeat('a',64),CASE WHEN g%2=0 THEN $2 ELSE $3 END,CASE WHEN g%2=0 THEN $3 ELSE $2 END
   FROM generate_series(1,$4::integer)g CROSS JOIN LATERAL(SELECT timestamptz '2025-01-01 00:00:00+00'+g*interval '1 second' AS t)s`,[rel,merchant.id,customer.id,count]);
  console.log('Imported authoritative synthetic source history:',count);
  await seed.query(`INSERT INTO financial_movements(id,source_operation_id,relationship_id,merchant_id,customer_id,amount,currency,type,posted_at,executed_by,posted_by)
   SELECT overlay(overlay(md5('cycle-scale-movement-'||g) placing '4' from 13 for 1) placing '8' from 17 for 1)::uuid,o.id,o.relationship_id,o.merchant_id,o.customer_id,o.amount,o.currency,o.operation_type,o.decided_at,o.executed_by,o.decided_by FROM generate_series(1,$1::integer)g JOIN relationship_operations o ON o.id=overlay(overlay(md5('cycle-scale-op-'||g) placing '4' from 13 for 1) placing '8' from 17 for 1)::uuid`,[count]);
  await seed.query('INSERT INTO financial_requests SELECT * FROM financial_source_rows');
 }finally{await seed.query('SET session_replication_role=origin');seed.release();}
 // Independently validate every imported row against its bilateral source.
 const validation=await pool.connect();let integrity;
 try{
  // A verification plan with bounded memory: use the production unique index
  // for duplicate detection and indexed source lookups, rather than spilling
  // a multi-million-row COUNT(DISTINCT)/parallel hash join beside the fixture.
  await validation.query('SET enable_hashjoin=off;SET enable_mergejoin=off;SET enable_hashagg=off');
  integrity=(await validation.query(`SELECT count(*)::text AS rows,count(*) FILTER(WHERE o.id IS NULL OR o.status<>'approved' OR o.decided_by=o.created_by OR ROW(f.merchant_id,f.customer_id,f.relationship_id,f.amount,f.currency,f.type) IS DISTINCT FROM ROW(o.merchant_id,o.customer_id,o.relationship_id,o.amount,o.currency,o.operation_type))::text AS invalid FROM financial_movements f LEFT JOIN relationship_operations o ON o.id=f.source_operation_id`)).rows[0];
  integrity.distinct_sources=(await validation.query('SELECT count(*)::text AS n FROM(SELECT source_operation_id FROM financial_movements GROUP BY source_operation_id)x')).rows[0].n;
 }finally{await validation.query('RESET enable_hashjoin;RESET enable_mergejoin;RESET enable_hashagg');validation.release();}

 assert.equal(integrity.rows,String(count));assert.equal(integrity.distinct_sources,String(count));assert.equal(integrity.invalid,'0');
 // Reuse the same reviewed bulk aggregation as the migration, without touching
 // sources, money or approvals. No per-row staging table for millions of rows.
 const migration=readFileSync(new URL('../sql/019_financial_cycle.sql',import.meta.url),'utf8');
 const rebuild=migration.slice(migration.indexOf('WITH owners AS MATERIALIZED'),migration.indexOf('CREATE INDEX IF NOT EXISTS financial_requests_recorded_period'));
 await pool.query('TRUNCATE financial_totals');await pool.query(rebuild);await pool.query('ANALYZE');
 report.setup_ms=performance.now()-seedStarted;report.initial_integrity=integrity;
 const oracle=(await pool.query(`SELECT currency,sum(amount) FILTER(WHERE type='debt')::text AS debts,sum(amount) FILTER(WHERE type='payment')::text AS payments,sum(CASE WHEN type='debt' THEN amount ELSE -amount END)::text AS balance FROM financial_movements GROUP BY currency ORDER BY currency`)).rows;
 report.initial_oracle=oracle;
 const runtimePassword=randomBytes(24).toString('hex');
 await pool.query(`CREATE ROLE cycle_runtime LOGIN PASSWORD '${runtimePassword}' NOSUPERUSER NOCREATEDB NOCREATEROLE`);
 await pool.query('GRANT USAGE ON SCHEMA public TO cycle_runtime;GRANT SELECT,INSERT,UPDATE ON ALL TABLES IN SCHEMA public TO cycle_runtime;GRANT DELETE ON financial_pending_changes,financial_pending_totals,financial_totals TO cycle_runtime');
 runtimePool=observePool(new Pool({connectionString:`postgres://cycle_runtime:${runtimePassword}@127.0.0.1:${port}/postgres`,max:20}));
 store=new Fin08Store(runtimePool,{cursorSecret:randomBytes(32).toString('hex')});
 const pair=generateKeyPairSync('rsa',{modulusLength:2048}),issuer='isolated-financial-scale',audience='isolated-financial-cycle';
 function token(actor){const now=Math.floor(Date.now()/1000),head=Buffer.from(JSON.stringify({alg:'RS256',typ:'JWT'})).toString('base64url'),body=Buffer.from(JSON.stringify({sub:actor.id,role:actor.role,iat:now,exp:now+3600,iss:issuer,aud:audience,sid:randomUUID()})).toString('base64url'),raw=head+'.'+body;return raw+'.'+createSign('RSA-SHA256').update(raw).end().sign(pair.privateKey).toString('base64url');}
 const tokens={merchant:token(merchant),customer:token(customer)};
 api=createApi({store,verify:createVerifier({publicKey:pair.publicKey,issuer,audience})});await new Promise(r=>api.listen(0,'127.0.0.1',r));const base=`http://127.0.0.1:${api.address().port}`;
 async function request(actor,path,{body,key,name}={}){const at=performance.now();const res=await fetch(base+path,{method:body?'POST':'GET',headers:{authorization:'Bearer '+tokens[actor],...(body?{'content-type':'application/json'}:{}),...(key?{'idempotency-key':key}:{})},...(body?{body:JSON.stringify(body)}:{})});const value=await res.json();if(name)measure(name,performance.now()-at);assert.ok(res.ok,JSON.stringify({status:res.status,value}));return value;}
 const verify=async()=>{const a=await request('merchant','/v1/financial/snapshot'),b=await request('customer','/v1/financial/snapshot');assert.deepEqual(a.currencies,b.currencies);for(const row of oracle)assert.equal(a.currencies.find(c=>c.currency===row.currency).balance,row.balance);return a;};
 const snapshot=await verify();assert.equal(snapshot.records.items.length,50);
 for(let i=0;i<60;i++){
  await request(i%2?'merchant':'customer',`/v1/relationships/${rel}/balances`,{name:'approved_balances'});
  await request(i%2?'merchant':'customer','/v1/financial/records?limit=50',{name:'records_first_50'});
  await request(i%2?'merchant':'customer','/v1/financial/queue?limit=5&bucket=needs_action',{name:'home_queue_first_5'});
 }
 for(let i=0;i<20;i++)await request(i%2?'merchant':'customer','/v1/financial/records?limit=50&totals=1&from=2025-01-01&to=2025-01-31',{name:'original_date_records_and_full_period_totals'});
 let cursor=null;const seen=new Set();for(let i=0;i<20;i++){const data=await request('merchant','/v1/financial/records?limit=100'+(cursor?'&cursor='+encodeURIComponent(cursor):''),{name:'records_keyset_page_100'});for(const row of data.items){assert.ok(!seen.has(row.id));seen.add(row.id);}cursor=data.next_cursor;}
 const mutationStarted=performance.now();let completed=0;const accepted=[];
 await Promise.all(Array.from({length:32},async(_,worker)=>{for(let i=0;i<8;i++){
  const idempotency=randomUUID();const row=await request('customer',`/v1/relationships/${rel}/operations`,{body:{type:'payment',amount:'0.0001',currency:['YER','SAR','USD'][worker%3]},key:idempotency,name:'concurrent_create_payment'});
  accepted.push({id:row.operation_id,currency:['YER','SAR','USD'][worker%3]});
  await request('merchant',`/v1/relationships/${rel}/operations/${row.operation_id}/decision`,{body:{decision:'accept'},name:'concurrent_approve_payment'});
  const replay=await request('customer',`/v1/relationships/${rel}/operations`,{body:{type:'payment',amount:'0.0001',currency:['YER','SAR','USD'][worker%3]},key:idempotency,name:'idempotent_replay'});assert.equal(replay.operation_id,row.operation_id);completed++;
 }}));
 report.concurrent={workers:32,approved_new_payments:completed,elapsed_ms:performance.now()-mutationStarted,completed_financial_cycles_per_second:completed/((performance.now()-mutationStarted)/1000)};
 const duplicates=(await pool.query('SELECT count(*)::text AS rows,count(source_operation_id)::text AS distinct_sources FROM financial_movements')).rows[0];assert.equal(duplicates.rows,String(count+completed));assert.equal(duplicates.rows,duplicates.distinct_sources);
 const a=await request('merchant','/v1/financial/snapshot'),b=await request('customer','/v1/financial/snapshot');assert.deepEqual(a.currencies,b.currencies);
 const canonical=(await pool.query(`SELECT currency,sum(CASE WHEN type='debt' THEN amount ELSE -amount END)::text AS balance FROM financial_movements GROUP BY currency ORDER BY currency`)).rows;
 for(const row of canonical)assert.equal(a.currencies.find(c=>c.currency===row.currency).balance,row.balance);
 report.final_currencies=a.currencies;report.final_canonical_balances=canonical;report.final_integrity=duplicates;
 // Delivery time is measured from successful HTTP commit response to delivery
 // of its durable change in the independently authenticated counterparty feed.
 const lags=[];for(let i=0;i<20;i++){const start=await request('merchant','/v1/financial/snapshot');const waiting=request('merchant','/v1/financial/changes?after='+encodeURIComponent(start.change_cursor)+'&wait=10');const row=await request('customer',`/v1/relationships/${rel}/operations`,{body:{type:'payment',amount:'0.0001',currency:'USD'},key:randomUUID()});const committed=performance.now();const delta=await waiting;assert.ok(delta.items.some(r=>r.id===row.operation_id));lags.push(Math.max(0,performance.now()-committed));}
 report.server_delta_delivery=distribution(lags);
 report.table_sizes=(await pool.query("SELECT relname,pg_total_relation_size(relid)::text AS bytes FROM pg_catalog.pg_statio_user_tables ORDER BY pg_total_relation_size(relid) DESC LIMIT 8")).rows;
 report.plans={merchant_records:(await pool.query('EXPLAIN (ANALYZE,BUFFERS,FORMAT JSON) SELECT * FROM financial_requests WHERE merchant_id=$1 ORDER BY occurred_at DESC,id DESC,source DESC LIMIT 50',[merchant.id])).rows[0]['QUERY PLAN'],approved_balance:(await pool.query("EXPLAIN (ANALYZE,BUFFERS,FORMAT JSON) SELECT * FROM financial_totals WHERE role='contact' AND subject=$1",[contact.id])).rows[0]['QUERY PLAN']};
 assert.equal(connectionFailed,false,'No database connection errors during the load test');report.results=Object.fromEntries(Object.entries(samples).map(([name,values])=>[name,distribution(values)]));report.status='passed';writeFileSync(new URL('scale-results.json',output),JSON.stringify(report,null,2));console.log(JSON.stringify({status:report.status,movements:count,concurrent:report.concurrent,results:report.results,delta:report.server_delta_delivery},null,2));
}catch(e){report.status='failed';report.failure=e.message;writeFileSync(new URL('scale-results.json',output),JSON.stringify(report,null,2));throw e;}
finally{if(api){api.closeAllConnections();await new Promise(r=>api.close(r));}if(store)await store.financialCycle.close();await runtimePool?.end();await pool?.end();if(started)docker('rm','-fv',container);}
