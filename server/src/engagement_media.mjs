import sharp from 'sharp';
import { ApiError } from './validation.mjs';
import { receipt } from './subscriptions.mjs';
let processing = 0;
export async function engagementImage(body) {
  const { bytes } = receipt({
    receipt_mime: body.attachment_mime,
    receipt_base64: body.attachment_base64,
  });
  if (processing >= 2)
    throw new ApiError(429, 'image_busy', 'المعالجة مشغولة. حاول بعد قليل.');
  processing++;
  try {
    // Re-encoding deliberately strips EXIF/GPS/XMP and original filenames.
    // Deposit evidence uses the separate original-preserving receipt path.
    const data = await sharp(bytes, {
      limitInputPixels: 20000000,
      failOn: 'error',
    })
      .timeout({ seconds: 5 })
      .rotate()
      .resize({
        width: 1600,
        height: 1600,
        fit: 'inside',
        withoutEnlargement: true,
      })
      .webp({ quality: 82, effort: 4 })
      .toBuffer();
    if (data.length > 2000000)
      throw new Error('Output exceeds attachment size');
    return { data, mime: 'image/webp' };
  } catch {
    throw new ApiError(
      422,
      'invalid_attachment',
      'اختر صورة صالحة وأصغر حجمًا.',
    );
  } finally {
    processing--;
  }
}
