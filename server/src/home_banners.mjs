import sharp from 'sharp';
import {createHash, randomUUID} from 'node:crypto';
import {ApiError} from './validation.mjs';

const invalid = message => new ApiError(400, 'invalid_home_banner', message);
const rasterFormats = new Map([['image/jpeg','jpeg'],['image/png','png']]);
let processing=0;
const maxImageBytes = 300_000;
export const homeBannerRequestLimit = 2_900_000;
const builtinIds = new Set([
  'welcome-blue','close-yellow','eyes-blue','welcome-purple','close-pink',
  'welcome-red','happiness-pink',
]);

// Fully decode/re-encode with the existing server image engine. Do not
// publish metadata, original filenames, animated images or external URLs.
async function sanitizeBanner(mime, raw) {
  const bytes=Buffer.from(raw,'base64');
  if (bytes.toString('base64') !== raw) throw invalid('ترميز الصورة غير صحيح.');
  if (processing>=2) throw new ApiError(429,'home_banner_busy','حاول بعد قليل.');
  processing++;
  try {
    const image=sharp(bytes,{limitInputPixels:1920*1080,failOn:'error'})
      .timeout({seconds:5});
    const info=await image.metadata();
    const rotated=info.orientation>=5&&info.orientation<=8;
    const width=rotated?info.height:info.width, height=rotated?info.width:info.height;
    if(info.format!==rasterFormats.get(mime)||!width||!height||
       width>1920||height>1080||(info.pages??1)!==1)
      throw new Error('Invalid dimensions or format');
    const oriented=image.rotate();
    const sanitized=await (mime==='image/jpeg'
      ? oriented.jpeg({quality:84})
      : oriented.png()).toBuffer();
    if(sanitized.length>maxImageBytes)
      throw new Error('Encoded image too large');
    return sanitized.toString('base64');
  } catch {
    throw invalid('اختر صورة ثابتة وصالحة لا تزيد عن 1920 × 1080 و300 كيلوبايت بعد المعالجة.');
  } finally{processing--;}
}

export async function normalizeHomeBannerUpdate(body, previousItems=[]) {
  const {version,use_builtins,items,reason} = body;
  if (!Number.isSafeInteger(version) || version < 0 || version >= 2147483647 ||
      typeof use_builtins !== 'boolean' || !Array.isArray(items) ||
      items.length > 7 || (use_builtins && items.length !== 0) ||
      typeof reason !== 'string' || reason.trim().length < 3 ||
      reason.trim().length > 250)
    throw invalid('تحقق من النسخة وقائمة الإعلانات وسبب النشر.');
  const builtins = new Set();
  const normalized=[];
  const reusedIds=new Set();
  for (const item of items) {
    if (!item || !['merchant','customer','all'].includes(item.audience) ||
        typeof item.label !== 'string' || !item.label.trim() ||
        item.label.trim().length > 90)
      throw invalid('حدد وصفًا وجمهورًا صالحين لكل إعلان.');
    const audience=item.audience, label=item.label.trim();
    if (item.asset_id != null) {
      if (!builtinIds.has(item.asset_id) || builtins.has(item.asset_id) ||
          item.mime != null || item.data_base64 != null)
        throw invalid('اختر إعلانًا أصليًا معروفًا دون تكراره.');
      builtins.add(item.asset_id);
      normalized.push({id:randomUUID(),audience,label,asset_id:item.asset_id});
      continue;
    }
    const {mime,data_base64} = item;
    if (!rasterFormats.has(mime) || typeof data_base64 !== 'string' ||
        data_base64.length > maxImageBytes/3*4)
      throw invalid('الصورة يجب أن تكون JPEG أو PNG بحد أقصى 300 كيلوبايت.');
    const previous=previousItems.find(prev=>prev.id===item.id&&prev.mime===mime&&prev.data_base64===data_base64);
    if(previous && reusedIds.has(previous.id))
      throw invalid('لا تضف الصورة المنشورة نفسها مرتين.');
    if(previous)reusedIds.add(previous.id);
    normalized.push({id:previous?.id??randomUUID(),audience,label,mime,
      data_base64:previous?previous.data_base64:await sanitizeBanner(mime,data_base64)});
  }
  return {version,use_builtins,reason:reason.trim(),items:normalized};
}

export async function readHomeBanners(db, role) {
  const {rows:[row]}=await db.query(
    'SELECT version,use_builtins,items FROM platform_home_banners WHERE singleton');
  if (!row) throw new ApiError(503,'home_banners_unavailable','الإعلانات غير متاحة.');
  if (!role) return row;
  return {...row,items:row.items
    .filter(item=>item.audience==='all'||item.audience===role)
    .map(({audience,...item})=>item)};
}

export async function updateHomeBanners(db, actor, {version,use_builtins,items,reason}) {
  const before=await readHomeBanners(db);
  // Compare-and-swap protects against overwriting a different admin's edit.
  const {rows:[after]}=await db.query(
    'UPDATE platform_home_banners SET version=version+1,use_builtins=$2,items=$3::jsonb,updated_at=now() WHERE singleton AND version=$1 RETURNING version,use_builtins,items',
    [version,use_builtins,JSON.stringify(items)]);
  if(!after)throw new ApiError(409,'home_banner_conflict','تغيرت الإعلانات. حدّث الصفحة ثم أعد المحاولة.');
  const summary=row=>({...row,items:row.items.map(({data_base64,...item})=>({
    ...item,...(data_base64?{sha256:createHash('sha256').update(Buffer.from(data_base64,'base64')).digest('hex')}:{})
  }))});
  await db.query(
    'INSERT INTO admin_audit_events(id,actor,action,entity_id,before_value,after_value,reason) VALUES($1,$2,$3,$4,$5::jsonb,$6::jsonb,$7)',
    [randomUUID(),actor,'home_banners.published','platform-home',JSON.stringify(summary(before)),JSON.stringify(summary(after)),reason]);
  return after;
}
