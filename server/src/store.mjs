import { rejectionReason, reasonAudit, reasonReceipt, assertSameRejectionReason } from './rejection_reason.mjs';
import { FinancialCycleService } from './financial_cycle.mjs';
import { EngagementService } from './engagement.mjs';
import { StaffService } from './staff.mjs';
import { actorContext } from './actor_context.mjs';
import { reserveUsage } from './subscription_limits.mjs';
import { SubscriptionService } from './subscriptions.mjs';
import { randomUUID,createHash } from 'node:crypto';
import { listMerchantContacts, listMerchantContactClaims } from './merchant_read.mjs';
import { listCustomerRelationships } from './customer_relationships.mjs';
import { listMerchantRelationships } from './merchant_relationships.mjs';
import { FinancialLedgerService,occurredAt } from './ledger.mjs';
import { Fin14BatchService } from './batch.mjs';
import { Fin15AmendmentService } from './amendments.mjs';
import { Fin16CreditService } from './credit_limits.mjs';
import { Fin17SettlementService } from './settlements.mjs';
import { BookingService } from './bookings.mjs';
import { StorefrontService } from './storefront.mjs';
import { ApiError, assertText, claimDigest, currency, decision, idempotencyKey, money, normalizePhone, page, uuid, encodeCursor, decodeCursor } from './validation.mjs';

const conflict = (message) => new ApiError(409, 'conflict', message);
const missing = () => new ApiError(404, 'not_found', 'Not found');

// Verified match evidence is required on EVERY disclosure/decision/posting.
// Even a previously issued link becomes unusable when phone evidence is
// revoked or conflicting accounts now claim the same phone number.
const verifiedJoin = `
  JOIN verified_contact_links vl ON vl.merchant_id = c.merchant_id AND vl.contact_id = c.id
  JOIN customer_phone_evidence ev ON ev.proof_reference = vl.proof_reference
    AND ev.customer_id = vl.customer_id AND ev.normalized_phone = c.normalized_phone
    AND ev.revoked_at IS NULL
  AND (SELECT COUNT(DISTINCT e.customer_id) FROM customer_phone_evidence e
       WHERE e.normalized_phone = c.normalized_phone AND e.revoked_at IS NULL) = 1`;

export class Fin08Store {
  constructor(pool, { cursorSecret, now,privacySecret }) {
    if (!cursorSecret || cursorSecret.length < 32) throw new Error('CURSOR_SECRET must have at least 32 characters');
    this.pool = pool;
    this.financialCycle=new FinancialCycleService(this);
    if(privacySecret!==undefined&&!/^[a-f0-9]{64}$/i.test(privacySecret))throw new Error('ENGAGEMENT_PRIVACY_KEY must be 32 random bytes in hexadecimal');
    this.privacySecret=privacySecret;
    this.engagement=new EngagementService(this);
    this.subscriptions = new SubscriptionService(this);
    this.staff = new StaffService(this);
    this.cursorSecret = cursorSecret;
    this.now = typeof now === 'function' ? now : () => new Date();
    this.ledger = new FinancialLedgerService(this);
    this.batch = new Fin14BatchService(this);
    this.amendments = new Fin15AmendmentService(this);
    this.credit = new Fin16CreditService(this);
    this.settlements = new Fin17SettlementService(this);
    this.bookings = new BookingService(this);
    this.storefront = new StorefrontService(this);
  }
  async tx(fn, {repeatableRead=false}={}) {
    const c = await this.pool.connect();
    try {
      await c.query(repeatableRead?'BEGIN ISOLATION LEVEL REPEATABLE READ':'BEGIN');
      const context=actorContext.getStore();
      if(context?.staff)await this.staff.recheck(c,context);
      if(context?.principalId)await c.query("SELECT set_config('maqwati.executor',$1,true)",[context.principalId]);
      const out = await fn(c);
      if(context?.staff)await c.query('INSERT INTO staff_activity(id,merchant_id,membership_id,actor_id,method,route,outcome) VALUES($1,$2,$3,$4,$5,$6,$7)',[randomUUID(),context.ownerId,context.staff.id,context.principalId,context.method,context.path,'completed_transaction']);
      await c.query('COMMIT');
      return out;
    } catch (err) {
      await c.query('ROLLBACK');
      if (err.code === '23505') throw conflict('An entry with these identifiers already exists');
      if (err.code === '23503') throw missing();
      throw err;
    } finally { c.release(); }
  }
  async lockPhone(c, phone) {
    // Prevent a registration/contact-create race from missing each other's
    // uncommitted row, leaving historical merchant requests undelivered.
    await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))',
      [`fin08-phone:${phone}`]);
  }
  async lockRelationshipPair(c, merchantId, customerId) {
    // Phone ownership and pair consent use the same lock order in every write.
    // This prevents a concurrent proof revocation racing a financial posting.
    const phones=(await c.query(`SELECT DISTINCT c.normalized_phone FROM merchant_contacts c
      JOIN merchant_relationships r ON r.contact_id=c.id AND r.merchant_id=c.merchant_id
      WHERE r.merchant_id=$1 AND r.customer_id=$2 ORDER BY c.normalized_phone`,[merchantId,customerId])).rows;
    for(const row of phones)await this.lockPhone(c,row.normalized_phone);
    await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))',
      [`fin08:${merchantId}:${customerId}`]);
  }
  async audit(c, actorId, entityType, entityId, action, metadata = {}) {
    await c.query(`INSERT INTO fin08_audit_events
      (id,actor_id,entity_type,entity_id,action,metadata) VALUES($1,$2,$3,$4,$5,$6::jsonb)`,
      [randomUUID(), actorContext.getStore()?.principalId??actorId, entityType, String(entityId), action, JSON.stringify(metadata)]);
  }
  async subscriptionProfile(db,subject,role,body){
    if(body.registered_at===undefined)return;
    const date=new Date(body.registered_at);
    if(Number.isNaN(date.getTime())||date.getTime()>Date.now()+60000)throw new ApiError(422,'invalid_input','Invalid registration timestamp');
    const name=body.account_name==null?null:assertText(body.account_name,'account_name',160);
    await db.query('INSERT INTO subscription_account_profiles(subject,account_type,account_name,registered_at,phone) VALUES($1,$2,$3,$4,$5) ON CONFLICT(subject,account_type) DO UPDATE SET phone=COALESCE(subscription_account_profiles.phone,EXCLUDED.phone)',[subject,role,name,date,body.phone?normalizePhone(body.phone):null]);
  }
  async onboardMerchant(actor, body) {
    const merchantId = assertText(body.merchant_id, 'merchant_id', 200);
    const name = assertText(body.verified_display_name, 'verified_display_name', 160);
    if (name.length < 2) throw new ApiError(422, 'invalid_input', 'Merchant display name is too short');
    return this.tx(async c => {
      await c.query(`INSERT INTO merchant_profiles(merchant_id,verified_display_name) VALUES($1,$2)
        ON CONFLICT (merchant_id) DO UPDATE SET verified_display_name=EXCLUDED.verified_display_name`,[merchantId,name]);
      await this.subscriptionProfile(c,merchantId,'merchant',body);
      await this.audit(c, actor.id, 'merchant', merchantId, 'verified_profile_upserted');
      return { merchant_id: merchantId, verified_display_name: name };
    });
  }
  async editContact(actor,id,body){
    const name=assertText(body.name,'name',160);if(name.length<2)throw new ApiError(422,'invalid_input','Contact name too short');
    return this.tx(async db=>{const before=(await db.query('SELECT id,display_name FROM merchant_contacts WHERE id=$1 AND merchant_id=$2 FOR UPDATE',[uuid(id,'contact_id'),actor.id])).rows[0];if(!before)throw missing();await db.query('UPDATE merchant_contacts SET display_name=$3 WHERE id=$1 AND merchant_id=$2',[id,actor.id,name]);await this.audit(db,actor.id,'merchant_contact',id,'name.updated',{before:before.display_name,after:name});return {id,name};});
  }
  async createContact(actor, body) {
    const displayName = assertText(body.name, 'name', 160);
    if (displayName.length < 2) throw new ApiError(422, 'invalid_input', 'Contact name is too short');
    const phone = normalizePhone(body.phone);
    return this.tx(async c => {
      await this.lockPhone(c,phone);
      if(body.client_contact_id!=null){
        const localId=uuid(body.client_contact_id,'client_contact_id');
        const existing=(await c.query('SELECT id,display_name AS name,normalized_phone AS phone,created_at FROM merchant_contacts WHERE merchant_id=$1 AND (id=$2 OR normalized_phone=$3)',[actor.id,localId,phone])).rows;
        const byId=existing.find(r=>r.id===localId);if(byId&&byId.phone!==phone)throw conflict('Client contact identity reused with a different phone');
        if(existing.length)return {...existing[0],replayed:true};
      }
      await reserveUsage(c,actor,'customers',1,{stock:true});
      const id = body.client_contact_id==null?randomUUID():uuid(body.client_contact_id,'client_contact_id');
      const {rows} = await c.query(`INSERT INTO merchant_contacts(id,merchant_id,display_name,normalized_phone)
        VALUES($1,$2,$3,$4) RETURNING id,display_name AS name,normalized_phone AS phone,created_at`,[id,actor.id,displayName,phone]);
      await this.reconcilePhone(c, phone);
      await this.audit(c, actor.id, 'merchant_contact', id, 'created');
      return rows[0];
    });
  }
  async reconcilePhone(c, phone, {requestMerchant,requestCustomer}={}) {
    // An owner change is NEVER automatic. Refresh a stale proof only when the
    // same verified customer remains the sole current owner of this number.
    await c.query(`INSERT INTO verified_contact_links(merchant_id,contact_id,customer_id,proof_reference)
      SELECT mc.merchant_id,mc.id,MIN(e.customer_id),MIN(e.proof_reference)
      FROM merchant_contacts mc JOIN customer_phone_evidence e
      ON e.normalized_phone=mc.normalized_phone AND e.revoked_at IS NULL
      WHERE mc.normalized_phone=$1
      GROUP BY mc.merchant_id,mc.id
      HAVING COUNT(DISTINCT e.customer_id)=1
      ON CONFLICT (merchant_id,contact_id) DO UPDATE
        SET proof_reference=EXCLUDED.proof_reference,linked_at=now()
        WHERE verified_contact_links.customer_id=EXCLUDED.customer_id
          AND NOT EXISTS (
            SELECT 1 FROM customer_phone_evidence old
            WHERE old.proof_reference=verified_contact_links.proof_reference
              AND old.revoked_at IS NULL
          )`,[phone]);
    await this.queueVerifiedRelationships(c,phone,{requestMerchant,requestCustomer});
  }
  async queueVerifiedRelationships(c, phone, {requestMerchant,requestCustomer}={}) {
    // Merchant's saved contact is its unilateral invitation; verification
    // creates a PENDING relationship request automatically, never approval.
    // No invitation is created for disputed phone ownership.
    const {rows}=await c.query(`
      SELECT mc.merchant_id,mc.id AS contact_id,vl.customer_id
      FROM merchant_contacts mc
      JOIN verified_contact_links vl ON vl.merchant_id=mc.merchant_id AND vl.contact_id=mc.id
      JOIN customer_phone_evidence ev ON ev.proof_reference=vl.proof_reference
        AND ev.customer_id=vl.customer_id AND ev.normalized_phone=mc.normalized_phone
        AND ev.revoked_at IS NULL
      WHERE mc.normalized_phone=$1
        AND (SELECT COUNT(DISTINCT owner.customer_id)
             FROM customer_phone_evidence owner
             WHERE owner.normalized_phone=$1 AND owner.revoked_at IS NULL)=1`,[phone]);
    for(const row of rows){
      const saved=await c.query(`INSERT INTO merchant_relationships
        (id,merchant_id,customer_id,contact_id,created_by_role)
        VALUES($1,$2,$3,$4,$5)
        ON CONFLICT (merchant_id,customer_id) DO NOTHING RETURNING id`,
        [randomUUID(),row.merchant_id,row.customer_id,row.contact_id,row.merchant_id===requestMerchant&&row.customer_id===requestCustomer?'customer':'merchant']);
      if(saved.rowCount){
        await this.audit(c,row.merchant_id,'relationship',saved.rows[0].id,
          row.merchant_id===requestMerchant&&row.customer_id===requestCustomer?'customer_requested_relationship':'merchant_private_contact_invitation_delivered_pending');
      }
    }
  }

  async createClaim(actor, body, requestKey) {
    if(actor.role!=='merchant')throw new ApiError(403,'forbidden','Only merchants create claims');
    const contactId = uuid(body.contact_id, 'contact_id');
    const amount = money(body.amount);
    const unit = currency(body.currency);
    const type = body.type ?? 'debt';
    if(type !== 'debt' && type !== 'payment') throw new ApiError(422,'invalid_input','type must be debt or payment');
    const description = body.description == null ? null : assertText(body.description, 'description', 500);
    const key = idempotencyKey(requestKey);
    const recorded=occurredAt(body.occurred_at);
    const clientId=body.client_operation_id==null?null:uuid(body.client_operation_id,'client_operation_id');
    const originalHash=claimDigest({contactId,amount,currency:unit,description,type});
    const hash=recorded||clientId?createHash('sha256').update(JSON.stringify([originalHash,recorded,clientId])).digest('hex'):originalHash;
    return this.tx(async c => {
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1::text,0))',[`financial-request:claim:${actor.id}:${key}`]);
      const contact = await c.query('SELECT id FROM merchant_contacts WHERE id=$1 AND merchant_id=$2',[contactId,actor.id]);
      if (!contact.rowCount) throw missing();
      // Idempotency replay must remain valid even if a later credit policy
      // blocks *new* requests. Never change the fate of a saved claim.
      const replayClaim=async ()=>{
        const {rows:[saved]}=await c.query(
          'SELECT cl.id,cl.contact_id,cl.amount::text,cl.currency,cl.description,cl.operation_type AS type,cl.created_at,cl.occurred_at,cl.request_digest,'+
          'd.approval_method,fm.id AS movement_id FROM merchant_claims cl '+
          'LEFT JOIN customer_claim_decisions d ON d.claim_id=cl.id LEFT JOIN financial_movements fm ON fm.source_claim_id=cl.id '+
          'WHERE cl.merchant_id=$1 AND cl.idempotency_key=$2',[actor.id,key]);
        if(!saved)return null;
        if(saved.request_digest!==hash)throw conflict('Idempotency-Key already used with different content');
        const {request_digest:omitted,approval_method,movement_id,...claim}=saved;
        return {claim,replayed:true,approval_method:approval_method??'manual',ledger_posted:movement_id!=null};
      };
      const prior=await replayClaim();
      if(prior)return prior;
      let creditWarning=null,delegation=null,receiptCustomer=null;
      // A linked contact uses the same pair/phone lock as the relationship
      // ledger; an off-app or pending relationship cannot post right away.
      const active=await c.query([
        'SELECT id,customer_id FROM merchant_relationships',
        'WHERE merchant_id=$1 AND contact_id=$2',
        "AND status IN ('pending','approved')",
        'ORDER BY created_at DESC,id DESC LIMIT 2'
      ].join(' '),[actor.id,contactId]);
      if(active.rows.length>1)throw conflict('Multiple active relationships require identity review');
      if(active.rowCount){
        const rel=active.rows[0];
        await this.lockRelationshipPair(c,actor.id,rel.customer_id);
        const latest=await c.query(
          'SELECT id,status FROM merchant_relationships WHERE id=$1 FOR UPDATE',[rel.id]);
        if(latest.rows[0]?.status==='approved'){
          if(type==='debt'){
            creditWarning=await this.credit.evaluateNewDebt(c,rel.id,unit,amount);
            const policy=(await c.query('SELECT version FROM relationship_auto_approval_policies WHERE relationship_id=$1 AND enabled AND effective_at<=COALESCE($2::timestamptz,clock_timestamp())',[rel.id,recorded])).rows[0];
            if(policy)delegation={customer:rel.customer_id,version:policy.version};
          }else{
            const verified=await c.query(`SELECT vl.customer_id FROM merchant_contacts c
              ${verifiedJoin} WHERE c.id=$1 AND c.merchant_id=$2 AND vl.customer_id=$3`,
              [contactId,actor.id,rel.customer_id]);
            if(verified.rowCount)receiptCustomer=rel.customer_id;
          }
        }
      }
      await reserveUsage(c,actor,'operations');
      const id = clientId??randomUUID();
      const {rows} = await c.query(`INSERT INTO merchant_claims(id,merchant_id,contact_id,amount,currency,description,idempotency_key,request_digest,operation_type,occurred_at)
        VALUES($1,$2,$3,$4::numeric,$5,$6,$7,$8,$9,COALESCE($10::timestamptz,clock_timestamp()))
        ON CONFLICT (merchant_id,idempotency_key) DO NOTHING
        RETURNING id,contact_id,amount::text,currency,description,operation_type AS type,created_at,occurred_at`,[id,actor.id,contactId,amount,unit,description,key,hash,type,recorded]);
      if (rows.length) {
        const approvalMethod=receiptCustomer!==null?'merchant_receipt':delegation?'delegated_policy':'manual';
        let posted=false;
        if(receiptCustomer!==null){
          // The legacy decision table records the beneficiary, not a customer
          // action. Explicit provenance and audit identify the merchant receipt.
          await c.query("INSERT INTO customer_claim_decisions(claim_id,merchant_id,customer_id,decision,approval_method) VALUES($1,$2,$3,'accept','merchant_receipt')",[id,actor.id,receiptCustomer]);
          posted=await this.postClaim(c,id,actor.id);
          if(!posted)throw conflict('Merchant receipt could not be posted');
          await this.audit(c,actor.id,'merchant_claim',id,'merchant_confirmed_payment_receipt',{customer_id:receiptCustomer});
        }else{
          await this.audit(c,actor.id,'merchant_claim',id,type==='payment'?'created_unacknowledged_payment':'created_unacknowledged_debt');
          if(delegation){
            await c.query("INSERT INTO customer_claim_decisions(claim_id,merchant_id,customer_id,decision,approval_method,auto_policy_version) VALUES($1,$2,$3,'accept','delegated_policy',$4)",[id,actor.id,delegation.customer,delegation.version]);
            posted=await this.postClaim(c,id,actor.id);
            await this.audit(c,actor.id,'merchant_claim',id,'new_debt_approved_by_existing_customer_policy',{auto_policy_version:delegation.version,customer_id:delegation.customer});
          }
        }
        return {claim:rows[0],replayed:false,credit_warning:creditWarning,
          approval_method:approvalMethod,ledger_posted:posted};
      }
      const replay=await replayClaim();
      if(!replay)throw conflict('Idempotency-Key already used with different content');
      return replay;
    });
  }
  async verifyPhone(actor, body) {
    const customerId = assertText(body.customer_id, 'customer_id', 200);
    const phone = normalizePhone(body.phone);
    const proofRef = assertText(body.proof_reference,'proof_reference',240);
    // Only the identity service calls this AFTER its independent OTP/ownership checks.
    return this.tx(async c => {
      await this.lockPhone(c,phone);
      const result = await c.query(`INSERT INTO customer_phone_evidence
        (id,customer_id,normalized_phone,proof_reference) VALUES($1,$2,$3,$4)
        ON CONFLICT (proof_reference) DO NOTHING RETURNING id`,[randomUUID(),customerId,phone,proofRef]);
      if (!result.rowCount) {
        const prior = await c.query('SELECT customer_id,normalized_phone FROM customer_phone_evidence WHERE proof_reference=$1',[proofRef]);
        if (!prior.rowCount || prior.rows[0].customer_id!==customerId || prior.rows[0].normalized_phone!==phone) throw conflict('Proof reference already assigned');
      } else await this.audit(c,actor.id,'phone_proof',proofRef,'verified_evidence_added',{customer_id:customerId});
      await this.subscriptionProfile(c,customerId,'customer',body);
      await this.reconcilePhone(c,phone);
      const owners = await c.query(`SELECT COUNT(DISTINCT customer_id)::int AS count FROM customer_phone_evidence
        WHERE normalized_phone=$1 AND revoked_at IS NULL`,[phone]);
      return { linked: Number(owners.rows[0].count)===1, conflict: Number(owners.rows[0].count)!==1 };
    });
  }
  async revokeProof(actor, body) {
    const proofRef = assertText(body.proof_reference,'proof_reference',240);
    return this.tx(async c => {
      const proof=await c.query(
        'SELECT normalized_phone FROM customer_phone_evidence WHERE proof_reference=$1',[proofRef]);
      if(!proof.rowCount) return {revoked:false};
      await this.lockPhone(c,proof.rows[0].normalized_phone);
      const r = await c.query(`UPDATE customer_phone_evidence SET revoked_at=now()
        WHERE proof_reference=$1 AND revoked_at IS NULL RETURNING normalized_phone`,[proofRef]);
      if (r.rowCount) await this.audit(c,actor.id,'phone_proof',proofRef,'revoked');
      // Old links remain for audit, but are no longer valid for disclosure.
      return {revoked: Boolean(r.rowCount)};
    });
  }
  async claimsInbox(actor, {limit, cursor}) {
    const count = page(limit);
    const parsed = decodeCursor(cursor,this.cursorSecret);
    if(parsed && (parsed.scope!=='customer_previous_claims' || parsed.actor!==actor.id)) {
      throw new ApiError(422,'invalid_input','Cursor belongs to a different customer or list');
    }
    // Snapshot is server issued; never accept a user-supplied phone or identity.
    const snapshot = parsed?.snapshot ?? (await this.pool.query('SELECT clock_timestamp()::text AS captured_at')).rows[0].captured_at;
    const {rows} = await this.pool.query(`SELECT cl.id,cl.merchant_id,mp.verified_display_name AS merchant_display_name,
        cl.contact_id,cl.amount::text,cl.currency,cl.operation_type AS type,cl.description,cl.created_at,
        cl.created_at::text AS cursor_created_at,
        d.decision,d.approval_method, r.status AS relationship_status, fm.id AS movement_id,
        cl.superseded_by_claim_id,
        EXISTS(SELECT 1 FROM financial_amendment_requests ar WHERE ar.original_claim_id=cl.id AND ar.status='pending') AS amendment_pending
      FROM merchant_claims cl
      JOIN merchant_contacts c ON c.id=cl.contact_id AND c.merchant_id=cl.merchant_id
      ${verifiedJoin}
      JOIN merchant_profiles mp ON mp.merchant_id=cl.merchant_id
      LEFT JOIN customer_claim_decisions d ON d.claim_id=cl.id AND d.customer_id=vl.customer_id
      LEFT JOIN merchant_relationships r ON r.merchant_id=cl.merchant_id AND r.customer_id=vl.customer_id
      LEFT JOIN financial_movements fm ON fm.source_claim_id=cl.id AND fm.customer_id=vl.customer_id
      WHERE vl.customer_id=$1 AND cl.created_at <= $2::timestamptz
        AND ($3::timestamptz IS NULL OR (cl.created_at,cl.id)<($3::timestamptz,$4::uuid))
      ORDER BY cl.created_at DESC,cl.id DESC LIMIT $5`,
      [actor.id,snapshot,parsed?.createdAt??null,parsed?.id??null,count+1]);
    const hasNext=rows.length>count;
    const items=rows.slice(0,count).map(row=>({
      claim_id:row.id,merchant_id:row.merchant_id,merchant_display_name:row.merchant_display_name,
      amount:row.amount,currency:row.currency,type:row.type,description:row.description,created_at:row.created_at,
      approval_method:row.approval_method??'manual',
      stage:row.superseded_by_claim_id ? 'superseded' :
        row.amendment_pending ? 'amendment_pending' :
        row.movement_id ? 'approved' : row.decision==='reject' ? 'rejected' :
        row.decision==='accept' && row.relationship_status==='approved' ? 'accepted_awaiting_posting' :
        row.decision==='accept' ? 'accepted_awaiting_relationship' : 'awaiting_review'
    }));
    const last=rows[count-1];
    const nextCursor=hasNext ? encodeCursor({scope:'customer_previous_claims',actor:actor.id,snapshot,createdAt:last.cursor_created_at,id:last.id},this.cursorSecret):null;
    return {items,next_cursor:nextCursor};
  }
  async ensureEligible(c,claimId,customerId,{allowAmendment=false}={}) {
    const {rows}=await c.query(`SELECT cl.id,cl.merchant_id,cl.contact_id,cl.amount,cl.currency,cl.superseded_by_claim_id
      FROM merchant_claims cl
      JOIN merchant_contacts c ON c.id=cl.contact_id AND c.merchant_id=cl.merchant_id
      ${verifiedJoin}
      WHERE cl.id=$1 AND vl.customer_id=$2 FOR UPDATE OF cl`,[claimId,customerId]);
    if (!rows.length) throw missing();
    if(!allowAmendment){
      if(rows[0].superseded_by_claim_id)throw conflict('Original claim has been replaced by an amended claim');
      const pending=await c.query(
        'SELECT 1 FROM financial_amendment_requests WHERE original_claim_id=$1 AND status=$2',
        [claimId,'pending']);
      if(pending.rowCount)throw conflict('Claim amount amendment awaits merchant decision');
    }
    return rows[0];
  }
  async postClaim(c,claimId,actorId) {
    // One atomic insertion. Claims need valid decision provenance and an
    // approved relationship; a merchant receipt is not customer consent.
    const {rows}=await c.query(`INSERT INTO financial_movements
      (id,source_claim_id,relationship_id,merchant_id,customer_id,amount,currency,type)
      SELECT $2,cl.id,r.id,cl.merchant_id,d.customer_id,cl.amount,cl.currency,cl.operation_type
      FROM merchant_claims cl
      JOIN customer_claim_decisions d ON d.claim_id=cl.id AND d.decision='accept'
      JOIN merchant_relationships r ON r.merchant_id=cl.merchant_id
        AND r.customer_id=d.customer_id AND r.contact_id=cl.contact_id AND r.status='approved'
      JOIN merchant_contacts c ON c.id=cl.contact_id AND c.merchant_id=cl.merchant_id
      ${verifiedJoin}
      WHERE cl.id=$1 AND vl.customer_id=d.customer_id
        AND cl.superseded_by_claim_id IS NULL
        AND NOT EXISTS(SELECT 1 FROM financial_amendment_requests ar
          WHERE ar.original_claim_id=cl.id AND ar.status='pending')
      ON CONFLICT (source_claim_id) DO NOTHING RETURNING id,type`,[claimId,randomUUID()]);
    if (rows.length) await this.audit(c,actorId,'merchant_claim',claimId,rows[0].type==='debt'?'posted_once_as_approved_debt':'posted_once_as_approved_payment');
    return rows.length>0;
  }
  async decideClaim(actor, claimId, body) {
    const id=uuid(claimId,'claim_id');
    const selected=decision(body.decision);
    const reason=rejectionReason(body,selected);
    return this.tx(async c=>{
      // Lock the merchant/customer pair BEFORE claim rows. This prevents
      // concurrent relation-approval and claim-approval transactions from
      // both missing the other's change and leaving a stranded accepted debt.
      const owner=await c.query('SELECT merchant_id FROM merchant_claims WHERE id=$1',[id]);
      if (!owner.rowCount) throw missing();
      await this.lockRelationshipPair(c,owner.rows[0].merchant_id,actor.id);
      const claim=await this.ensureEligible(c,id,actor.id);
      const r=await c.query(`INSERT INTO customer_claim_decisions(claim_id,merchant_id,customer_id,decision)
        VALUES($1,$2,$3,$4) ON CONFLICT (claim_id) DO NOTHING RETURNING decision`,[id,claim.merchant_id,actor.id,selected]);
      if (!r.rowCount) {
        const prior=await c.query('SELECT decision,customer_id,approval_method FROM customer_claim_decisions WHERE claim_id=$1',[id]);
        if (!prior.rowCount || prior.rows[0].customer_id!==actor.id || prior.rows[0].decision!==selected || prior.rows[0].approval_method==='merchant_receipt') throw conflict('Claim already has a different decision');
        await assertSameRejectionReason(c,'merchant_claim',id,reason);
      } else await this.audit(c,actor.id,'merchant_claim',id,`${actor.role}_${selected}`,reasonAudit(reason));
      const posted=selected==='accept' ? await this.postClaim(c,id,actor.id) : false;
      return {claim_id:id,decision:selected,ledger_posted:posted,recorded: Boolean(r.rowCount),...reasonReceipt(reason)};
    });
  }
  async requestRelationship(actor, body) {
    const contactId=uuid(body.contact_id,'contact_id');
    return this.tx(async c=>{
      const {rows}=await c.query(`SELECT vl.customer_id
        FROM merchant_contacts c ${verifiedJoin}
        WHERE c.merchant_id=$1 AND c.id=$2 FOR UPDATE OF c`,[actor.id,contactId]);
      if (!rows.length) throw missing();
      const customerId=rows[0].customer_id;
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[`quota:customer:${customerId}`]);
      const existing=await c.query('SELECT id,status,contact_id FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',[actor.id,customerId]);
      if(existing.rowCount){if(existing.rows[0].status==='pending'&&existing.rows[0].contact_id===contactId)return {relationship_id:existing.rows[0].id,status:'pending',replayed:true};throw conflict('Relationship already exists for this customer');}
      await reserveUsage(c,{id:customerId,role:'customer'},'financial_merchants',1,{stock:true});
      const saved=await c.query(`INSERT INTO merchant_relationships(id,merchant_id,customer_id,contact_id)
        VALUES($1,$2,$3,$4) ON CONFLICT(merchant_id,customer_id) DO NOTHING RETURNING id,status`,[randomUUID(),actor.id,customerId,contactId]);
      if (!saved.rowCount) {
        const prior=await c.query('SELECT id,status,contact_id FROM merchant_relationships WHERE merchant_id=$1 AND customer_id=$2',
          [actor.id,customerId]);
        if(prior.rowCount && prior.rows[0].status==='pending' &&
           prior.rows[0].contact_id===contactId) {
          return {relationship_id:prior.rows[0].id,status:'pending',replayed:true};
        }
        throw conflict('Relationship already exists for this customer');
      }
      await this.audit(c,actor.id,'relationship',saved.rows[0].id,'merchant_requested');
      return {relationship_id:saved.rows[0].id,status:'pending'};
    });
  }
  async decideRelationship(actor, relationshipId, body) {
    const id=uuid(relationshipId,'relationship_id');
    const selected=decision(body.decision);
    const reason=rejectionReason(body,selected);
    return this.tx(async c=>{
      const ownerColumn=actor.role==='merchant'?'merchant_id':'customer_id';
      if(!['merchant','customer'].includes(actor.role))throw missing();
      const pair=await c.query('SELECT merchant_id,customer_id FROM merchant_relationships WHERE id=$1 AND '+ownerColumn+'=$2',[id,actor.id]);
      if (!pair.rowCount) throw missing();
      await this.lockRelationshipPair(c,pair.rows[0].merchant_id,pair.rows[0].customer_id);
      const rel=await c.query(`SELECT r.* FROM merchant_relationships r
        JOIN merchant_contacts c ON c.id=r.contact_id AND c.merchant_id=r.merchant_id
        ${verifiedJoin} WHERE r.id=$1 AND r.${ownerColumn}=$2 FOR UPDATE OF r`,[id,actor.id]);
      if (!rel.rowCount) throw missing();
      const current=rel.rows[0];
      if(current.created_by_role===actor.role)throw new ApiError(403,'forbidden','الموافقة مطلوبة من الطرف الآخر الذي لم يبدأ الارتباط.');
      const wanted=selected==='accept'?'approved':'rejected';
      if (current.status!== 'pending' && current.status!==wanted) throw conflict('Relationship has already been decided differently');
      if (current.status==='pending') {
        await c.query('UPDATE merchant_relationships SET status=$2,decided_at=now() WHERE id=$1',[id,wanted]);
        await this.audit(c,actor.id,'relationship',id,`customer_${selected}`,reasonAudit(reason));
      } else await assertSameRejectionReason(c,'relationship',id,reason);
      let posted=0,postedDebts=0;
      if (wanted==='approved') {
        const claimed=await c.query(`SELECT cl.id,cl.operation_type FROM merchant_claims cl
          JOIN customer_claim_decisions d ON d.claim_id=cl.id AND d.decision='accept'
          WHERE cl.merchant_id=$1 AND d.customer_id=$2 AND cl.superseded_by_claim_id IS NULL`,[current.merchant_id,current.customer_id]);
        for(const claim of claimed.rows) if(await this.postClaim(c,claim.id,actor.id)) {
          posted++;
          if(claim.operation_type==='debt')postedDebts++;
        }
      }
      return {relationship_id:id,status:wanted,newly_posted_debts:postedDebts,newly_posted_movements:posted,...reasonReceipt(reason)};
    });
  }
  // FIN-09 restoration reads use authenticated merchant identity, never client-supplied tenant IDs.
  async listMerchantRelationships(actor, opts) {
    return listMerchantRelationships(this.pool,this.cursorSecret,actor,opts);
  }
  async listCustomerRelationships(actor, opts) {
    return listCustomerRelationships(this.pool,this.cursorSecret,actor,opts);
  }
  async listContacts(actor, opts) {
    return listMerchantContacts(this.pool, this.cursorSecret, actor, opts);
  }
  async listContactClaims(actor, contactId, opts) {
    return listMerchantContactClaims(this.pool, this.cursorSecret, actor, contactId, opts);
  }
  async summary(actor) {
    // Separate debts and payments in every pending/approved bucket. These
    // are historic merchant claims only, never the complete ledger balance.
    const {rows}=await this.pool.query([
      'WITH classified AS (SELECT cl.currency,cl.amount,cl.operation_type,',
      'd.decision,fm.id AS movement_id,fm.amount AS posted_amount,fm.type AS posted_type,',
      'EXISTS (SELECT 1 FROM verified_contact_links vl',
      'JOIN merchant_contacts c ON c.merchant_id=vl.merchant_id AND c.id=vl.contact_id',
      'JOIN customer_phone_evidence ev ON ev.proof_reference=vl.proof_reference',
      'AND ev.customer_id=vl.customer_id AND ev.normalized_phone=c.normalized_phone',
      'AND ev.revoked_at IS NULL',
      'WHERE vl.merchant_id=cl.merchant_id AND vl.contact_id=cl.contact_id',
      'AND (SELECT COUNT(DISTINCT owner.customer_id) FROM customer_phone_evidence owner',
      'WHERE owner.normalized_phone=c.normalized_phone AND owner.revoked_at IS NULL)=1) AS joined',
      'FROM merchant_claims cl',
      'LEFT JOIN customer_claim_decisions d ON d.claim_id=cl.id',
      'LEFT JOIN financial_movements fm ON fm.source_claim_id=cl.id',
      'WHERE cl.merchant_id=$1 AND cl.superseded_by_claim_id IS NULL)',
      'SELECT currency,',
      'COALESCE(SUM(CASE WHEN movement_id IS NULL AND decision IS DISTINCT FROM \'reject\'',
      'AND NOT joined AND operation_type=\'debt\' THEN amount ELSE 0 END),0)::text AS outside_app,',
      'COALESCE(SUM(CASE WHEN movement_id IS NULL AND decision IS DISTINCT FROM \'reject\'',
      'AND NOT joined AND operation_type=\'payment\' THEN amount ELSE 0 END),0)::text AS outside_app_payments,',
      'COALESCE(SUM(CASE WHEN movement_id IS NULL AND decision IS DISTINCT FROM \'reject\'',
      'AND joined AND operation_type=\'debt\' THEN amount ELSE 0 END),0)::text AS awaiting_customer_or_relationship,',
      'COALESCE(SUM(CASE WHEN movement_id IS NULL AND decision IS DISTINCT FROM \'reject\'',
      'AND joined AND operation_type=\'payment\' THEN amount ELSE 0 END),0)::text AS awaiting_payments,',
      'COALESCE(SUM(CASE WHEN movement_id IS NOT NULL AND posted_type=\'debt\'',
      'THEN posted_amount ELSE 0 END),0)::text AS approved_from_claims,',
      'COALESCE(SUM(CASE WHEN movement_id IS NOT NULL AND posted_type=\'payment\'',
      'THEN posted_amount ELSE 0 END),0)::text AS approved_payments_from_claims',
      'FROM classified GROUP BY currency ORDER BY currency'
    ].join(' '),[actor.id]);
    return {currencies:rows,approved_scope:'pre_registration_claims_only_not_full_ledger'};
  }
}
