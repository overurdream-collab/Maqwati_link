import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {randomInt,randomUUID} from 'node:crypto';
import {Pool} from 'pg';
import {Fin08Store} from '../src/store.mjs';
import {createApi} from '../src/http.mjs';

const url=process.env.FIN08_TEST_DATABASE_URL;
test('merchant creates contact; invite only for a phone without verified account', {skip:!url}, async()=>{
  const pool=new Pool({connectionString:url});
  const store=new Fin08Store(pool,{cursorSecret:randomUUID()+randomUUID()});
  const merchant={id:randomUUID(),role:'merchant'};
  const customer={id:randomUUID(),role:'customer'};
  const later={id:randomUUID(),role:'customer'};
  const issuer={id:'synthetic-invite-issuer',role:'identity_service'};
  const server=createApi({store,verify:header=>({'Bearer fixture':merchant,'Bearer customer':customer,'Bearer later':later})[header]??null});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const origin='http://127.0.0.1:'+server.address().port;
  const inbox=async who=>{
    const r=await fetch(origin+'/v1/notifications/inbox',{headers:{authorization:'Bearer '+who}});
    assert.equal(r.status,200);
    return (await r.json()).items;
  };
  const makePhone=()=>'+96773'+String(randomInt(10000000)).padStart(7,'0');
  const create=async (phone, local=undefined)=>{
    const response=await fetch(origin+'/v1/merchant/contacts',{
      method:'POST',headers:{authorization:'Bearer fixture','content-type':'application/json'},
      body:JSON.stringify({name:'Synthetic client',phone,client_contact_id:local}),
    });
    assert.ok(response.ok);
    return response.json();
  };
  try {
    await store.onboardMerchant(issuer,{merchant_id:merchant.id,verified_display_name:'Synthetic merchant'});
    const unregistered=makePhone();
    const local=randomUUID();
    const outside=await create(unregistered,local);
    assert.equal(outside.has_verified_app_account,false);
    const replay=await create(unregistered,local);
    assert.equal(replay.id,outside.id);
    assert.equal(replay.has_verified_app_account,undefined);
    assert.deepEqual(await inbox('later'),[]);
    await store.verifyPhone(issuer,{customer_id:later.id,phone:unregistered,proof_reference:randomUUID()});
    const lateRequest=(await pool.query(
      'SELECT id,status FROM merchant_relationships WHERE merchant_id=$1 AND contact_id=$2',[merchant.id,outside.id]
    )).rows;
    assert.equal(lateRequest.length,1);
    assert.equal(lateRequest[0].status,'pending');
    assert.equal((await inbox('later')).filter(item=>item.id==='relationship:'+lateRequest[0].id+':pending').length,1);
    const registered=makePhone();
    await store.verifyPhone(issuer,{customer_id:customer.id,phone:registered,proof_reference:randomUUID()});
    const inside=await create(registered);
    assert.equal(inside.has_verified_app_account,true);
    assert.equal(inside.customer_id,undefined);
    assert.equal(inside.proof_reference,undefined);
    const relation=(await pool.query('SELECT id,status FROM merchant_relationships WHERE merchant_id=$1 AND contact_id=$2',[merchant.id,inside.id])).rows;
    assert.equal(relation.length,1);
    assert.equal(relation[0].status,'pending');
    assert.equal((await inbox('customer')).filter(item=>item.id==='relationship:'+relation[0].id+':pending').length,1);
    const postings=(await pool.query('SELECT COUNT(*)::int n FROM financial_movements WHERE merchant_id=$1',[merchant.id])).rows;
    assert.deepEqual(postings,[{n:0}]);
  } finally {
    server.closeAllConnections();
    await new Promise(resolve=>server.close(resolve));
    await store.financialCycle.close();
    await pool.end();
  }
});
