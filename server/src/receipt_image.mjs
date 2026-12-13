import sharp from 'sharp';
import {ApiError} from './validation.mjs';
// Keep original proof bytes/hash. Only inspect a bounded raster header so an
// authenticated upload cannot ask a client to allocate an enormous bitmap.
export async function assertReceiptImage({bytes,mime}){
 try{
  const info=await sharp(bytes,{limitInputPixels:16000000,failOn:'error',animated:false}).metadata();
  const expected={'image/png':'png','image/jpeg':'jpeg','image/webp':'webp'}[mime];
  if(info.format!==expected||!info.width||!info.height||info.width>8000||info.height>8000||info.width*info.height>16000000||(info.pages??1)>1)throw new Error('Invalid raster dimensions');
 }catch{throw new ApiError(422,'invalid_input','صورة الإشعار غير صالحة أو كبيرة الأبعاد. اختر صورة ثابتة أصغر.');}
}
