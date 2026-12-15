import { ApiError } from './validation.mjs';

const videoMimes = new Set(['video/mp4', 'video/webm', 'video/quicktime']);

export function writeStudioVideo(res, storefront, videoId, range) {
  const matching = storefront.media.filter((item) => item.id === videoId);
  const clip = matching[0];
  if (matching.length !== 1 || clip.kind !== 'video' ||
      !videoMimes.has(clip.mime) || typeof clip.data_base64 !== 'string') {
    throw new ApiError(404, 'not_found', 'Video not found');
  }
  const bytes = Buffer.from(clip.data_base64, 'base64');
  if (!bytes.length || bytes.length > 8_000_000) {
    throw new ApiError(404, 'not_found', 'Video not found');
  }
  const common = {
    'cache-control': 'private, no-store',
    'x-content-type-options': 'nosniff',
    'accept-ranges': 'bytes',
  };
  let first = 0, last = bytes.length - 1;
  if (range !== undefined) {
    const match = /^bytes=(\d{0,16})-(\d{0,16})$/.exec(range);
    let valid = match && (match[1] || match[2]);
    if (valid) {
      if (match[1]) {
        first = Number(match[1]);
        if (match[2]) last = Math.min(last, Number(match[2]));
      } else {
        const suffix = Number(match[2]);
        first = Math.max(0, bytes.length - suffix);
      }
      valid = Number.isSafeInteger(first) && first <= last;
    }
    if (!valid) {
      res.writeHead(416, {...common, 'content-range': `bytes */${bytes.length}`});
      return res.end();
    }
    common['content-range'] = `bytes ${first}-${last}/${bytes.length}`;
  }
  const payload = bytes.subarray(first, last + 1);
  res.writeHead(range === undefined ? 200 : 206, {
    ...common, 'content-type': clip.mime, 'content-length': payload.length,
  });
  return res.end(payload);
}
