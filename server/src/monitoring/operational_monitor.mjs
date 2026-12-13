import {createHash,randomUUID} from 'node:crypto';
import {performance} from 'node:perf_hooks';
import {ApiError,uuid} from '../validation.mjs';
const KINDS=new Set(['server_error','slow_request','client_error','unhandled_error','slow_frame','sync_failed','api_timeout','service_unavailable','service_recovered']);
const ADMIN_SIGNALS=new Map([
 ['admin_login','/admin/api/login'],
 ['admin_login_limited','/admin/api/login'],
 ['admin_survey_export','/admin/api/engagement/surveys/:id/export'],
]);
const SCREENS=new Set(['unknown','login','home','ledger','approvals','sync']);
const PLATFORMS=new Set(['android','ios','web','linux','windows','macos','unknown']);
const validRelease=value=>typeof value==='string'&&/^[A-Za-z0-9._+-]{1,48}$/.test(value)?value:'unknown';
export function safeRoute(raw){
 const path=String(raw??'').split('?')[0];
 if(/^\/client\/(unknown|login|home|ledger|approvals|sync)$/.test(path))return path;
 if(path==='/healthz'||path==='/readyz')return path;
 if(!/^\/v1\/(merchant|customer|relationships|financial|identity|otp|diagnostics|subscriptions|staff|engagement)\//.test(path))return '/other';
 const allowed=new Set(['v1','merchant','customer','relationships','financial','identity','otp','diagnostics','subscriptions','staff','engagement','contacts','claims','previous-claims','decision','operations','snapshot','records','changes','queue','statement','balances','auto-approval','requests','proof','events','catalog','mine','refresh','session','me','challenge','verify','request','storefront','stores','bookings','booking-arrivals','batch','confirm','notifications','summary','amendments','credit-limits','reports','ledger','staff-self','roles','activity','reversals','batch-decisions','tickets','surveys','settings']);
 return path.split('/').map(segment=>!segment||allowed.has(segment)?segment:':id').join('/').slice(0,240);
}
export class OperationalMonitor {
 constructor(pool,{release='unknown',logger=console}={}){this.pool=pool;this.release=validRelease(release);this.logger=logger;this.budgets=new Map();this.budgetMinute=-1;this.totalReports=0;this.pendingObservations=new Map();this.observationWork=0;}
 async record({service='finance',kind,route='/other',release=this.release,durationMs=0,eventId}={}){
  const adminRoute=ADMIN_SIGNALS.get(kind);
  if(adminRoute ? service!=='admin' || route!==adminRoute : !KINDS.has(kind) || service==='admin')
   throw new TypeError('Unsupported diagnostic category');
  const data={service:['finance','identity','otp','flutter','admin'].includes(service)?service:'finance',kind,route:adminRoute??safeRoute(route),release:validRelease(release),duration:Math.max(0,Math.min(120000,Math.round(Number(durationMs)||0)))};
  const fingerprint=createHash('sha256').update(JSON.stringify([data.service,data.kind,data.route,data.service==='flutter'?this.release:data.release])).digest('hex');
  const db=await this.pool.connect();
  try{
   await db.query('BEGIN');
   if(eventId){const accepted=await db.query('INSERT INTO operational_client_events(id) VALUES($1) ON CONFLICT DO NOTHING RETURNING id',[uuid(eventId,'event_id')]);if(!accepted.rowCount){await db.query('COMMIT');return {accepted:true,replayed:true};}}
   const incident=(await db.query(`INSERT INTO operational_incidents(id,fingerprint,window_start,service,kind,route,release,severity,max_duration_ms)
    VALUES($1,$2,to_timestamp(floor(extract(epoch FROM clock_timestamp())/300)*300),$3,$4,$5,$6,$7,$8)
    ON CONFLICT(fingerprint,window_start) DO UPDATE SET occurrences=operational_incidents.occurrences+1,last_seen=clock_timestamp(),max_duration_ms=GREATEST(operational_incidents.max_duration_ms,EXCLUDED.max_duration_ms) RETURNING id`,[randomUUID(),fingerprint,data.service,data.kind,data.route,data.release,['slow_request','slow_frame'].includes(kind)?'warning':'error',data.duration])).rows[0];
   await db.query('INSERT INTO operational_alert_deliveries(incident_id) VALUES($1) ON CONFLICT DO NOTHING',[incident.id]);
   await db.query('COMMIT');return {accepted:true};
  }catch(e){await db.query('ROLLBACK');throw e;}finally{db.release();}
 }
 queueObservation(event){
  const key=event.kind+':'+event.route,prior=this.pendingObservations.get(key);
  if(prior){prior.durationMs=Math.max(prior.durationMs,event.durationMs);return;}
  if(this.pendingObservations.size>=256)return;
  this.pendingObservations.set(key,event);this.drainObservations();
 }
 drainObservations(){
  while(this.observationWork<2 && this.pendingObservations.size){
   const [key,event]=this.pendingObservations.entries().next().value;this.pendingObservations.delete(key);this.observationWork++;
   void this.record(event).catch(()=>this.logger.error('[monitor] diagnostic_storage_unavailable')).finally(()=>{this.observationWork--;this.drainObservations();});
  }
 }
 observe(req,res){
  const started=performance.now();
  res.once('finish',()=>{
   const durationMs=performance.now()-started,route=safeRoute(req.url);
   if(route.includes('/diagnostics/')||route==='/healthz'||route==='/readyz')return;
   const kind=res.statusCode>=500?'server_error':durationMs>1500&&!route.endsWith('/changes')?'slow_request':null;
   if(kind)this.queueObservation({kind,route,durationMs});
  });
 }
 async clientEvent(actor,body){
  const allowed=new Set(['event_id','kind','screen','platform','release','duration_ms']);
  if(!body||Object.keys(body).some(k=>!allowed.has(k))||!['client_error','unhandled_error','slow_frame','sync_failed','api_timeout'].includes(body.kind)||!SCREENS.has(body.screen)||!PLATFORMS.has(body.platform)||validRelease(body.release)!==body.release||!Number.isInteger(body.duration_ms)||body.duration_ms<0||body.duration_ms>120000)throw new ApiError(422,'invalid_diagnostic','Only bounded operational metadata is accepted');
  uuid(body.event_id,'event_id');
  const minute=Math.floor(Date.now()/60000);
  if(this.budgetMinute!==minute){this.budgetMinute=minute;this.budgets.clear();this.totalReports=0;}
  const budget=this.budgets.get(actor.id);
  if(this.totalReports>=1000||(budget?.minute===minute&&budget.count>=20)||(!budget&&this.budgets.size>=10000))throw new ApiError(429,'diagnostic_rate_limit','Diagnostic rate exceeded');
  this.totalReports++;
  this.budgets.set(actor.id,{minute,count:budget?.minute===minute?budget.count+1:1});
  // Platform and screen have fixed enums; never accept a custom screen name.
  return this.record({service:'flutter',kind:body.kind,route:'/client/'+body.screen,release:body.release===this.release?body.release:'unknown',durationMs:body.duration_ms,eventId:body.event_id});
 }
}
