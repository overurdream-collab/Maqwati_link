import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {Pool} from 'pg';
import {OperationalMonitor,safeRoute} from '../src/monitoring/operational_monitor.mjs';
import {sendTelegram,deliverNext} from '../src/monitoring/telegram.mjs';

test('monitoring strips identities and query strings and Telegram failures never log a token or chat payload',async()=>{
 assert.equal(safeRoute('/v1/relationships/private-customer/operations/private-operation/decision?phone=+967739000001'),'/v1/relationships/:id/operations/:id/decision');
 assert.equal(safeRoute('/sensitive-arbitrary-private-path?token=private'),'/other');
 let payload;
 await sendTelegram({token:'123456:abcdefghijklmnopqrstuvwxyz',chatId:'-123456',text:'تنبيه تجريبي اصطناعي',fetchImpl:async(url,options)=>{assert.equal(new URL(url).hostname,'api.telegram.org');payload=JSON.parse(options.body);return {ok:true};}});
 assert.equal(payload.text,'تنبيه تجريبي اصطناعي');assert.equal(payload.parse_mode,undefined);
 await assert.rejects(()=>sendTelegram({token:'123456:abcdefghijklmnopqrstuvwxyz',chatId:'-123456',text:'test',fetchImpl:async()=>{throw new Error('SECRET token and chat');}}),e=>e.message==='Telegram delivery unavailable');
});
const url=process.env.FIN08_TEST_DATABASE_URL;
test('operational events are private metadata, duplicate uploads are idempotent, alerts coalesce and delivery recovers without touching finance',{skip:!url},async()=>{
 const pool=new Pool({connectionString:url}),release='test-'+randomUUID(),monitor=new OperationalMonitor(pool,{release});
 try{
  const actor={id:randomUUID(),role:'merchant'},event={event_id:randomUUID(),kind:'sync_failed',screen:'sync',platform:'android',release,duration_ms:1500};
  await assert.rejects(()=>monitor.clientEvent(actor,{...event,message:'private phone and amount'}),{status:422});
  assert.equal((await monitor.clientEvent(actor,event)).accepted,true);
  assert.equal((await monitor.clientEvent(actor,event)).replayed,true);
  await monitor.clientEvent(actor,{...event,event_id:randomUUID()});
  const row=(await pool.query('SELECT * FROM operational_incidents WHERE release=$1',[release])).rows[0];
  assert.equal(row.occurrences,'2');assert.equal(row.service,'flutter');assert.equal(row.route,'/client/sync');
  assert.equal(JSON.stringify(row).includes(actor.id),false);assert.equal(JSON.stringify(row).includes('private phone'),false);
  await pool.query("UPDATE operational_alert_deliveries SET next_attempt_at=clock_timestamp()+interval '1 day' WHERE incident_id<>$1",[row.id]);
  let attempts=0;
  await deliverNext(pool,async()=>{attempts++;throw new Error('network');});
  let delivery=(await pool.query('SELECT state,attempts FROM operational_alert_deliveries WHERE incident_id=$1',[row.id])).rows[0];assert.equal(delivery.state,'pending');assert.equal(delivery.attempts,1);
  await pool.query('UPDATE operational_alert_deliveries SET next_attempt_at=clock_timestamp() WHERE incident_id=$1',[row.id]);
  await deliverNext(pool,async text=>{attempts++;assert.ok(text.includes(row.id));assert.equal(text.includes(actor.id),false);});
  delivery=(await pool.query('SELECT state,attempts FROM operational_alert_deliveries WHERE incident_id=$1',[row.id])).rows[0];assert.equal(delivery.state,'sent');assert.equal(delivery.attempts,2);assert.equal(attempts,2);
  for(let i=0;i<17;i++)await monitor.clientEvent(actor,{...event,event_id:randomUUID()});
  await assert.rejects(()=>monitor.clientEvent(actor,{...event,event_id:randomUUID()}),{status:429});
 }finally{await pool.end();}
});
