import {ApiError} from './validation.mjs';
// One LISTEN connection per process. Durable account cursors, not NOTIFY, are
// the source of truth. Idle listeners are bounded and abortable.
export class FinancialSignals {
 constructor(pool,{maxWaiters=10000,maxPerAccount=4}={}){
  this.pool=pool;this.maxWaiters=maxWaiters;this.maxPerAccount=maxPerAccount;
  this.waiters=new Map();this.waiterCount=0;this.client=null;this.connecting=null;this.closed=false;this.releaseListener=null;
 }
 async connect(){
  if(this.closed||this.client)return;
  if(this.connecting)return this.connecting;
  this.connecting=(async()=>{
   const client=await this.pool.connect();let released=false;
   const release=(destroy=false)=>{
    if(released)return;released=true;
    client.removeListener('notification',notification);client.removeListener('error',failed);client.removeListener('end',failed);
    if(this.client===client){this.client=null;this.releaseListener=null;}
    client.release(destroy);
   };
   const failed=()=>{release(true);this.wakeAll();};
   const notification=msg=>{if(msg.channel==='financial_commits')for(const done of [...(this.waiters.get(msg.payload)||[])])done();};
   client.on('notification',notification);client.on('error',failed);client.on('end',failed);
   try{
    await client.query('LISTEN financial_commits');
    if(this.closed){await client.query('UNLISTEN financial_commits');release();return;}
    this.client=client;this.releaseListener=release;
   }catch(e){release(true);throw e;}
  })().finally(()=>{this.connecting=null;});
  return this.connecting;
 }
 wakeAll(){for(const set of this.waiters.values())for(const done of [...set])done();}
 assertCapacity(key){if(this.waiterCount>=this.maxWaiters||(this.waiters.get(key)?.size??0)>=this.maxPerAccount)throw new ApiError(429,'sync_capacity','Too many financial sync connections');}
 async subscribe(key,ms,signal){
  this.assertCapacity(key);await this.connect();this.assertCapacity(key);
  if(this.closed||signal?.aborted)return {promise:Promise.resolve(),cancel(){}};
  let finish,finished=false;
  const promise=new Promise(resolve=>{
   const timer=setTimeout(()=>finish(),ms);
   const done=()=>{if(finished)return;finished=true;this.waiterCount--;clearTimeout(timer);signal?.removeEventListener('abort',done);const set=this.waiters.get(key);set?.delete(done);if(!set?.size)this.waiters.delete(key);resolve();};
   this.waiterCount++;finish=done;signal?.addEventListener('abort',done,{once:true});
   if(!this.waiters.has(key))this.waiters.set(key,new Set());this.waiters.get(key).add(done);
  });
  return {promise,cancel:()=>finish()};
 }
 async close(){
  this.closed=true;this.wakeAll();
  try{await this.connecting;}catch{/* A failed connection has already released itself. */}
  const client=this.client,release=this.releaseListener;
  if(client){try{await client.query('UNLISTEN financial_commits');}finally{release();}}
 }
}
