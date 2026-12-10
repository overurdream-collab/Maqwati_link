import {Pool} from 'pg';
import {OperationalMonitor} from './operational_monitor.mjs';
import {deliverNext,sendTelegram} from './telegram.mjs';
if(!process.env.MONITOR_DATABASE_URL)throw new Error('MONITOR_DATABASE_URL required');
const token=process.env.TELEGRAM_MONITOR_BOT_TOKEN,chatId=process.env.TELEGRAM_MONITOR_CHAT_ID;
if(!token||!chatId)throw new Error('Configure Telegram monitoring credentials privately before starting the agent');
const pool=new Pool({connectionString:process.env.MONITOR_DATABASE_URL,max:2,connectionTimeoutMillis:3000}),monitor=new OperationalMonitor(pool,{release:process.env.APP_RELEASE});
pool.on('error',()=>console.error('[monitor-agent] idle_database_connection_failed'));
let stopped=false,storageAlertAt=0;
const targets=Object.entries({finance:process.env.MONITOR_FINANCE_HEALTH_URL,identity:process.env.MONITOR_IDENTITY_HEALTH_URL,otp:process.env.MONITOR_OTP_HEALTH_URL}).filter(([,url])=>url).map(([service,raw])=>{
 const url=new URL(raw);if(!['https:','http:'].includes(url.protocol)||url.username||url.password||url.search||url.hash)throw new Error('Invalid monitoring health URL');return {service,url,failed:false};
});
const send=text=>sendTelegram({token,chatId,text});
async function check(target){
 let ok=false;const abort=new AbortController(),timer=setTimeout(()=>abort.abort(),3000);
 try{ok=(await fetch(target.url,{signal:abort.signal,redirect:'error'})).ok;}catch{/* Only the fixed service label is recorded. */}finally{clearTimeout(timer);}
 if(!ok||target.failed){await monitor.record({service:target.service,kind:ok?'service_recovered':'service_unavailable',route:target.service==='finance'?'/readyz':'/healthz'});}
 target.failed=!ok;
}
async function run(){
 while(!stopped){
  try{
   await Promise.all(targets.map(check));
   for(let i=0;i<10&&!stopped;i++)if(!await deliverNext(pool,send))break;
  }catch{
   console.error('[monitor-agent] monitoring_cycle_unavailable');
   if(Date.now()-storageAlertAt>300000){try{await send('مقوتي لينك — تعذر اتصال وكيل المراقبة بقاعدة الرصد. يلزم فحص الخادم. لا يتضمن التنبيه بيانات مستخدمين.');storageAlertAt=Date.now();}catch{/* Next cycle retries without logging credentials or URLs. */}}
  }
  if(!stopped)await new Promise(resolve=>{const timer=setTimeout(resolve,5000);wake=()=>{clearTimeout(timer);resolve();};});
 }
 await pool.end();
}
let wake=()=>{};
process.on('SIGTERM',()=>{stopped=true;wake();});process.on('SIGINT',()=>{stopped=true;wake();});
await run();
