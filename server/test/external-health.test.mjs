import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {probe, publicHealthUrl, updateHealth} from '../src/monitoring/external-health.mjs';

const url=publicHealthUrl('https://app.example.com/healthz');
const response=(status,body,mime='application/json')=>new Response(body,{
  status,headers:{'content-type':mime},
});
test('only the external HTTPS readiness URL is accepted',()=>{
  for(const input of ['http://app.example.com/healthz','https://app.example.com/admin',
    'https://user@app.example.com/healthz','https://app.example.com/healthz?token=x',
    'https://127.0.0.1/healthz','https://gateway.internal/healthz'])
    assert.throws(()=>publicHealthUrl(input));
});
test('readiness distinguishes 503, HTML maintenance, wrong JSON and DNS errors',async()=>{
  const run=(value)=>probe(url,{fetchImpl:async()=>value});
  assert.deepEqual(await run(response(200,'{"status":"ready"}')),{ok:true});
  assert.deepEqual(await run(response(503,'{}')),{ok:false,reason:'http'});
  assert.deepEqual(await run(response(200,'<maintenance>','text/html')),{ok:false,reason:'unexpected'});
  assert.deepEqual(await run(response(200,'{"status":"unavailable"}')),{ok:false,reason:'unexpected'});
  assert.deepEqual(await run(response(200,'x'.repeat(2200))),{ok:false,reason:'unexpected'});
  assert.deepEqual(await probe(url,{fetchImpl:async()=>{throw new Error('ignored',{cause:{code:'ENOTFOUND'}});}}),
    {ok:false,reason:'dns'});
});
test('brief interruptions are ignored, outage and recovery are sent once, delivery failures are retried',async()=>{
  let state={failures:0,successes:0,announcedDown:false};
  const notices=[];
  const send=async notice=>{notices.push(notice);};
  const step=async(ok, sendImpl=send)=>{
    const r=await updateHealth(state,{ok,reason:'unreachable'},sendImpl);
    state=JSON.parse(JSON.stringify(r.state));
    return r;
  };
  await step(false);
  await step(true);
  await step(false);
  await step(false);
  assert.deepEqual(notices,[]);
  assert.equal((await step(false,async()=>{throw Error('offline');})).retry,true);
  assert.equal((await step(false)).sent,'outage');
  await step(false);
  await step(true);
  assert.equal(notices.length,1);
  assert.equal((await step(true)).sent,'recovery');
  await step(true);
  assert.equal(notices.length,2);
});

test('real local endpoint goes down and recovers without access to a database',async()=>{
  const server=createServer((_,res)=>res.writeHead(200,{'content-type':'application/json'})
    .end('{"status":"ready"}'));
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const port=server.address().port;
  const fetchImpl=(_,options)=>fetch('http://127.0.0.1:'+port+'/healthz',options);
  const notices=[];
  const send=async text=>{notices.push(text);};
  let state={failures:0,successes:0,announcedDown:false};
  const step=async()=>{state=(await updateHealth(state, await probe(url,{fetchImpl}), send)).state;};
  try {
    await step();
    assert.equal(state.successes,1);
    server.closeAllConnections();
    await new Promise(resolve=>server.close(resolve));
    for(let i=0;i<3;i++) await step();
    assert.equal(state.announcedDown,true);
    server.listen(port,'127.0.0.1');
    await once(server,'listening');
    await step();
    await step();
    assert.equal(state.announcedDown,false);
    assert.equal(notices.length,2);
  } finally {
    if(server.listening){server.closeAllConnections();await new Promise(resolve=>server.close(resolve));}
  }
});
