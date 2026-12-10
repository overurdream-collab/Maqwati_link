import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {Pool} from 'pg';
import {Fin08Store} from '../src/store.mjs';
import {createApi} from '../src/http.mjs';

const url=process.env.FIN08_TEST_DATABASE_URL;
test('merchant receipts post once with merchant attribution and never authorize a debt or a customer payment',{skip:!url},async()=>{
  const pool=new Pool({connectionString:url});
  const store=new Fin08Store(pool,{cursorSecret:'merchant-receipt-isolated-tests-strong-secret'});
  const merchant={id:randomUUID(),role:'merchant'};
  const customer={id:randomUUID(),role:'customer'};
  const foreign={id:randomUUID(),role:'merchant'};
  const identity={id:'merchant-receipt-synthetic-identity',role:'identity_service'};
  const actors=new Map([merchant,customer,foreign].map(x=>[x.id,x]));
  const phone='+96773'+String(Math.floor(Math.random()*1e7)).padStart(7,'0');
  const api=createApi({store,verify:header=>actors.get(header?.slice(7))});
  try{
    await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
    const base='http://127.0.0.1:'+api.address().port;
    const request=async (actor,path,body,key=randomUUID())=>{
      const res=await fetch(base+path,{method:'POST',headers:{
        authorization:'Bearer '+actor.id,'content-type':'application/json','idempotency-key':key,
      },body:JSON.stringify(body)});
      return {status:res.status,body:await res.json()};
    };
    await store.onboardMerchant(identity,{merchant_id:merchant.id,verified_display_name:'Receipt test merchant'});
    const contact=await store.createContact(merchant,{name:'Receipt test contact',phone});
    const legacy=(amount,unit)=>({contact_id:contact.id,amount,currency:unit,type:'payment'});
    const payment=(amount,unit)=>({amount,currency:unit,type:'payment'});
    const legacyPath='/v1/merchant/claims';
    const oldKey=randomUUID();
    const offApp=await request(merchant,legacyPath,legacy('2','YER'),oldKey);
    assert.equal(offApp.status,201);
    assert.equal(offApp.body.ledger_posted,false);
    await store.verifyPhone(identity,{customer_id:customer.id,phone,proof_reference:randomUUID()});
    const rel=(await store.listCustomerRelationships(customer,{})).items[0];
    const linkedPath='/v1/relationships/'+rel.relationship_id+'/operations';
    assert.equal((await request(merchant,linkedPath,payment('1','YER'))).status,409);
    const pending=await request(merchant,legacyPath,legacy('3','YER'));
    assert.equal(pending.body.ledger_posted,false);
    await store.decideRelationship(customer,rel.relationship_id,{decision:'accept'});
    assert.equal((await request(merchant,legacyPath,legacy('2','YER'),oldKey)).body.ledger_posted,false);
    assert.equal((await store.claimsInbox(customer,{})).items.find(x=>x.claim_id===pending.body.id).stage,'awaiting_review');
    assert.equal((await request(foreign,legacyPath,legacy('3','YER'))).status,404);

    const debt=await request(merchant,linkedPath,{...payment('25','YER'),type:'debt'});
    assert.equal(debt.body.status,'pending');
    await assert.rejects(()=>pool.query(
      "INSERT INTO customer_claim_decisions(claim_id,merchant_id,customer_id,decision,approval_method) SELECT id,merchant_id,$2,'reject','merchant_receipt' FROM merchant_claims WHERE id=$1",
      [pending.body.id,customer.id]),{code:'23514'});

    const legacyKey=randomUUID();
    const [one,two]=await Promise.all([
      request(merchant,legacyPath,legacy('7.0001','YER'),legacyKey),
      request(merchant,legacyPath,legacy('7.0001','YER'),legacyKey),
    ]);
    assert.deepEqual([one.status,two.status].sort(),[200,201]);
    assert.equal(one.body.id,two.body.id);
    for(const {body} of [one,two]){
      assert.equal(body.approval_method,'merchant_receipt');
      assert.equal(body.ledger_posted,true);
    }
    await assert.rejects(()=>store.decideClaim(customer,one.body.id,{decision:'accept'}),{status:409});
    await assert.rejects(()=>store.batch.decideHistoricalClaims(customer,{decisions:[{id:one.body.id,decision:'accept'}]}),{status:409});
    assert.equal((await store.claimsInbox(customer,{})).items.find(x=>x.claim_id===one.body.id).stage,'approved');
    assert.equal((await request(merchant,legacyPath,legacy('9','YER'),legacyKey)).status,409);

    const operationBody={...payment('4.0002','SAR'),occurred_at:'2026-01-02T15:30:00.000Z',client_operation_id:randomUUID()};
    const opKey=randomUUID(),op=await request(merchant,linkedPath,operationBody,opKey);
    assert.equal(op.status,201);
    assert.equal(op.body.status,'approved');
    assert.equal(op.body.approval_method,'merchant_receipt');
    assert.equal(op.body.ledger_posted,true);
    const replay=await request(merchant,linkedPath,operationBody,opKey);
    assert.equal(replay.status,200);
    assert.equal(replay.body.approval_method,'merchant_receipt');
    assert.equal(replay.body.ledger_posted,true);
    await assert.rejects(()=>store.ledger.decideOperation(customer,rel.relationship_id,op.body.operation_id,{decision:'reject'}),{status:409});
    const customerSend=await request(customer,linkedPath,payment('5','USD'));
    assert.equal(customerSend.body.status,'pending');
    assert.equal(customerSend.body.ledger_posted,false);

    const {rows}=await pool.query('SELECT source_claim_id,source_operation_id,amount::text,currency FROM financial_movements WHERE relationship_id=$1 ORDER BY currency',[rel.relationship_id]);
    assert.deepEqual(rows,[
      {source_claim_id:null,source_operation_id:operationBody.client_operation_id,amount:'4.0002',currency:'SAR'},
      {source_claim_id:one.body.id,source_operation_id:null,amount:'7.0001',currency:'YER'},
    ]);
    const saved=(await pool.query('SELECT decided_by,auto_policy_version,occurred_at FROM relationship_operations WHERE id=$1',[op.body.operation_id])).rows[0];
    assert.equal(saved.decided_by,merchant.id);
    assert.equal(saved.auto_policy_version,null);
    assert.equal(saved.occurred_at.toISOString(),operationBody.occurred_at);
    const audit=await pool.query("SELECT actor_id FROM fin08_audit_events WHERE action='merchant_confirmed_payment_receipt' AND entity_id=ANY($1::text[])",[[one.body.id,op.body.operation_id]]);
    assert.deepEqual(audit.rows.map(x=>x.actor_id),[merchant.id,merchant.id]);
    for(const actor of [merchant,customer]){
      const balances=(await store.ledger.balances(actor,rel.relationship_id)).currencies;
      for(const [unit,balance] of [['YER','-7.0001'],['SAR','-4.0002'],['USD','0.0000']]){
        assert.equal(balances.find(x=>x.currency===unit).balance,balance);
      }
    }
  }finally{
    api.closeAllConnections();
    if(api.listening)await new Promise(resolve=>api.close(resolve));
    await pool.end();
  }
});
