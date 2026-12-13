import { homeBannerRequestLimit } from './home_banners.mjs';
import { COMMERCIAL_ERRORS } from './commercial_errors.mjs';
// Only explicitly allowlisted FIN08 read operations go through the existing
// Identity container. No mutation or arbitrary URL forwarding is possible.
import { IdentityError } from './identity_logic.mjs';

const routeRole = [
  {pattern:/^\/v1\/notifications\/inbox$/,roles:['merchant','customer']},
  {pattern:/^\/v1\/merchant\/booking-arrivals$/,roles:['merchant']},
  {pattern:/^\/v1\/customer\/booking-arrivals$/,roles:['customer']},
  {pattern:/^\/v1\/home\/banners$/,roles:['merchant','customer']},
  {pattern:/^\/v1\/relationships\/[a-f0-9-]{36}\/operations\/[a-f0-9-]{36}\/evidence$/i,roles:['merchant','customer']},
  {pattern:/^\/v1\/financial\/(snapshot|contacts|records|changes|queue|statement)$/,roles:['merchant','customer']},
  {pattern:/^\/v1\/engagement\/(settings|surveys|tickets|notifications)$/,roles:['merchant','customer']},
  {pattern:/^\/v1\/engagement\/(surveys|tickets|attachments)\/[a-f0-9-]{36}$/i,roles:['merchant','customer']},
  {pattern:/^\/v1\/merchant\/reports\/(ledger|staff-self)$/,roles:['merchant']},
  {pattern:/^\/v1\/staff\/mine$/,roles:['merchant','customer']},
  {pattern:/^\/v1\/merchant\/staff(?:\/(?:activity|roles|[a-f0-9-]{36}|roles\/[a-f0-9-]{36}))?$/i,roles:['merchant']},
  {pattern:/^\/v1\/subscriptions\/(catalog|mine|notifications)$/,roles:['merchant','customer']},
  { pattern: /^\/v1\/merchant\/contacts$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/contacts\/[a-f0-9-]{36}\/claims$/i, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/claims\/summary$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/relationships$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/amendments$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/booking-settings$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/storefront$/, roles: ['merchant'] },
  { pattern: /^\/v1\/merchant\/bookings$/, roles: ['merchant'] },
  { pattern: /^\/v1\/customer\/relationships$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/stores$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/stores\/[\w-]+$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/merchants\/[\w-]+\/booking-settings$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/merchants\/[\w-]+\/storefront$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/bookings$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/previous-claims$/, roles: ['customer'] },
  { pattern: /^\/v1\/customer\/amendments$/, roles: ['customer'] },
  {
    pattern: /^\/v1\/relationships\/[a-f0-9-]{36}\/(balances|operations|statement|auto-approval|credit-limits)$/i,
    roles: ['merchant', 'customer'],
  },
];

// Preserve actionable read failures without exposing upstream messages or data.
const safeReadErrors = new Map([
  [404, ['not_found', 'الحساب غير متاح لهذه الجلسة.']],
  [409, ['statement_changed', 'تغير الحساب أثناء استخراج الكشف؛ أعد الاستخراج لضمان التطابق.']],
  [422, ['invalid_input', 'تعذر قراءة البيانات؛ تحقق من المرشحات وأعد المحاولة.']],
  [429, ['sync_capacity', 'اتصالات المزامنة كثيرة؛ أعد المحاولة بعد قليل.']],
]);

export function createIdentityFinanceReadProxy({ fetchImpl, financeBaseUrl }) {
  if(typeof fetchImpl !== 'function') throw new TypeError('fetch required');
  const base=new URL(financeBaseUrl);
  if (!['http:','https:'].includes(base.protocol) || base.username || base.password ||
      base.search || base.hash || base.pathname !== '/') {
    throw new TypeError('Invalid private FIN08 origin');
  }
  return async function readFinance({ method, url, authorization, account, workspace }) {
    if(method!=='GET') throw new IdentityError(404,'Not found');
    const path=new URL(url,'http://localhost');
    const match=routeRole.find(item=>item.pattern.test(path.pathname));
    if(!match) throw new IdentityError(404,'Not found');
    if(workspace!==undefined&&(typeof workspace!=='string'||!/^[a-f0-9-]{36}$/i.test(workspace)))throw new IdentityError(400,'Invalid workspace');
    if(!account || (!match.roles.includes(account.role)&&!(workspace&&match.roles.includes('merchant')&&['merchant','customer'].includes(account.role)))) throw new IdentityError(403,'Role not allowed');
    if(typeof authorization!=='string' || !authorization.startsWith('Bearer ')) {
      throw new IdentityError(401,'Authentication required');
    }
    // Forward only supported query input. FIN08 validates cursor ownership and
    // the account-scoped JWT independently.
    const homeSections = path.searchParams.getAll('home_sections');
    const kind = path.searchParams.getAll('kind');
    if (homeSections.length && (!/^\/v1\/financial\/(snapshot|changes)$/.test(path.pathname) ||
        homeSections.length !== 1 || homeSections[0] !== '1')) throw new IdentityError(400,'Invalid query');
    if (kind.length && (path.pathname !== '/v1/financial/queue' ||
        kind.length !== 1 || !['all','activities'].includes(kind[0]))) throw new IdentityError(400,'Invalid query');
    const videos = path.searchParams.getAll('videos');
    const customerStorefront = /^\/v1\/customer\/(?:stores\/[\w-]+|merchants\/[\w-]+\/storefront)$/.test(path.pathname);
    if (videos.length && (!customerStorefront || videos.length !== 1 ||
        videos[0] !== 'metadata')) throw new IdentityError(400,'Invalid query');
    const videoIds = path.searchParams.getAll('video_id');
    if (videoIds.length && (!/^\/v1\/customer\/merchants\/[\w-]+\/storefront$/.test(path.pathname) ||
        videoIds.length !== 1 || videos.length ||
        !/^[A-Za-z0-9_-]{1,80}$/.test(videoIds[0]))) {
      throw new IdentityError(400,'Invalid video query');
    }
    for(const key of path.searchParams.keys()) {
      if (key === 'videos' || key === 'video_id') continue;
      if(!['home_sections','kind','cursor','limit','currency','from','to','q','type','sort','day','status','version'].includes(key)&&!(key==='offset'&&path.pathname.startsWith('/v1/engagement/'))&&!(path.pathname.startsWith('/v1/financial/')&&['after','wait','contact_id','bucket','version','search','totals'].includes(key))) throw new IdentityError(400,'Invalid query');
    }
    const target=new URL(path.pathname+path.search,base);
    const abort=new AbortController();
    const timer=setTimeout(()=>abort.abort(),path.pathname==='/v1/financial/changes'?15000:8000);
    try {
      const result=await fetchImpl(target,{
        method:'GET',
        headers:{authorization,accept:'application/json',...(workspace?{'x-merchant-workspace':workspace}:{})},
        redirect:'error',
        signal:abort.signal
      });
      if(result.status===401 || result.status===403&&!((result.headers.get('content-type')||'').toLowerCase().includes('application/json'))) {
        throw new IdentityError(result.status,'FIN08 access denied');
      }
      if(result.status===404&&path.pathname.startsWith('/v1/engagement/'))throw new IdentityError(404,'المشاركة غير متاحة لهذا الحساب.','not_found');
      if(safeReadErrors.has(result.status)) {
        const [code,message]=safeReadErrors.get(result.status);
        await result.body?.cancel();
        throw new IdentityError(result.status,message,code);
      }
      if(!result.ok&&result.status!==403) throw new IdentityError(503,'Financial data unavailable');
      const type=result.headers.get('content-type') || '';
      if(!type.toLowerCase().includes('application/json')) throw new IdentityError(502,'Invalid financial response');
      // Bound memory and output; never log or cache private financial records.
      const length=Number(result.headers.get('content-length'));
      const storefrontResponse=path.pathname.endsWith('/storefront') ||
        /^\/v1\/customer\/stores\/[\w-]+$/.test(path.pathname);
      const responseLimit=path.pathname==='/v1/home/banners' ? homeBannerRequestLimit : videoIds.length ? 10_667_000 : storefrontResponse ? 28_000_000 : (path.pathname.startsWith('/v1/engagement/')||path.pathname.endsWith('/evidence'))?6_800_000:512_000;
      if(Number.isFinite(length) && length>responseLimit) throw new IdentityError(502,'Response too large');
      const reader=result.body?.getReader();
      if(!reader) throw new IdentityError(502,'Invalid financial response');
      const parts=[];let size=0;
      while(true){
        const {done,value}=await reader.read();
        if(done)break;
        size+=value.length;
        if(size>responseLimit){await reader.cancel();throw new IdentityError(502,'Response too large')}
        parts.push(value);
      }
      const body=Buffer.concat(parts).toString('utf8');
      let data;try {data=JSON.parse(body)}catch{throw new IdentityError(502,'Invalid financial response')}
      if(!data || typeof data!=='object' || Array.isArray(data)) throw new IdentityError(502,'Invalid financial response');
      if(result.status===403){if(Object.hasOwn(COMMERCIAL_ERRORS,data.error))throw new IdentityError(403,COMMERCIAL_ERRORS[data.error],data.error);throw new IdentityError(403,'FIN08 access denied');}
      return data;
    } catch(e) {
      if(e instanceof IdentityError)throw e;
      throw new IdentityError(503,'Financial data unavailable');
    } finally {clearTimeout(timer)}
  };
}
