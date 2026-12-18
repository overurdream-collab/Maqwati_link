import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { IdentityError } from './identity_logic.mjs';

export const merchantStudioVideoPath = /^\/v1\/merchant\/storefront\/videos\/[\w-]{1,80}$/;
const limit = 8_000_000;
const mime = new Set(['video/mp4','video/webm','video/quicktime']);
const privateHeaders = {
  'cache-control':'private, no-store', 'x-content-type-options':'nosniff', 'accept-ranges':'bytes',
};
const upstreamError = () => new IdentityError(502, 'Video unavailable');

export async function streamMerchantStudioVideo({req,res,account,fetchImpl,financeBaseUrl}) {
  if (account?.role !== 'merchant') throw new IdentityError(403,'Role not allowed');
  const {authorization,range} = req.headers;
  if (typeof authorization !== 'string' || !authorization.startsWith('Bearer ')) {
    throw new IdentityError(401,'Authentication required');
  }
  if (req.method!=='GET' || !merchantStudioVideoPath.test(req.url) || req.headers['x-merchant-workspace']) {
    throw new IdentityError(400,'Invalid video request');
  }
  const base = new URL(financeBaseUrl);
  const upstream = new URL(req.url,base);
  const abort = new AbortController();
  const onClose = () => abort.abort();
  res.once('close',onClose);
  const headersTimer = setTimeout(onClose,8000);
  const bodyTimer = setTimeout(onClose,120000);
  try {
    const response=await fetchImpl(upstream,{
      method:'GET', redirect:'error', signal:abort.signal,
      headers:{authorization,accept:'video/*','accept-encoding':'identity',
        ...(typeof range==='string' && !req.headers['if-range'] ? {range}: {})},
    });
    clearTimeout(headersTimer);
    if ([401,403,404].includes(response.status)) throw new IdentityError(response.status,'Video unavailable');
    if (response.status===416) {
      const contentRange=response.headers.get('content-range');
      if (!/^bytes \*\/[1-9]\d{0,6}$/.test(contentRange || '') || Number(contentRange.split('/')[1])>limit) throw upstreamError();
      res.writeHead(416,{...privateHeaders,'content-range':contentRange,'content-length':'0'});
      return res.end();
    }
    if (![200,206].includes(response.status)) throw upstreamError();
    const type=response.headers.get('content-type');
    const length=Number(response.headers.get('content-length'));
    const encoding=response.headers.get('content-encoding');
    if (!mime.has(type) || !Number.isSafeInteger(length) || length<1 || length>limit ||
        !response.body || (encoding && encoding!=='identity')) throw upstreamError();
    const headers={...privateHeaders,'content-type':type,'content-length':String(length)};
    if (response.status===206) {
      const contentRange=response.headers.get('content-range');
      const match=/^bytes (\d{1,7})-(\d{1,7})\/([1-9]\d{0,6})$/.exec(contentRange || '');
      if (!match) throw upstreamError();
      const [,first,last,total]=match.map(Number);
      if (last-first+1!==length || last>=total || total>limit) throw upstreamError();
      headers['content-range']=contentRange;
    }
    let shipped=0;
    const bounded=new Transform({transform(chunk,_encoding,cb){
      shipped+=chunk.length;
      cb(shipped>length ? upstreamError():null,chunk);
    },flush(cb){cb(shipped===length?null:upstreamError())}});
    res.writeHead(response.status,headers);
    await pipeline(Readable.fromWeb(response.body),bounded,res,{signal:abort.signal});
  } catch (err) {
    if (res.headersSent) {res.destroy();return;}
    if (err instanceof IdentityError) throw err;
    throw upstreamError();
  } finally {
    clearTimeout(headersTimer);
    clearTimeout(bodyTimer);
    res.removeListener('close',onClose);
    abort.abort();
  }
}
