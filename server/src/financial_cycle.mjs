import { customerApprovedFinancialNotice } from './financial_notice_visibility.mjs';
import {statementPeriod} from './ledger.mjs';
import { reserveUsage } from './subscription_limits.mjs';
import { ApiError,assertText,decodeCursor,encodeCursor,page,uuid } from './validation.mjs';
import { FinancialSignals } from './financial_signals.mjs';
const invalid=message=>new ApiError(422,'invalid_input',message);
const missing=()=>new ApiError(404,'not_found','الحساب غير متاح لهذه الجلسة.');
const units=['YER','SAR','USD'];
const micros=value=>{const text=String(value);return BigInt(Date.parse(text))*1000n+BigInt((text.match(/\.(\d{1,6})/)?.[1]??'').padEnd(6,'0').slice(3));};
const key=actor=>actor.role+':'+actor.id;
const participates=actor=>{if(!actor||!['merchant','customer'].includes(actor.role))throw missing();};
const TOTALS=`currency,approved_debts::text,approved_payments::text,(approved_debts-approved_payments)::text AS balance,pending_debts::text,pending_payments::text,rejected_debts::text,rejected_payments::text,approved_count::text,pending_count::text,rejected_count::text,needs_merchant::text,needs_customer::text`;
const zero=currency=>({currency,...Object.fromEntries(['approved_debts','approved_payments','balance','pending_debts','pending_payments','rejected_debts','rejected_payments','approved_count','pending_count','rejected_count','needs_merchant','needs_customer'].map(k=>[k,'0']))});
export class FinancialCycleService {
 constructor(store){this.store=store;this.signals=new FinancialSignals(store.pool);}
 async read(fn){const db=await this.store.pool.connect();try{await db.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');const data=await fn(db);await db.query('COMMIT');return data;}catch(e){await db.query('ROLLBACK');throw e;}finally{db.release();}}
 cursor(actor,scope,fields){return encodeCursor({actor:actor.id,role:actor.role,scope,snapshot:new Date().toISOString(),createdAt:fields.at??'2000-01-01T00:00:00Z',id:fields.id??'00000000-0000-4000-8000-000000000000',...fields},this.store.cursorSecret);}
 decode(actor,scope,value){const row=decodeCursor(value,this.store.cursorSecret);if(row&&(row.actor!==actor.id||row.role!==actor.role||row.scope!==scope))throw invalid('مؤشر الصفحة يخص حسابًا أو قسمًا آخر.');return row;}
 async version(actor,db=this.store.pool){return (await db.query('SELECT version::text FROM financial_account_clocks WHERE role=$1 AND subject=$2',[actor.role,actor.id])).rows[0]?.version??'0';}
 async totals(actor,db,contactId){
  if(contactId)return (await this.contact(actor,contactId,db)).currencies;
  const rows=(await db.query(`SELECT ${TOTALS} FROM financial_totals WHERE role=$1 AND subject=$2`,contactId?['contact',contactId]:[actor.role,actor.id])).rows;
  return units.map(unit=>rows.find(r=>r.currency===unit)??zero(unit));
 }
 async contactRows(actor,ids,db=this.store.pool){
  if(!ids.length)return [];
  const rows=(await db.query(`SELECT c.id AS contact_id,c.merchant_id,c.display_name AS name,c.normalized_phone AS phone,c.created_at,c.created_at::text AS cursor_time,p.verified_display_name AS merchant_name,
   financial_customer_for_contact(c.id) AS customer_id,r.id AS relationship_id,r.status AS relationship_status,r.created_by_role AS relationship_created_by_role,r.created_at AS relationship_created_at,r.decided_at,ap.enabled AS auto_approval_enabled,ap.version AS auto_approval_version,ap.effective_at AS auto_approval_effective_at,
   COALESCE((SELECT jsonb_agg(x) FROM(SELECT ${TOTALS} FROM financial_totals WHERE role='contact' AND subject=c.id::text)x),'[]'::jsonb) AS currencies
   FROM merchant_contacts c JOIN merchant_profiles p ON p.merchant_id=c.merchant_id LEFT JOIN merchant_relationships r ON r.merchant_id=c.merchant_id AND r.contact_id=c.id LEFT JOIN relationship_auto_approval_policies ap ON ap.relationship_id=r.id
   WHERE c.id=ANY($1::uuid[]) AND ${actor.role==='merchant'?'c.merchant_id=$2':'financial_customer_for_contact(c.id)=$2'}`,[ids,actor.id])).rows;
  for(const row of rows)row.currencies=units.map(unit=>row.currencies.find(r=>r.currency===unit)??zero(unit));return rows;
 }
 async contact(actor,id,db=this.store.pool){const row=(await this.contactRows(actor,[uuid(id,'contact_id')],db))[0];if(!row)throw missing();return row;}
 async contacts(actor,params,db){
  if(!db)return this.read(connection=>this.contacts(actor,params,connection));
  if(params.get('contact_id'))return {items:[await this.contact(actor,params.get('contact_id'),db)],next_cursor:null};
  const limit=page(params.get('limit')??50),scope='financial_contacts',cursor=this.decode(actor,scope,params.get('cursor'));
  const rows=(await db.query(`SELECT c.id,c.created_at::text AS cursor_time FROM merchant_contacts c ${actor.role==='customer'?'JOIN verified_contact_links v ON v.contact_id=c.id AND v.customer_id=$1':''}
   WHERE ${actor.role==='merchant'?'c.merchant_id=$1':'financial_customer_for_contact(c.id)=$1'} AND ($2::timestamptz IS NULL OR (c.created_at,c.id)<($2::timestamptz,$3::uuid)) ORDER BY c.created_at DESC,c.id DESC LIMIT $4`,[actor.id,cursor?.at??null,cursor?.id??null,limit+1])).rows;
  const selected=rows.slice(0,limit),found=new Map((await this.contactRows(actor,selected.map(r=>r.id),db)).map(c=>[c.contact_id,c]));const items=selected.map(r=>found.get(r.id)).filter(Boolean);
  const tail=selected.at(-1);
  return {items,next_cursor:rows.length>limit?this.cursor(actor,scope,{at:tail.cursor_time,id:tail.id}):null};
 }
 async decorate(actor,rows,db){
  const contacts=new Map((await this.contactRows(actor,[...new Set(rows.map(r=>r.contact_id))],db)).map(c=>[c.contact_id,c]));const items=[];
  const evidence=new Map((await db.query('SELECT operation_id,method,wallet,reference,(data IS NOT NULL) AS has_image FROM financial_payment_evidence WHERE operation_id=ANY($1::uuid[])',[rows.filter(r=>r.source==='operation').map(r=>r.id)])).rows.map(e=>[e.operation_id,e]));
  for(const row of rows){
   const contact=contacts.get(row.contact_id);if(!contact)continue;
   const {cursor_time,...fact}=row;
   const registered=!!contact.customer_id,linked=contact.relationship_status==='approved';
   const pending=fact.status==='pending';
   const reason=!pending?null:fact.amendment_pending?'amendment':!registered?'registration':fact.decision==='accept'&&!linked?'relationship':fact.decision==='accept'?'posting':fact.created_by_role==='merchant'?'customer_approval':'merchant_approval';
   items.push({...fact,payment_info:evidence.get(row.id)??null,customer_id:contact.customer_id,contact_name:contact.name,contact_currencies:contact.currencies,contact_phone:actor.role==='merchant'?contact.phone:undefined,merchant_name:contact.merchant_name,relationship_id:contact.relationship_id,relationship_status:contact.relationship_status,registered,pending_reason:reason,next_actor:!pending?null:reason==='amendment'?'merchant':reason==='registration'?'registration':reason==='relationship'?(contact.relationship_created_by_role==='customer'?'merchant':'customer'):fact.decision==='accept'?null:fact.created_by_role==='merchant'?'customer':'merchant'});
  }
  return items;
 }
 async records(actor,params,db){
  if(!db)return this.read(connection=>this.records(actor,params,connection));
  const limit=page(params.get('limit')??50),contactId=params.get('contact_id')||null,status=params.get('status')||null,bucket=params.get('bucket')||null;
  if(status&&!['pending','approved','rejected','superseded'].includes(status))throw invalid('حالة غير صالحة.');
  if(bucket&&!['needs_action','waiting'].includes(bucket))throw invalid('قسم موافقات غير صالح.');
  if(contactId)await this.contact(actor,contactId,db);
  const unit=params.get('currency')||null,type=params.get('type')||null,from=params.get('from')||null,to=params.get('to')||null,search=(params.get('search')??params.get('q'))?.trim()||null;
  if(unit&&!units.includes(unit))throw invalid('عملة غير صالحة.');
  if(type&&!['debt','payment'].includes(type))throw invalid('نوع غير صالح.');
  const report=params.get('report')==='1';
  if(report&&(!from||!to||bucket))throw invalid('حدد بداية ونهاية تقرير الحركة.');
  if(from||to)statementPeriod(from,to);
  const reportVersion=report?await this.version(actor,db):null;
  if(report&&(params.has('cursor')||params.has('report_version'))&&params.get('report_version')!==reportVersion)
   throw new ApiError(409,'statement_changed','تغيرت الحركات أثناء استخراج التقرير؛ أعد التصدير.');
  if(search&&search.length>160)throw invalid('نص البحث طويل.');
  const time=bucket?'created_at':'occurred_at';
  const scope=JSON.stringify(['financial_records_v2',contactId,status,bucket,...(unit||type||from||to||search?[unit,type,from,to,search]:[]),...(report?['report',reportVersion]:[])]),cursor=this.decode(actor,scope,params.get('cursor'));
  const condition=`($2::uuid IS NULL OR f.contact_id=$2) AND ($3::text IS NULL OR f.status=$3) AND ($4::text IS NULL OR (f.status='pending' AND ${bucket==='needs_action'?(actor.role==='merchant'?"(f.amendment_pending OR (f.created_by_role='customer' AND f.decision IS NULL))":"(NOT f.amendment_pending AND f.created_by_role='merchant' AND f.decision IS NULL)"):(actor.role==='merchant'?"(NOT f.amendment_pending AND f.created_by_role='merchant')":"(f.amendment_pending OR f.created_by_role='customer')")} AND $5::text IS NOT NULL)) AND ($10::text IS NULL OR f.currency=$10) AND ($11::text IS NULL OR f.type=$11) AND ($12::date IS NULL OR f.occurred_at >= ($12::date::timestamp AT TIME ZONE 'Asia/Aden')) AND ($13::date IS NULL OR f.occurred_at < (($13::date+1)::timestamp AT TIME ZONE 'Asia/Aden')) AND ($14::text IS NULL OR position(lower($14) in lower(COALESCE(f.description,'')||' '||f.amount::text))>0 OR f.contact_id IN(SELECT c.id FROM merchant_contacts c JOIN merchant_profiles p ON p.merchant_id=c.merchant_id WHERE position(lower($14) in lower(c.display_name||' '||c.normalized_phone||' '||p.verified_display_name))>0)) AND ($6::timestamptz IS NULL OR (f.${time},f.id,f.source)<($6::timestamptz,$7::uuid,$8::text))`;
  const args=[actor.id,contactId,status,bucket,actor.role,cursor?.at??null,cursor?.id??null,cursor?.source??null,limit+1,unit,type,from,to,search];
  const sql=actor.role==='merchant'?`SELECT f.*,f.amount::text AS amount,f.${time}::text AS cursor_time,f.created_at::text AS created_at FROM financial_requests f WHERE f.merchant_id=$1 AND ${condition} ORDER BY f.${time} DESC,f.id DESC,f.source DESC LIMIT $9`:
   `SELECT f.*,f.amount::text AS amount,f.${time}::text AS cursor_time,f.created_at::text AS created_at FROM verified_contact_links v CROSS JOIN LATERAL(SELECT f.* FROM financial_requests f WHERE f.contact_id=v.contact_id AND ${condition} ORDER BY f.${time} DESC,f.id DESC,f.source DESC LIMIT $9) f WHERE v.customer_id=$1 AND financial_customer_for_contact(v.contact_id)=$1 ORDER BY f.${time} DESC,f.id DESC,f.source DESC LIMIT $9`;
  const rows=(await db.query(sql,args)).rows,selected=rows.slice(0,limit),tail=selected.at(-1);
  return {...(report?{report_version:reportVersion}:{}),items:await this.decorate(actor,selected,db),next_cursor:rows.length>limit?this.cursor(actor,scope,{at:tail.cursor_time,id:tail.id,source:tail.source}):null,...(params.get('totals')==='1'?{currencies:await this.periodTotals(actor,params,db)}:{})};
 }
 async periodTotals(actor,params,db){
  const contactId=params.get('contact_id')||null;
  const from=params.get('from'),to=params.get('to'),search=params.get('search')??params.get('q');
  if(search){
   // Explicit text searches aggregate in PostgreSQL; only one page is returned.
   const rows=(await db.query(`WITH eligible AS MATERIALIZED(SELECT c.id FROM merchant_contacts c ${actor.role==='customer'?'JOIN verified_contact_links v ON v.contact_id=c.id AND v.customer_id=$1':''} WHERE ${actor.role==='merchant'?'c.merchant_id=$1':'financial_customer_for_contact(c.id)=$1'})
    SELECT f.currency,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='approved' AND f.type='debt'),0)::numeric(38,4)::text AS approved_debts,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='approved' AND f.type='payment'),0)::numeric(38,4)::text AS approved_payments,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='pending' AND f.type='debt'),0)::numeric(38,4)::text AS pending_debts,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='pending' AND f.type='payment'),0)::numeric(38,4)::text AS pending_payments,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='rejected' AND f.type='debt'),0)::numeric(38,4)::text AS rejected_debts,
    COALESCE(sum(f.amount) FILTER(WHERE f.status='rejected' AND f.type='payment'),0)::numeric(38,4)::text AS rejected_payments,
    count(*) FILTER(WHERE f.status='approved')::text AS approved_count,count(*) FILTER(WHERE f.status='pending')::text AS pending_count,count(*) FILTER(WHERE f.status='rejected')::text AS rejected_count
    FROM eligible e JOIN financial_requests f ON f.contact_id=e.id JOIN merchant_contacts c ON c.id=e.id JOIN merchant_profiles p ON p.merchant_id=c.merchant_id
    WHERE ($2::date IS NULL OR f.occurred_at>=($2::date::timestamp AT TIME ZONE 'Asia/Aden')) AND ($3::date IS NULL OR f.occurred_at<(($3::date+1)::timestamp AT TIME ZONE 'Asia/Aden')) AND ($5::uuid IS NULL OR c.id=$5) AND position(lower($4) in lower(COALESCE(f.description,'')||' '||f.amount::text||' '||c.display_name||' '||c.normalized_phone||' '||p.verified_display_name))>0 GROUP BY f.currency`,[actor.id,from,to,search,contactId])).rows;
   return units.map(unit=>rows.find(r=>r.currency===unit)??zero(unit));
  }
  if(!from&&!to)return this.totals(actor,db,contactId);
  statementPeriod(from,to);
  const rows=(await db.query(`SELECT t.currency,sum(t.approved_debts)::text AS approved_debts,sum(t.approved_payments)::text AS approved_payments,sum(t.pending_debts)::text AS pending_debts,sum(t.pending_payments)::text AS pending_payments,sum(t.rejected_debts)::text AS rejected_debts,sum(t.rejected_payments)::text AS rejected_payments,sum(t.approved_count)::text AS approved_count,sum(t.pending_count)::text AS pending_count,sum(t.rejected_count)::text AS rejected_count FROM merchant_contacts c ${actor.role==='customer'?'JOIN verified_contact_links v ON v.contact_id=c.id AND v.customer_id=$1':''}
   CROSS JOIN LATERAL(SELECT * FROM financial_totals t WHERE t.role='contact_day' AND t.subject>=c.id::text||':recorded:'||$2 AND t.subject<=c.id::text||':recorded:'||$3)t
   WHERE ${actor.role==='merchant'?'c.merchant_id=$1':'financial_customer_for_contact(c.id)=$1'} AND ($4::uuid IS NULL OR c.id=$4) GROUP BY t.currency`,[actor.id,from,to,contactId])).rows;
  return units.map(unit=>rows.find(r=>r.currency===unit)??zero(unit));
 }
 async statement(actor,params){return this.read(db=>this.statementData(actor,params,db));}
 async statementData(actor,params,db){
  const id=uuid(params.get('contact_id'),'contact_id'),unit=params.get('currency'),from=params.get('from'),to=params.get('to');
  if(!units.includes(unit))throw invalid('يجب اختيار عملة واحدة للكشف.');
  statementPeriod(from,to);
   const contact=await this.contact(actor,id,db),prefix=id+':recorded:';
   const summary=(await db.query(`SELECT
    COALESCE(sum(approved_debts-approved_payments) FILTER(WHERE subject<$2),0)::numeric(38,4)::text AS opening_balance,
    COALESCE(sum(approved_debts) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS approved_debts,
    COALESCE(sum(approved_payments) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS approved_payments,
    COALESCE(sum(pending_debts) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS pending_debts,
    COALESCE(sum(pending_payments) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS pending_payments,
    COALESCE(sum(rejected_debts) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS rejected_debts,
    COALESCE(sum(rejected_payments) FILTER(WHERE subject>=$2),0)::numeric(38,4)::text AS rejected_payments,
    COALESCE(sum(approved_debts-approved_payments),0)::numeric(38,4)::text AS closing_balance
    FROM financial_totals WHERE role='contact_day' AND currency=$1 AND subject>=$3 AND subject<=$4`,[unit,prefix+from,prefix+'0000-01-01',prefix+to])).rows[0];
   const version=await this.version(actor,db),expected=params.get('version');
   if(expected!=null&&expected!==version)throw new ApiError(409,'statement_changed','تغير الحساب أثناء استخراج الكشف؛ أعد الاستخراج لضمان التطابق.');
   const records=await this.records(actor,params,db);
   return {scope:'canonical_financial_cycle',date_basis:'original_recorded_at',time_zone:'Asia/Aden',version,contact,currency:unit,from,to,...summary,...records};
 }
 async queue(actor,params,db){
  if(!db)return this.read(connection=>this.queue(actor,params,connection));
  const bucket=params.get('bucket')||'needs_action';
  const kind=params.get('kind')||'all';
  if(!['needs_action','waiting','relationships'].includes(bucket)||!['all','activities'].includes(kind)||(bucket==='relationships'&&kind!=='all'))throw invalid('قسم موافقات غير صالح.');
  const limit=page(params.get('limit')??50),scope='financial_queue:'+bucket+(kind==='all'?'':':'+kind),cursor=this.decode(actor,scope,params.get('cursor'));
  const rp=new URLSearchParams({limit:String(limit),bucket});
  if(cursor&&bucket!=='relationships')rp.set('cursor',this.cursor(actor,JSON.stringify(['financial_records_v2',null,null,bucket]),{at:cursor.at,id:cursor.id,source:cursor.source}));
  const records=bucket==='relationships'?{items:[],next_cursor:null}:await this.records(actor,rp,db);
  const creator=bucket==='relationships'?null:bucket==='waiting'?actor.role:actor.role==='merchant'?'customer':'merchant';
  const relations=kind==='activities'?[]:(await db.query(`SELECT r.id,'relationship'::text AS source,r.contact_id,r.created_by_role,r.created_at::text AS created_at FROM merchant_relationships r WHERE ${actor.role==='merchant'?'r.merchant_id=$1':'r.customer_id=$1 AND financial_customer_for_contact(r.contact_id)=$1'} AND r.status='pending' AND ($2::text IS NULL OR r.created_by_role=$2) AND ($3::timestamptz IS NULL OR (r.created_at,r.id,'relationship'::text)<($3::timestamptz,$4::uuid,$5::text)) ORDER BY r.created_at DESC,r.id DESC LIMIT $6`,[actor.id,creator,cursor?.at??null,cursor?.id??null,cursor?.source??null,limit+1])).rows;
  const contacts=new Map((await this.contactRows(actor,relations.map(r=>r.contact_id),db)).map(c=>[c.contact_id,c]));
  const items=[...records.items,...relations.flatMap(r=>{const c=contacts.get(r.contact_id);return c?[{...r,status:'pending',type:'relationship',merchant_id:c.merchant_id,customer_id:c.customer_id,contact_name:c.name,merchant_name:c.merchant_name,relationship_id:r.id,relationship_status:'pending',next_actor:r.created_by_role==='merchant'?'customer':'merchant'}]:[];})].sort((a,b)=>(micros(b.created_at)>micros(a.created_at)?1:micros(b.created_at)<micros(a.created_at)?-1:0)||b.id.localeCompare(a.id)||b.source.localeCompare(a.source));
  const selected=items.slice(0,limit),tail=selected.at(-1);return {items:selected,next_cursor:(items.length>limit||records.next_cursor)&&tail?this.cursor(actor,scope,{at:tail.created_at,id:tail.id,source:tail.source}):null};
 }
 async queueCounts(actor,db,currencies){
  const links=(await db.query(`SELECT created_by_role,count(*)::text AS count FROM merchant_relationships WHERE ${actor.role==='merchant'?'merchant_id=$1':'customer_id=$1 AND financial_customer_for_contact(contact_id)=$1'} AND status='pending' GROUP BY created_by_role`,[actor.id])).rows;
  const need=currencies.reduce((n,r)=>n+BigInt(actor.role==='merchant'?r.needs_merchant:r.needs_customer),0n);
  const waiting=currencies.reduce((n,r)=>n+(actor.role==='merchant'?BigInt(r.pending_count)-BigInt(r.needs_merchant):BigInt(r.needs_merchant)),0n);
  const incoming=BigInt(links.find(r=>r.created_by_role!==actor.role)?.count??'0');
  const outgoing=BigInt(links.find(r=>r.created_by_role===actor.role)?.count??'0');
  return {needs_action:String(need+incoming),waiting:String(waiting+outgoing),
   activity_needs_action:String(need),activity_waiting:String(waiting),relationships:String(incoming+outgoing)};
 }
 async queueProjection(actor,db,currencies,homeSections){
  const queue_counts=await this.queueCounts(actor,db,currencies);
  const preview=(bucket,kind)=>this.queue(actor,new URLSearchParams({limit:'5',bucket,kind}),db);
  if(!homeSections)return {
   queue_counts,needs_action:await preview('needs_action','all'),waiting:await preview('waiting','all')
  };
  return {queue_counts,home_queues:{
   needs_action:await preview('needs_action','activities'),
   waiting:await preview('waiting','activities'),
   relationships:await preview('relationships','all')
  }};
 }
 async snapshot(actor,params=new URLSearchParams()){
  participates(actor);
  return this.read(async db=>{const currencies=await this.totals(actor,db);return {scope:'canonical_financial_cycle',change_cursor:this.cursor(actor,'financial_changes',{version:await this.version(actor,db)}),currencies,...await this.queueProjection(actor,db,currencies,params.get('home_sections')==='1'),contacts:await this.contacts(actor,params,db),records:await this.records(actor,new URLSearchParams({limit:'50'}),db)};});
 }
 async changes(actor,params,signal){
  participates(actor);const cursor=this.decode(actor,'financial_changes',params.get('after'));if(!cursor||!/^\d+$/.test(cursor.version))throw invalid('مؤشر المزامنة مطلوب.');
  if(BigInt(await this.version(actor))-BigInt(cursor.version)>1000n)return {reset_required:true};
  const wait=Number(params.get('wait')??10);if(!Number.isInteger(wait)||wait<0||wait>10)throw invalid('مدة الانتظار غير صالحة.');
  if(wait>0&&(await this.version(actor))===cursor.version){
   const subscription=await this.signals.subscribe(key(actor),wait*1000,signal);
   try{if((await this.version(actor))===cursor.version)await subscription.promise;}finally{subscription.cancel();}
  }
  if(signal?.aborted)return null;
  return this.read(async db=>{
   // The client builds live financial notifications from this feed. Apply
   // approval from the same DB snapshot as the inbox and preserve the raw
   // page cursor even when an unapproved financial item is omitted.
   const events=(await db.query(`SELECT f.version::text,f.source,f.entity_id,f.contact_id,f.committed_at,
     ${actor.role==='customer'?`CASE WHEN f.source IN ('claim','operation') THEN (${customerApprovedFinancialNotice}) IS TRUE ELSE TRUE END`:'TRUE'} AS visible
     FROM financial_changes f${actor.role==='customer'?' LEFT JOIN merchant_contacts c ON c.id=f.contact_id':''}
     WHERE f.subject=$1 AND f.role=$2 AND f.version>$3::bigint ORDER BY f.version LIMIT 101`,[actor.id,actor.role,cursor.version])).rows;
   const rawPage=events.slice(0,100);
   const selected=rawPage.filter(e=>e.visible).map(({visible,...event})=>event);
   const contactIds=[...new Set(selected.map(e=>e.contact_id).filter(Boolean))];
   const contacts=await this.contactRows(actor,contactIds,db),visible=new Set(contacts.map(c=>c.contact_id)),removedContacts=contactIds.filter(id=>!visible.has(id));
   const identities=[...new Map(selected.filter(e=>['claim','operation'].includes(e.source)).map(e=>[e.source+':'+e.entity_id,{source:e.source,id:e.entity_id}])).values()];
   let records=[];
   if(identities.length){const rows=(await db.query('SELECT f.*,f.amount::text AS amount,f.created_at::text AS created_at FROM financial_requests f JOIN jsonb_to_recordset($1::jsonb) AS x(source text,id uuid) ON f.source=x.source AND f.id=x.id WHERE '+(actor.role==='merchant'?'f.merchant_id=$2':'financial_customer_for_contact(f.contact_id)=$2'),[JSON.stringify(identities),actor.id])).rows;records=await this.decorate(actor,rows,db);}
   if(actor.role==='customer'){
    // A contact change from link approval can unlock pending rows whose
    // original cursor already advanced while the relationship was pending.
    // Hydrate them without writing events or recalculating the ledger.
    const changedLinks=[...new Set(selected.filter(e=>e.source==='contact').map(e=>e.contact_id).filter(Boolean))];
    if(changedLinks.length){
     const unlocked=(await db.query(`SELECT f.*,f.amount::text AS amount,f.created_at::text AS created_at
       FROM financial_requests f JOIN merchant_contacts c ON c.id=f.contact_id
       WHERE c.id=ANY($2::uuid[]) AND f.status='pending' AND ${customerApprovedFinancialNotice}
       ORDER BY f.created_at DESC,f.id DESC,f.source DESC LIMIT 101`,[actor.id,changedLinks])).rows;
     // Use the established snapshot resync rather than silently truncating
     // a large backlog. The normal paginated ledger and inbox remain valid.
     if(unlocked.length>100)return {reset_required:true};
     const present=new Set(records.map(r=>r.source+':'+r.id));
     records.push(...await this.decorate(actor,unlocked.filter(r=>!present.has(r.source+':'+r.id)),db));
    }
   }
   const version=rawPage.at(-1)?.version??cursor.version;
   const currencies=await this.totals(actor,db);
   return {events:selected,items:records,contacts,removed_contacts:removedContacts,currencies,...(selected.length?await this.queueProjection(actor,db,currencies,params.get('home_sections')==='1'):{}),change_cursor:this.cursor(actor,'financial_changes',{version}),has_more:events.length>100};
  });
 }
 async requestRelationship(actor,body){
  if(actor.role!=='customer')throw new ApiError(403,'forbidden','طلب الارتباط من حساب العميل فقط.');
  const merchant=assertText(body.merchant_id,'merchant_id',200);
  return this.store.tx(async db=>{
   const profile=(await db.query("SELECT p.account_name,e.normalized_phone AS phone FROM customer_phone_evidence e LEFT JOIN subscription_account_profiles p ON p.subject=e.customer_id AND p.account_type='customer' WHERE e.customer_id=$1 AND e.revoked_at IS NULL AND NOT EXISTS(SELECT 1 FROM customer_phone_evidence other WHERE other.normalized_phone=e.normalized_phone AND other.revoked_at IS NULL AND other.customer_id<>e.customer_id) ORDER BY e.verified_at DESC LIMIT 1",[actor.id])).rows[0];
   if(!profile)throw missing();
   const visible=(await db.query("SELECT 1 FROM merchant_storefronts s WHERE s.merchant_id=$1 AND length(trim(s.store_name))>0 AND NOT EXISTS(SELECT 1 FROM admin_store_moderation WHERE merchant_id=s.merchant_id AND hidden)",[merchant])).rowCount;
   if(!visible)throw missing();
   await this.store.lockPhone(db,profile.phone);
   const old=(await db.query('SELECT id,status,created_by_role FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[merchant,actor.id])).rows[0];
   if(old)return {relationship_id:old.id,status:old.status,created_by_role:old.created_by_role,replayed:true};
   await reserveUsage(db,actor,'financial_merchants',1,{stock:true});
   let contact=(await db.query('SELECT id FROM merchant_contacts WHERE merchant_id=$1 AND normalized_phone=$2',[merchant,profile.phone])).rows[0];
   if(!contact){await reserveUsage(db,{id:merchant,role:'merchant'},'customers',1,{stock:true});contact=(await db.query('INSERT INTO merchant_contacts(id,merchant_id,display_name,normalized_phone) VALUES(gen_random_uuid(),$1,$2,$3) RETURNING id',[merchant,profile.account_name||profile.phone,profile.phone])).rows[0];}
   await this.store.reconcilePhone(db,profile.phone,{requestMerchant:merchant,requestCustomer:actor.id});
   const row=(await db.query('SELECT id,status,created_by_role FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[merchant,actor.id])).rows[0];if(!row)throw missing();
   await this.store.audit(db,actor.id,'relationship',row.id,'customer_requested_financial_link',{contact_id:contact.id});
   return {relationship_id:row.id,status:row.status,created_by_role:row.created_by_role,replayed:false};
  });
 }
 async close(){await this.signals.close();}
}
