import { readFileSync } from 'node:fs';
import { ApiError } from '../validation.mjs';

export function validateAdminOrigin(value) {
  const url = new URL(value);
  if (
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    !['', '/'].includes(url.pathname) ||
    !(
      url.protocol === 'https:' ||
      (url.protocol === 'http:' &&
        ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname))
    )
  ) {
    throw new Error(
      'Admin requires a clean HTTPS origin (HTTP is allowed only on loopback)',
    );
  }
  return url.origin;
}
const security = {
  'cache-control': 'no-store',
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
  'referrer-policy': 'no-referrer',
  'permissions-policy': 'camera=(), microphone=(), geolocation=()',
  'content-security-policy':
    "default-src 'self'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; media-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
};
const error = (status, message) =>
  new ApiError(status, 'admin_request', message);
async function body(req) {
  if (
    (req.headers['content-type'] ?? '').split(';')[0].trim().toLowerCase() !==
    'application/json'
  )
    throw error(415, 'JSON مطلوب.');
  let size = 0;
  const parts = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > 8192) throw error(413, 'حجم الطلب كبير.');
    parts.push(chunk);
  }
  let value;
  try {
    value = JSON.parse(Buffer.concat(parts).toString('utf8'));
  } catch {
    throw error(400, 'طلب غير صالح.');
  }
  if (!value || typeof value !== 'object' || Array.isArray(value))
    throw error(400, 'طلب غير صالح.');
  return value;
}

export function createAdminHandler({
  service,
  auth,
  origin,
  environmentLabel = 'مساحة إدارة خاصة',
}) {
  const expected = validateAdminOrigin(origin);
  const secureCookie = expected.startsWith('https:');
  const cookie = (id, clear = false) =>
    `maqwati_admin=${id}; Path=/admin; HttpOnly; SameSite=Strict; Max-Age=${clear ? 0 : 14400}${secureCookie ? '; Secure' : ''}`;
  const assets = new Map([
    [
      '/admin/',
      [
        'text/html; charset=utf-8',
        new URL('../../admin/index.html', import.meta.url),
      ],
    ],
    [
      '/admin/app.js',
      [
        'text/javascript; charset=utf-8',
        new URL('../../admin/app.js', import.meta.url),
      ],
    ],
    [
      '/admin/style.css',
      [
        'text/css; charset=utf-8',
        new URL('../../admin/style.css', import.meta.url),
      ],
    ],
    [
      '/admin/cairo.ttf',
      [
        'font/ttf',
        new URL('../../../assets/fonts/Cairo-Variable.ttf', import.meta.url),
      ],
    ],
  ]);
  // Load the fixed allowlist once; URL paths never become filesystem paths.
  for (const [path, [type, file]] of assets)
    assets.set(path, [type, readFileSync(file)]);
  return async (req, res) => {
    for (const [key, value] of Object.entries(security))
      res.setHeader(key, value);
    const json = (status, value) => {
      res.writeHead(status, {
        'content-type': 'application/json; charset=utf-8',
      });
      res.end(JSON.stringify(value));
    };
    try {
      if (req.headers.host !== new URL(expected).host)
        throw error(403, 'عنوان الخدمة غير صالح.');
      const url = new URL(req.url, expected);
      const path = url.pathname;
      if (req.method === 'GET' && (path === '/' || path === '/admin')) {
        res.writeHead(302, { location: '/admin/' });
        res.end();
        return;
      }
      if (req.method === 'GET' && assets.has(path)) {
        const [type, data] = assets.get(path);
        res.writeHead(200, { 'content-type': type });
        res.end(data);
        return;
      }
      if (req.method === 'POST' && req.headers.origin !== expected)
        throw error(403, 'مصدر الطلب غير صالح.');
      if (path === '/admin/api/login' && req.method === 'POST') {
        const session = auth.login(await body(req), req.socket.remoteAddress);
        res.setHeader('set-cookie', cookie(session.id));
        json(200, {
          username: session.username,
          csrf: session.csrf,
          environmentLabel,
        });
        return;
      }
      const session = auth.authenticate(req.headers.cookie);
      if (req.method === 'POST')
        auth.requireCsrf(session, req.headers['x-admin-csrf']);
      if (path === '/admin/api/session' && req.method === 'GET') {
        json(200, {
          username: session.username,
          csrf: session.csrf,
          environmentLabel,
        });
        return;
      }
      if (path === '/admin/api/logout' && req.method === 'POST') {
        auth.logout(session);
        res.setHeader('set-cookie', cookie('', true));
        json(200, { ok: true });
        return;
      }
      if (path === '/admin/api/overview' && req.method === 'GET') {
        json(200, await service.overview());
        return;
      }
      if (path === '/admin/api/plans' && req.method === 'GET') {
        json(200, await service.plans());
        return;
      }
      if (path === '/admin/api/services' && req.method === 'GET') {
        json(200, await service.services());
        return;
      }
      const list = path.match(
        /^\/admin\/api\/(accounts|stores|bookings|movements|studio|subscriptions|audit)$/,
      );
      if (list && req.method === 'GET') {
        json(200, await service.list(list[1], url.searchParams));
        return;
      }
      const media = path.match(
        /^\/admin\/api\/studio\/([^/]+)\/([^/]+)\/content$/,
      );
      if (media && req.method === 'GET') {
        const item = await service.studioContent(
          decodeURIComponent(media[1]),
          decodeURIComponent(media[2]),
        );
        const total = item.data.length;
        let start = 0,
          end = total - 1,
          status = 200;
        if (req.headers.range) {
          const range = req.headers.range.match(/^bytes=(\d*)-(\d*)$/);
          if (!range || (!range[1] && !range[2]))
            throw error(416, 'نطاق غير صالح.');
          if (!range[1]) {
            const suffix = Number(range[2]);
            if (!Number.isSafeInteger(suffix) || suffix < 1)
              throw error(416, 'نطاق غير صالح.');
            start = Math.max(0, total - suffix);
          } else {
            start = Number(range[1]);
            end = range[2] ? Number(range[2]) : end;
          }
          if (
            !Number.isSafeInteger(start) ||
            !Number.isSafeInteger(end) ||
            start >= total ||
            start > end
          ) {
            res.setHeader('content-range', `bytes */${total}`);
            throw error(416, 'نطاق غير صالح.');
          }
          end = Math.min(end, total - 1);
          status = 206;
          res.setHeader('content-range', `bytes ${start}-${end}/${total}`);
        }
        res.writeHead(status, {
          'content-type': item.mime,
          'content-length': end - start + 1,
          'accept-ranges': 'bytes',
        });
        res.end(item.data.subarray(start, end + 1));
        return;
      }
      if (req.method === 'POST') {
        const data = await body(req);
        const actor = session.username;
        const plan = path.match(/^\/admin\/api\/plans(?:\/([a-f0-9-]{36}))?$/i);
        if (plan) {
          json(200, await service.savePlan(actor, data, plan[1]));
          return;
        }
        const serviceRoute = path.match(/^\/admin\/api\/services\/([a-z_]+)$/);
        if (serviceRoute) {
          json(200, await service.setService(actor, serviceRoute[1], data));
          return;
        }
        const revoke = path.match(
          /^\/admin\/api\/accounts\/([a-f0-9-]{36})\/revoke-sessions$/i,
        );
        if (revoke) {
          json(200, await service.revokeSessions(actor, revoke[1], data));
          return;
        }
        const store = path.match(/^\/admin\/api\/stores\/([^/]+)\/visibility$/);
        if (store) {
          json(
            200,
            await service.moderateStore(
              actor,
              decodeURIComponent(store[1]),
              data,
            ),
          );
          return;
        }
        const mediaRoute = path.match(
          /^\/admin\/api\/studio\/([^/]+)\/([^/]+)\/visibility$/,
        );
        if (mediaRoute) {
          json(
            200,
            await service.moderateMedia(
              actor,
              decodeURIComponent(mediaRoute[1]),
              decodeURIComponent(mediaRoute[2]),
              data,
            ),
          );
          return;
        }
        const subscription = path.match(
          /^\/admin\/api\/subscriptions\/([^/]+)\/(assign|status)$/,
        );
        if (subscription) {
          json(
            200,
            await (subscription[2] === 'assign'
              ? service.assignPlan(
                  actor,
                  decodeURIComponent(subscription[1]),
                  data,
                )
              : service.subscriptionStatus(
                  actor,
                  decodeURIComponent(subscription[1]),
                  data,
                )),
          );
          return;
        }
      }
      throw error(404, 'المسار غير متاح.');
    } catch (failure) {
      const status =
        failure instanceof ApiError
          ? failure.status
          : failure instanceof URIError
            ? 400
            : 500;
      json(status, {
        message:
          status === 500
            ? 'تعذر تنفيذ الطلب. تحقق من اتصال الخدمة ثم أعد المحاولة.'
            : failure.message,
      });
    }
  };
}
