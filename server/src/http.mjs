import { writeStudioVideo } from './studio_video.mjs';
import { readNotificationInbox } from './notifications_inbox.mjs';
import { readHomeBanners } from './home_banners.mjs';
import { readPaymentEvidence } from './payment_evidence.mjs';
import { actorContext } from './actor_context.mjs';
import { createServer } from 'node:http';
import { ApiError, page } from './validation.mjs';
import { requireRole } from './auth.mjs';

const json = (res,status,payload)=> {
  res.writeHead(status,{'content-type':'application/json; charset=utf-8','cache-control':'no-store','x-content-type-options':'nosniff'});
  res.end(JSON.stringify(payload));
};
function customerVideoView(url, storefront) {
  const modes = url.searchParams.getAll('videos');
  if (!modes.length) return storefront;
  if (modes.length !== 1 || modes[0] !== 'metadata') {
    throw new ApiError(422, 'invalid_input', 'Invalid video read mode');
  }
  // Authorization and moderation have already applied to this exact response.
  return { ...storefront, media: storefront.media.map((item) =>
    item.kind !== 'video' ? item : {
      id: item.id, kind: item.kind, mime: item.mime, caption: item.caption,
      download_deferred: true,
    }) };
}
async function readBody(req, limit = 16384) {
  let size=0; const chunks=[];
  for await (const chunk of req) {
    size+=chunk.length;
    if(size>limit) throw new ApiError(413,'request_too_large','Request is too large');
    chunks.push(chunk);
  }
  if(!chunks.length) return {};
  try {
    const body=JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if(!body || Array.isArray(body) || typeof body!=='object') throw new Error('body');
    return body;
  } catch {throw new ApiError(400,'invalid_json','Expected a JSON object');}
}
function requireParticipant(actor){
  if(!actor || !['merchant','customer'].includes(actor.role)) {
    throw new ApiError(403,'forbidden','Financial participant role required');
  }
}
export function createApi({store,verify,monitor}) {
  if(typeof verify!=='function') throw new Error('Verified authentication provider required');
  const handler=async (req,res)=>{
    try{
      monitor?.observe(req,res);
      if(req.url==='/readyz' && req.method==='GET'){try{await store.pool.query('SELECT version FROM financial_account_clocks LIMIT 0');if(monitor)await store.pool.query('SELECT id FROM operational_incidents LIMIT 0');return json(res,200,{status:'ready'});}catch{return json(res,503,{status:'unavailable'});}}
      if(req.url==='/healthz' && req.method==='GET') return json(res,200,{status:'ok',verified_auth:'required'});
      if(!req.url || req.url.length>2048) throw new ApiError(400,'bad_url','Invalid URL');
      const url=new URL(req.url,'http://localhost');
      const path=url.pathname;
      let actor=verify(req.headers.authorization);
      Object.assign(actorContext.getStore()??{},{principalId:actor?.id});
      const method=req.method;
      if(method==='POST' && req.headers['content-type']?.split(';')[0].trim()!=='application/json')
        throw new ApiError(415,'unsupported_media','Expected application/json');
      const body=method==='POST'
        ? await readBody(req, path==='/v1/merchant/storefront' ? 28_000_000 : (path.startsWith('/v1/engagement/')||/^\/v1\/relationships\/[a-f0-9-]{36}\/operations$/i.test(path))?6_800_000 : /^\/v1\/subscriptions\/requests\/[\w-]+\/proof$/.test(path) ? 6_800_000 : 16384)
        : {};
      if(req.headers['x-merchant-workspace'])actor=await store.staff.resolve(actor,req.headers['x-merchant-workspace'],method,path,body);
      const paymentEvidenceRoute=path.match(/^\/v1\/relationships\/([a-f0-9-]{36})\/operations\/([a-f0-9-]{36})\/evidence$/i);
      if(method==='GET'&&paymentEvidenceRoute){requireParticipant(actor);return json(res,200,await readPaymentEvidence(store,actor,paymentEvidenceRoute[1],paymentEvidenceRoute[2]));}
      if(method==='POST'&&path==='/v1/diagnostics/events'){requireParticipant(actor);if(!monitor)throw new ApiError(503,'diagnostics_unconfigured','Diagnostics are not configured');return json(res,202,await monitor.clientEvent(actor,body));}
      if(method==='GET' && path==='/v1/home/banners'){
        requireParticipant(actor);
        const version=url.searchParams.get('version');
        if(version!==null&&!/^[0-9]{1,10}$/.test(version))
          throw new ApiError(400,'invalid_home_banner','Invalid banner version');
        const banners=await readHomeBanners(store.pool,actor.role);
        return json(res,200,version!==null&&Number(version)===banners.version
          ? {version:banners.version,unchanged:true} : banners);
      }
      if(method==='GET' && path==='/v1/notifications/inbox'){
        requireParticipant(actor);
        return json(res,200,await readNotificationInbox(store,actor,url.searchParams));
      }
      if(path.startsWith('/v1/financial/')){
        requireParticipant(actor);
        if(method==='POST'&&path==='/v1/financial/relationships/request')return json(res,200,await store.financialCycle.requestRelationship(actor,body));
        const linkDecision=path.match(/^\/v1\/financial\/relationships\/([a-f0-9-]{36})\/decision$/i);
        if(method==='POST'&&linkDecision)return json(res,200,await store.decideRelationship(actor,linkDecision[1],body));
        if(method==='GET'){
          if(path==='/v1/financial/snapshot')return json(res,200,await store.financialCycle.snapshot(actor,url.searchParams));
          if(path==='/v1/financial/queue')return json(res,200,await store.financialCycle.queue(actor,url.searchParams));
          if(path==='/v1/financial/records')return json(res,200,await store.financialCycle.records(actor,url.searchParams));
          if(path==='/v1/financial/statement')return json(res,200,await store.financialCycle.statement(actor,url.searchParams));
          if(path==='/v1/financial/contacts')return json(res,200,await store.financialCycle.contacts(actor,url.searchParams));
          if(path==='/v1/financial/changes'){
            const abort=new AbortController();res.once('close',()=>{if(!res.writableEnded)abort.abort();});
            const data=await store.financialCycle.changes(actor,url.searchParams,abort.signal);
            if(!abort.signal.aborted)return json(res,200,data);return;
          }
        }
      }
      if(path.startsWith('/v1/engagement/')){
        requireParticipant(actor);
        const base='/v1/engagement/';
        if(method==='GET'&&path===base+'settings'){const settings=await store.engagement.settings();return json(res,200,{enabled:settings.enabled&&!!store.privacySecret,attachments_enabled:settings.attachments_enabled});}
        if(method==='GET'&&path===base+'surveys')return json(res,200,await store.engagement.available(actor,url.searchParams));
        if(method==='GET'&&path===base+'tickets')return json(res,200,await store.engagement.tickets(actor,url.searchParams));
        if(method==='GET'&&path===base+'notifications')return json(res,200,await store.engagement.notifications(actor));
        const notice=path.match(/^\/v1\/engagement\/notifications\/([a-f0-9-]{36})\/read$/i);
        if(method==='POST'&&notice)return json(res,200,await store.engagement.acknowledge(actor,notice[1]));
        const survey=path.match(/^\/v1\/engagement\/surveys\/([a-f0-9-]{36})(?:\/(draft|grant|respond|response-access))?$/i);
        if(method==='GET'&&survey&&!survey[2])return json(res,200,await store.engagement.detail(actor,survey[1]));
        if(method==='POST'&&survey&&survey[2])return json(res,200,await store.engagement[{draft:'draft',grant:'grant',respond:'respond','response-access':'responseAccess'}[survey[2]]](actor,survey[1],body));
        if(method==='POST'&&path===base+'tickets')return json(res,201,await store.engagement.createTicket(actor,body));
        const ticket=path.match(/^\/v1\/engagement\/tickets\/([a-f0-9-]{36})(?:\/(reply))?$/i);
        if(method==='GET'&&ticket&&!ticket[2])return json(res,200,await store.engagement.ticket(actor,ticket[1]));
        if(method==='POST'&&ticket&&ticket[2])return json(res,200,await store.engagement.ticketReply(actor,ticket[1],body));
        const attachment=path.match(/^\/v1\/engagement\/attachments\/([a-f0-9-]{36})$/i);
        if(method==='GET'&&attachment){const image=await store.engagement.attachment(attachment[1],actor);return json(res,200,{mime:image.mime,data_base64:image.data.toString('base64')});}
      }
      if(path==='/v1/staff/mine'&&method==='GET'){requireParticipant(actor);return json(res,200,await store.staff.mine(actor));}
      const staffAccept=path.match(/^\/v1\/staff\/([a-f0-9-]{36})\/accept$/i);
      if(staffAccept&&method==='POST'){requireParticipant(actor);return json(res,200,await store.staff.accept(actor,staffAccept[1]));}
      if(method==='GET'&&/^\/v1\/merchant\/reports\/(ledger|staff-self)$/.test(path)){requireRole(actor,'merchant');return json(res,200,await store.staff.reports(actor,path.endsWith('staff-self'),url.searchParams));}
      if(path.startsWith('/v1/merchant/staff')){
        requireRole(actor,'merchant');
        if(path==='/v1/merchant/staff'&&method==='GET')return json(res,200,await store.staff.list(actor));
        if(path==='/v1/merchant/staff'&&method==='POST')return json(res,201,await store.staff.invite(actor,body));
        if(path==='/v1/merchant/staff/activity'&&method==='GET')return json(res,200,await store.staff.activity(actor));
        const role=path.match(/^\/v1\/merchant\/staff\/roles(?:\/([a-f0-9-]{36}))?$/i);
        if(role&&method==='POST')return json(res,200,await store.staff.role(actor,body,role[1]));
        const member=path.match(/^\/v1\/merchant\/staff\/([a-f0-9-]{36})$/i);
        if(member&&method==='POST')return json(res,200,await store.staff.update(actor,member[1],body));
      }
      const contactEdit=path.match(/^\/v1\/merchant\/contacts\/([a-f0-9-]{36})$/i);
      if(contactEdit&&method==='POST'){requireRole(actor,'merchant');return json(res,200,await store.editContact(actor,contactEdit[1],body));}
      if (path.startsWith('/v1/subscriptions/')) {
        requireParticipant(actor);
        if (method==='GET' && path==='/v1/subscriptions/catalog') return json(res,200,await store.subscriptions.catalog(actor));
        if (method==='GET'&&path==='/v1/subscriptions/notifications')return json(res,200,await store.subscriptions.notifications(actor));
        const notification=path.match(/^\/v1\/subscriptions\/notifications\/([a-f0-9-]{36})\/read$/i);
        if(method==='POST'&&notification)return json(res,200,await store.subscriptions.acknowledge(actor,notification[1]));
        if (method==='GET' && path==='/v1/subscriptions/mine') return json(res,200,await store.subscriptions.mine(actor));
        if (method==='POST' && path==='/v1/subscriptions/requests') return json(res,201,await store.subscriptions.create(actor,body,req.headers['idempotency-key']));
        if (method==='POST'&&path==='/v1/subscriptions/trial') return json(res,200,await store.subscriptions.startTrial(actor));
        const subscription=path.match(/^\/v1\/subscriptions\/requests\/([\w-]+)\/(proof|cancel)$/);
        if (method==='POST' && subscription) return json(res,200,await store.subscriptions[subscription[2]==='proof'?'submit':'cancel'](actor,subscription[1],body));
      }
      if(method==='POST' && path==='/v1/internal/merchant-profiles'){
        requireRole(actor,'identity_service');return json(res,200,await store.onboardMerchant(actor,body));
      }
      if(method==='POST' && path==='/v1/internal/verified-phones'){
        requireRole(actor,'identity_service');return json(res,200,await store.verifyPhone(actor,body));
      }
      if(method==='POST' && path==='/v1/internal/revoke-phone-proof'){
        requireRole(actor,'identity_service');return json(res,200,await store.revokeProof(actor,body));
      }
      if(method==='POST' && path==='/v1/merchant/contacts'){
        requireRole(actor,'merchant');return json(res,201,await store.createContact(actor,body));
      }
      if(method==='POST' && path==='/v1/merchant/claims'){
        requireRole(actor,'merchant');
        const result=await store.createClaim(actor,body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,{...result.claim,replayed:result.replayed,
          approval_method:result.approval_method,ledger_posted:result.ledger_posted,
          credit_warning:result.credit_warning??null});
      }
      if(method==='POST' && path==='/v1/merchant/relationship-requests'){
        requireRole(actor,'merchant');return json(res,201,await store.requestRelationship(actor,body));
      }
      if(method==='GET' && path==='/v1/merchant/contacts'){
        requireRole(actor,'merchant');
        return json(res,200,await store.listContacts(actor,{limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor'),q:url.searchParams.get('q')}));
      }
      if(method==='GET' && path==='/v1/merchant/relationships'){
        requireRole(actor,'merchant');
        return json(res,200,await store.listMerchantRelationships(actor,{limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor')}));
      }
      const merchantContactClaims=path.match(/^\/v1\/merchant\/contacts\/([\w-]+)\/claims$/);
      if(method==='GET' && merchantContactClaims){
        requireRole(actor,'merchant');
        return json(res,200,await store.listContactClaims(actor,merchantContactClaims[1],{limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor'),q:url.searchParams.get('q'),type:url.searchParams.get('type'),currency:url.searchParams.get('currency'),from:url.searchParams.get('from'),to:url.searchParams.get('to'),sort:url.searchParams.get('sort')}));
      }
      if(method==='GET' && path==='/v1/merchant/claims/summary'){
        requireRole(actor,'merchant');return json(res,200,await store.summary(actor));
      }
      if(method==='GET' && path==='/v1/customer/previous-claims'){
        requireRole(actor,'customer');
        return json(res,200,await store.claimsInbox(actor,{limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor')}));
      }
      if(method==='GET' && path==='/v1/customer/relationships'){
        requireRole(actor,'customer');
        return json(res,200,await store.listCustomerRelationships(actor,{limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor')}));
      }
      // FIN-15: authenticated customer amount proposals; original financial
      // values remain untouched. Merchant resolution is a separate decision.
      const historicAmendment=path.match(/^\/v1\/customer\/previous-claims\/([\w-]+)\/amendments$/);
      if(method==='POST' && historicAmendment){
        requireRole(actor,'customer');
        const result=await store.amendments.requestHistorical(actor,historicAmendment[1],
          body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,result);
      }
      const operationAmendment=path.match(/^\/v1\/relationships\/([\w-]+)\/operations\/([\w-]+)\/amendments$/);
      if(method==='POST' && operationAmendment){
        requireRole(actor,'customer');
        const result=await store.amendments.requestOperation(actor,operationAmendment[1],
          operationAmendment[2],body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,result);
      }
      const merchantAmendment=path.match(/^\/v1\/merchant\/amendments\/([\w-]+)\/decision$/);
      if(method==='POST' && merchantAmendment){
        requireRole(actor,'merchant');
        return json(res,200,await store.amendments.decideMerchant(actor,merchantAmendment[1],body));
      }
      if(method==='GET' && (path==='/v1/merchant/amendments'||path==='/v1/customer/amendments')){
        requireRole(actor,path.startsWith('/v1/merchant/')?'merchant':'customer');
        return json(res,200,await store.amendments.list(actor,{
          limit:page(url.searchParams.get('limit')??undefined),
          cursor:url.searchParams.get('cursor')}));
      }
      const claim=path.match(/^\/v1\/customer\/previous-claims\/([\w-]+)\/decision$/);
      if(method==='POST' && claim){
        requireRole(actor,'customer');return json(res,200,await store.decideClaim(actor,claim[1],body));
      }
      const relationship=path.match(/^\/v1\/customer\/relationships\/([\w-]+)\/decision$/);
      if(method==='POST' && relationship){
        requireRole(actor,'customer');return json(res,200,await store.decideRelationship(actor,relationship[1],body));
      }
      // FIN-13: one authoritative APPROVED ledger for both legacy claims and
      // registered two-party requests. All identities come from JWT.
      if(method==='POST' && path==='/v1/customer/previous-claims/batch-decisions'){
        requireRole(actor,'customer');
        return json(res,200,await store.batch.decideHistoricalClaims(actor,body));
      }
      const operationBatch=path.match(/^\/v1\/relationships\/([\w-]+)\/operations\/batch-decisions$/);
      if(method==='POST' && operationBatch){
        requireParticipant(actor);
        return json(res,200,await store.batch.decideRelationshipOperations(actor,operationBatch[1],body));
      }
      const relOpDecision=path.match(/^\/v1\/relationships\/([\w-]+)\/operations\/([\w-]+)\/decision$/);
      if(method==='POST' && relOpDecision){
        requireParticipant(actor);
        return json(res,200,await store.ledger.decideOperation(actor,relOpDecision[1],relOpDecision[2],body));
      }
      const relOps=path.match(/^\/v1\/relationships\/([\w-]+)\/operations$/);
      if(relOps){
        requireParticipant(actor);
        if(method==='POST'){
          const result=await store.ledger.createOperation(actor,relOps[1],body,req.headers['idempotency-key']);
          return json(res,result.replayed?200:201,result);
        }
        if(method==='GET')return json(res,200,await store.ledger.operations(actor,relOps[1],{
          limit:page(url.searchParams.get('limit')??undefined),cursor:url.searchParams.get('cursor')}));
      }
      const reversal=path.match(/^\/v1\/relationships\/([\w-]+)\/reversals$/);
      if(method==='POST' && reversal){
        requireParticipant(actor);
        const result=await store.ledger.requestReversal(actor,reversal[1],body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,result);
      }
      // FIN-17: allocation is an audited, bilateral classification of an
      // already-approved payment; it never creates a second financial movement.
      const allocationDecision=path.match(/^\/v1\/relationships\/([\w-]+)\/payment-allocations\/([\w-]+)\/decision$/);
      if(method==='POST' && allocationDecision){
        requireParticipant(actor);
        return json(res,200,await store.settlements.decide(actor,allocationDecision[1],allocationDecision[2],body));
      }
      const allocations=path.match(/^\/v1\/relationships\/([\w-]+)\/payment-allocations$/);
      if(allocations){
        requireParticipant(actor);
        if(method==='POST'){
          const result=await store.settlements.request(actor,allocations[1],body,req.headers['idempotency-key']);
          return json(res,result.replayed?200:201,result);
        }
        if(method==='GET'){
          return json(res,200,await store.settlements.forPayment(actor,allocations[1],
            url.searchParams.get('payment_movement_id')));
        }
      }
      const credit=path.match(/^\/v1\/relationships\/([\w-]+)\/credit-limits$/);
      if(credit){
        requireParticipant(actor);
        if(method==='GET'){
          return json(res,200,await store.credit.getSnapshot(actor,credit[1]));
        }
        if(method==='POST'){
          return json(res,200,await store.credit.setPolicy(actor,credit[1],body));
        }
      }
      const balances=path.match(/^\/v1\/relationships\/([\w-]+)\/balances$/);
      if(method==='GET' && balances){
        requireParticipant(actor);return json(res,200,await store.ledger.balances(actor,balances[1]));
      }
      const pendingStatement=path.match(/^\/v1\/relationships\/([\w-]+)\/pending-statement$/);
      if(method==='GET' && pendingStatement){
        requireParticipant(actor);return json(res,200,await store.ledger.pendingStatement(actor,pendingStatement[1],{
          currency:url.searchParams.get('currency'),from:url.searchParams.get('from'),to:url.searchParams.get('to')}));
      }
      const statement=path.match(/^\/v1\/relationships\/([\w-]+)\/statement$/);
      if(method==='GET' && statement){
        requireParticipant(actor);return json(res,200,await store.ledger.statement(actor,statement[1],{
          currency:url.searchParams.get('currency'),from:url.searchParams.get('from'),to:url.searchParams.get('to'),cursor:url.searchParams.get('cursor'),version:url.searchParams.get('version'),limit:url.searchParams.get('limit')??100}));
      }
      const customerPolicy=path.match(/^\/v1\/customer\/relationships\/([\w-]+)\/auto-approval$/);
      if(method==='POST' && customerPolicy){
        requireRole(actor,'customer');
        return json(res,200,await store.ledger.setAutoApproval(actor,customerPolicy[1],body));
      }
      const policy=path.match(/^\/v1\/relationships\/([\w-]+)\/auto-approval$/);
      if(method==='GET' && policy){
        requireParticipant(actor);return json(res,200,await store.ledger.getAutoApproval(actor,policy[1]));
      }
      // Published storefront content. It is not financial data and never
      // changes a debt, payment, booking, or consent decision.
      const merchantVideo=path.match(/^\/v1\/merchant\/storefront\/videos\/([\w-]{1,80})$/);
      if(method==='GET' && merchantVideo){
        requireRole(actor,'merchant');
        if(url.search || req.headers['x-merchant-workspace']) throw new ApiError(400,'invalid_input','Invalid video request');
        const id=merchantVideo[1];
        const item=await store.storefront.merchantVideo(actor,id);
        return writeStudioVideo(res,{media:[item]},id,
          req.headers['if-range'] === undefined ? req.headers.range : undefined);
      }
      if(method==='GET' && path==='/v1/merchant/storefront'){
        requireRole(actor,'merchant');
        return json(res,200,await store.storefront.merchant(actor));
      }
      if(method==='POST' && path==='/v1/merchant/storefront'){
        requireRole(actor,'merchant');
        return json(res,200,await store.storefront.save(actor,body));
      }
      if(method==='GET' && path==='/v1/customer/stores'){
        requireRole(actor,'customer');
        return json(res,200,await store.storefront.listPublic(actor,{
          limit:page(url.searchParams.get('limit')??undefined)}));
      }
      const publicVideo=path.match(/^\/v1\/customer\/stores\/([\w-]+)\/videos\/([\w-]{1,80})$/);
      const linkedVideo=path.match(/^\/v1\/customer\/merchants\/([\w-]+)\/storefront\/videos\/([\w-]{1,80})$/);
      if(method==='GET' && (publicVideo || linkedVideo)){
        requireRole(actor,'customer');
        const [, merchantId, videoId] = publicVideo || linkedVideo;
        const storefront = publicVideo
          ? await store.storefront.publicDetail(actor, merchantId, {videoId})
          : await store.storefront.customer(actor, merchantId, {videoId});
        return writeStudioVideo(res, storefront, videoId,
          req.headers['if-range'] === undefined ? req.headers.range : undefined);
      }

      const publicStore=path.match(/^\/v1\/customer\/stores\/([\w-]+)$/);
      if(method==='GET' && publicStore){
        requireRole(actor,'customer');
        return json(res,200,customerVideoView(url,await store.storefront.publicDetail(actor,publicStore[1])));
      }
      const customerStorefront=path.match(/^\/v1\/customer\/merchants\/([\w-]+)\/storefront$/);
      if(method==='GET' && customerStorefront){
        requireRole(actor,'customer');
        return json(res,200,customerVideoView(url,await store.storefront.customer(actor,customerStorefront[1])));
      }
      // Only explicit conversion creates a pending debt request. None of
      // these routes posts a ledger entry or grants financial consent.
      const bookingArrivals=path.match(/^\/v1\/(merchant|customer)\/booking-arrivals$/);
      if(method==='GET' && bookingArrivals){
        requireRole(actor,bookingArrivals[1]);
        return json(res,200,await store.bookings.arrivals(actor,url.searchParams.get('limit')??'50'));
      }
      if(method==='GET' && path==='/v1/merchant/booking-settings'){
        requireRole(actor,'merchant');
        return json(res,200,await store.bookings.settings(actor));
      }
      const customerMerchantSettings=path.match(/^\/v1\/customer\/merchants\/([\w-]+)\/booking-settings$/);
      if(method==='GET' && customerMerchantSettings){
        requireRole(actor,'customer');
        return json(res,200,await store.bookings.customerMerchantSettings(
          actor,customerMerchantSettings[1]));
      }
      if(method==='POST' && path==='/v1/merchant/booking-settings'){
        requireRole(actor,'merchant');
        return json(res,200,await store.bookings.updateSettings(actor,body));
      }
      if(method==='GET' && path==='/v1/merchant/bookings'){
        requireRole(actor,'merchant');
        return json(res,200,await store.bookings.listMerchant(actor,{
          day:url.searchParams.get('day'),
          status:url.searchParams.get('status'),
          limit:page(url.searchParams.get('limit')??undefined),
          cursor:url.searchParams.get('cursor')}));
      }
      if(method==='POST' && path==='/v1/merchant/bookings'){
        requireRole(actor,'merchant');
        const result=await store.bookings.createMerchant(actor,body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,{...result.booking,replayed:result.replayed});
      }
      if(method==='POST' && path==='/v1/merchant/bookings/batch'){
        requireRole(actor,'merchant');
        return json(res,200,await store.bookings.merchantBatch(actor,body));
      }
      const merchantBookingStatus=path.match(/^\/v1\/merchant\/bookings\/([\w-]+)\/status$/);
      if(method==='POST' && merchantBookingStatus){
        requireRole(actor,'merchant');
        return json(res,200,await store.bookings.updateMerchantStatus(actor,merchantBookingStatus[1],body));
      }
      if(method==='GET' && path==='/v1/customer/bookings'){
        requireRole(actor,'customer');
        return json(res,200,await store.bookings.listCustomer(actor,{
          status:url.searchParams.get('status'),
          limit:page(url.searchParams.get('limit')??undefined),
          cursor:url.searchParams.get('cursor')}));
      }
      if(method==='POST' && path==='/v1/customer/bookings'){
        requireRole(actor,'customer');
        const result=await store.bookings.createCustomer(actor,body,req.headers['idempotency-key']);
        return json(res,result.replayed?200:201,{...result.booking,replayed:result.replayed});
      }
      const customerBookingConfirm=path.match(/^\/v1\/customer\/bookings\/([\w-]+)\/confirm$/);
      if(method==='POST' && customerBookingConfirm){
        requireRole(actor,'customer');
        return json(res,200,await store.bookings.confirmCustomer(actor,customerBookingConfirm[1],body));
      }
      const customerBookingCancel=path.match(/^\/v1\/customer\/bookings\/([\w-]+)\/cancel$/);
      if(method==='POST' && customerBookingCancel){
        requireRole(actor,'customer');
        return json(res,200,await store.bookings.cancelCustomer(actor,customerBookingCancel[1]));
      }
      throw new ApiError(404,'not_found','Not found');
    }catch(err){
      if(err instanceof ApiError) return json(res,err.status,{error:err.code,message:err.message});
      // Never leak SQL, phone, token, personal data or implementation details.
      console.error('[fin08] internal request error',err?.code ?? err?.name ?? 'Error');
      return json(res,500,{error:'internal_error',message:'Request could not be completed'});
    }
  };
  return createServer((req,res)=>actorContext.run({},()=>handler(req,res)));
}