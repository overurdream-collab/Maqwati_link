import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import test from 'node:test';
import { Pool } from 'pg';
import { Fin08Store } from '../src/store.mjs';
import { rejectionReason } from '../src/rejection_reason.mjs';

test('reason validation preserves legacy callers while rejecting invalid supplied text',
  () => {
    assert.equal(rejectionReason({},'reject'),null);
    assert.equal(rejectionReason({reason:'  مبلغ مختلف  '},'reject'),'مبلغ مختلف');
    for (const reason of ['', '  ', 'a', 'x'.repeat(501), null, 42])
      assert.throws(() => rejectionReason({reason},'reject'),{status:422});
    assert.throws(() => rejectionReason({reason:'Unexpected reason'},'accept'),{status:422});
  });

const url = process.env.FIN08_TEST_DATABASE_URL;
test('verified rejection reasons are atomic, scoped, immutable on replay and never post funds', {skip:!url}, async () => {
  const pool = new Pool({connectionString:url});
  const store = new Fin08Store(pool,{cursorSecret:'isolated-reason-review-cursor-secret'});
  const m = {id:randomUUID(),role:'merchant'}, c={id:randomUUID(),role:'customer'};
  const other = {id:randomUUID(),role:'customer'};
  const identity = {id:'test-verified-proof',role:'identity_service'};
  async function relationshipFor(customer) {
    const phone = '+9677' + String(BigInt('0x'+customer.id.replaceAll('-','').slice(0,12))%100000000n).padStart(8,'0');
    const contact=await store.createContact(m,{name:'Synthetic buyer',phone});
    await store.verifyPhone(identity,{customer_id:customer.id,phone,proof_reference:randomUUID()});
    const link=await store.requestRelationship(m,{contact_id:contact.id});
    return { contact:contact.id, link:link.relationship_id };
  }
  const reason = 'المبلغ لا يطابق الطلب التجريبي';
  async function assertRecorded(entity,id,actor,call) {
    await assert.rejects(call({decision:'reject',reason:'  '}),{status:422});
    const result=await call({decision:'reject',reason:'  '+reason+'  '});
    assert.equal(result.rejection_reason_recorded,true);
    const replay=await call({decision:'reject',reason});
    assert.equal(replay.rejection_reason_recorded,true);
    await assert.rejects(call({decision:'reject',reason:'سبب آخر للتكرار'}),{status:409});
    const {rows}=await pool.query(`SELECT actor_id,metadata->>'decision_rejection_reason' AS reason
      FROM fin08_audit_events WHERE entity_type=$1 AND entity_id=$2
        AND metadata ? 'decision_rejection_reason'`,[entity,id]);
    assert.deepEqual(rows,[{actor_id:actor.id,reason}]);
  }
  try {
    await store.onboardMerchant(identity,{merchant_id:m.id,verified_display_name:'Synthetic merchant'});
    const declined=await relationshipFor(other);
    await assert.rejects(store.decideRelationship(c,declined.link,{decision:'reject',reason}),{status:404});
    await assertRecorded('relationship',declined.link,other,b=>store.decideRelationship(other,declined.link,b));
    const pair=await relationshipFor(c);
    await store.decideRelationship(c,pair.link,{decision:'accept'});
    const historical=await store.createClaim(m,{contact_id:pair.contact,type:'debt',amount:'12.0001',currency:'USD'},randomUUID());
    const claimId=historical.claim.id;
    await assertRecorded('merchant_claim',claimId,c,b=>store.decideClaim(c,claimId,b));
    const op=await store.ledger.createOperation(c,pair.link,{type:'payment',amount:'4.0001',currency:'SAR'},randomUUID());
    await assertRecorded('operation',op.operation_id,m,b=>store.ledger.decideOperation(m,pair.link,op.operation_id,b));
    const debt=await store.ledger.createOperation(m,pair.link,{type:'debt',amount:'7.0001',currency:'YER'},randomUUID());
    const proposal=await store.amendments.requestOperation(c,pair.link,debt.operation_id,{
      proposed_amount:'6.0001',reason:'طلب تعديل تجريبي',
    },randomUUID());
    await assertRecorded('financial_amendment',proposal.amendment_id,m,b=>store.amendments.decideMerchant(m,proposal.amendment_id,b));
    assert.equal((await pool.query('SELECT count(*)::int n FROM financial_movements WHERE merchant_id=$1',[m.id])).rows[0].n,0);
  } finally { await store.financialCycle.close(); await pool.end(); }
});
