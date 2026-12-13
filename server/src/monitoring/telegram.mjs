import {incidentGuidance} from './incident-guidance.mjs';
// No user-controlled URL, HTML, request body, stack trace or financial data.
export async function sendTelegram({token,chatId,text,fetchImpl=fetch}){
 if(!/^\d{5,16}:[A-Za-z0-9_-]{20,100}$/.test(token??'')||!/^(-?\d{1,20}|@[A-Za-z0-9_]{5,64})$/.test(chatId??''))throw new Error('Telegram monitoring configuration missing or invalid');
 const abort=new AbortController(),timer=setTimeout(()=>abort.abort(),8000);
 try{
  const response=await fetchImpl('https://api.telegram.org/bot'+token+'/sendMessage',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({chat_id:chatId,text:String(text).slice(0,3500),disable_web_page_preview:true}),signal:abort.signal});
  if(!response.ok)throw new Error('Telegram delivery unavailable');
  // Do not parse/log the response: it may contain chat identity or message data.
 }catch{throw new Error('Telegram delivery unavailable');}finally{clearTimeout(timer);}
}
export function incidentMessage(row){
 const guidance=incidentGuidance(row);
 const lines=[
  `مقوتي لينك | ${guidance.service}`,
  `المؤكد: ${guidance.observed}.`,
  `الأثر: ${guidance.impact}`,
  `الآن: ${guidance.action}`,
 ];
 const seen = row.first_seen == null ? null : new Date(row.first_seen);
 if(seen && Number.isFinite(seen.getTime())){
  const time = new Intl.DateTimeFormat('ar-YE',{timeZone:'Asia/Aden',dateStyle:'short',timeStyle:'medium'}).format(seen);
  lines.push(`وقت أول رصد: ${time} (اليمن)`);
 }
 if(Number.isSafeInteger(Number(row.occurrences))&&Number(row.occurrences)>0)
  lines.push(`التكرار: ${Number(row.occurrences)}`);
 if(/^[a-f0-9-]{36}$/i.test(row.id??''))lines.push(`مرجع البلاغ: ${row.id}`);
 return lines.join('\n');
}
export async function deliverNext(pool,send){
 const db=await pool.connect();let row;
 try{
  await db.query('BEGIN');
  row=(await db.query(`SELECT i.* FROM operational_alert_deliveries d JOIN operational_incidents i ON i.id=d.incident_id WHERE d.state<>'sent' AND d.next_attempt_at<=clock_timestamp() AND (d.lease_until IS NULL OR d.lease_until<clock_timestamp()) ORDER BY CASE WHEN i.service='admin' OR i.kind='service_unavailable' THEN 0 ELSE 1 END, d.next_attempt_at FOR UPDATE OF d SKIP LOCKED LIMIT 1`)).rows[0];
  if(!row){await db.query('COMMIT');return false;}
  await db.query("UPDATE operational_alert_deliveries SET state='sending',attempts=attempts+1,lease_until=clock_timestamp()+interval '30 seconds' WHERE incident_id=$1",[row.id]);await db.query('COMMIT');
 }catch(e){await db.query('ROLLBACK');throw e;}finally{db.release();}
 try{await send(incidentMessage(row));await pool.query("UPDATE operational_alert_deliveries SET state='sent',sent_at=clock_timestamp(),lease_until=NULL WHERE incident_id=$1",[row.id]);}
 catch{await pool.query("UPDATE operational_alert_deliveries SET state='pending',lease_until=NULL,next_attempt_at=clock_timestamp()+LEAST(300,5*power(2,LEAST(attempts,6))) * interval '1 second' WHERE incident_id=$1",[row.id]);}
 return true;
}
