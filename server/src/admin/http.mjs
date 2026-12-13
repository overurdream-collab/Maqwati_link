import { homeBannerRequestLimit } from '../home_banners.mjs';
import { readFileSync } from 'node:fs';
import { requireAdminPermission } from './permissions.mjs';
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
async function body(req, limit = 8192) {
  if (
    (req.headers['content-type'] ?? '').split(';')[0].trim().toLowerCase() !==
    'application/json'
  )
    throw error(415, 'JSON مطلوب.');
  let size = 0;
  const parts = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw error(413, 'حجم الطلب كبير.');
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
  securityMonitor,
  origin,
  environmentLabel = 'مساحة إدارة خاصة',
}) {
  const expected = validateAdminOrigin(origin);
  // Never accept a request-supplied kind, route, username or peer in this stream.
  const alert = (kind, route) => {
    try {
      securityMonitor?.queueObservation({ service: 'admin', kind, route, durationMs: 0 });
    } catch {
      console.error('[admin] security_observation_unavailable');
    }
  };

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
        const input = await body(req);
        let session;
        try {
          session = auth.login(input, req.socket.remoteAddress);
        } catch (failure) {
          if (failure instanceof ApiError && failure.code === 'rate_limited')
            alert('admin_login_limited', '/admin/api/login');
          throw failure;
        }
        alert('admin_login', '/admin/api/login');
        res.setHeader('set-cookie', cookie(session.id));
        json(200, {
          username: session.username,
          permissions: session.permissions,
          role: session.role,
          csrf: session.csrf,
          environmentLabel,
        });
        return;
      }
      const session = auth.authenticate(req.headers.cookie);
      requireAdminPermission(session, req.method, path);
      if (req.method === 'POST')
        auth.requireCsrf(session, req.headers['x-admin-csrf']);
      if (path === '/admin/api/session' && req.method === 'GET') {
        json(200, {
          username: session.username,
          permissions: session.permissions,
          role: session.role,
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
      if (path === '/admin/api/operational-incidents') {
        if (req.method !== 'GET') throw error(405, 'سجل الأعطال للقراءة فقط.');
        return json(200, await service.operationalIncidents());
      }
      if (path === '/admin/api/home-banners') {
        if (req.method === 'GET') return json(200, await service.homeBanners());
        if (req.method === 'POST')
          return json(200, await service.publishHomeBanners(session.username, await body(req, homeBannerRequestLimit)));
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
      if (path.startsWith('/admin/api/engagement/')) {
        const base = '/admin/api/engagement/';
        if (req.method === 'GET' && path === base + 'settings') {
          json(200, await service.engagement.settings());
          return;
        }
        if (req.method === 'GET' && path === base + 'surveys') {
          json(200, await service.engagement.surveys(url.searchParams));
          return;
        }
        if (req.method === 'GET' && path === base + 'tickets') {
          json(200, await service.engagement.adminTickets(url.searchParams));
          return;
        }
        if (req.method === 'GET' && path === base + 'assignees') {
          json(200, {
            items: auth
              .operators()
              .filter(
                (u) =>
                  u.permissions.includes('*') ||
                  u.permissions.includes('feedback.manage'),
              )
              .map(({ username, role }) => ({ username, role })),
          });
          return;
        }
        const survey = path.match(
          /^\/admin\/api\/engagement\/surveys\/([a-f0-9-]{36})(?:\/(clone|image|results|export))?$/i,
        );
        const response = path.match(
          /^\/admin\/api\/engagement\/surveys\/([a-f0-9-]{36})\/responses\/([a-f0-9-]{36})$/i,
        );
        if (req.method === 'GET' && response) {
          json(
            200,
            await service.engagement.namedResponse(response[1], response[2]),
          );
          return;
        }
        if (req.method === 'GET' && survey) {
          if (!survey[2]) {
            json(200, await service.engagement.survey(survey[1]));
            return;
          }
          if (survey[2] === 'image') {
            const image = await service.engagement.adminSurveyImage(survey[1]);
            res.writeHead(200, {
              'content-type': image.mime,
              'content-length': image.data.length,
            });
            res.end(image.data);
            return;
          }
          if (survey[2] === 'results') {
            json(
              200,
              await service.engagement.reportData(survey[1], url.searchParams),
            );
            return;
          }
          if (survey[2] === 'export') {
            const iterator = service.engagement.exportSurvey(
              survey[1],
              url.searchParams,
            );
            const first = await iterator.next();
            alert('admin_survey_export', '/admin/api/engagement/surveys/:id/export');
            res.writeHead(200, {
              'content-type': 'text/csv; charset=utf-8',
              'content-disposition': `attachment; filename="survey-${survey[1]}.csv"`,
            });
            try {
              const write = async (chunk) => {
                if (res.destroyed) return false;
                if (res.write(chunk)) return true;
                return new Promise((resolve) => {
                  const clear = () => {
                    res.off('drain', drained);
                    res.off('close', closed);
                  };
                  const drained = () => {
                    clear();
                    resolve(true);
                  };
                  const closed = () => {
                    clear();
                    resolve(false);
                  };
                  res.once('drain', drained);
                  res.once('close', closed);
                });
              };
              if (!first.done) await write(first.value);
              for await (const chunk of iterator) {
                if (!(await write(chunk))) break;
              }
              if (!res.destroyed) res.end();
            } finally {
              await iterator.return();
            }
            return;
          }
        }
        const ticket = path.match(
          /^\/admin\/api\/engagement\/tickets\/([a-f0-9-]{36})$/i,
        );
        if (req.method === 'GET' && ticket) {
          json(200, await service.engagement.adminTicket(ticket[1]));
          return;
        }
        const attachment = path.match(
          /^\/admin\/api\/engagement\/attachments\/([a-f0-9-]{36})$/i,
        );
        if (req.method === 'GET' && attachment) {
          const file = await service.engagement.attachment(attachment[1]);
          res.writeHead(200, {
            'content-type': file.mime,
            'content-length': file.data.length,
          });
          res.end(file.data);
          return;
        }
        if (req.method === 'POST') {
          const data = await body(
              req,
              survey?.[2] === 'image' ? 6800000 : 262144,
            ),
            actor = session.username;
          if (path === base + 'settings') {
            json(200, await service.engagement.configure(actor, data));
            return;
          }
          if (path === base + 'profiles-sync') {
            json(200, await service.syncCommercialProfiles(actor, data));
            return;
          }
          if (path === base + 'segments') {
            json(200, await service.engagement.segment(actor, data));
            return;
          }
          if (path === base + 'audience-count') {
            const { audience } = await import('../engagement_validation.mjs');
            json(200, {
              count: await service.engagement.targetCount(
                audience(data.audience),
              ),
            });
            return;
          }
          if (path === base + 'surveys' || (survey && !survey[2])) {
            json(
              200,
              await service.engagement.saveSurvey(actor, data, survey?.[1]),
            );
            return;
          }
          if (survey?.[2] === 'clone') {
            json(
              200,
              await service.engagement.cloneSurvey(actor, survey[1], data),
            );
            return;
          }
          if (survey?.[2] === 'image') {
            json(
              200,
              await service.engagement.surveyImage(actor, survey[1], data),
            );
            return;
          }
          if (ticket) {
            json(
              200,
              await service.engagement.ticketAction(actor, ticket[1], data, {
                assignees: auth
                  .operators()
                  .filter(
                    (u) =>
                      u.permissions.includes('*') ||
                      u.permissions.includes('feedback.manage'),
                  )
                  .map((u) => u.username),
              }),
            );
            return;
          }
        }
      }
      if (path === '/admin/api/staff' && req.method === 'GET') {
        json(200, await service.staff.adminList());
        return;
      }
      const staffStatus = path.match(
        /^\/admin\/api\/staff\/([a-f0-9-]{36})\/status$/i,
      );
      if (staffStatus && req.method === 'POST') {
        json(
          200,
          await service.staff.adminStatus(
            session.username,
            staffStatus[1],
            await body(req),
          ),
        );
        return;
      }
      const template = path.match(
        /^\/admin\/api\/staff\/templates\/([a-z_]+)$/,
      );
      if (template && req.method === 'POST') {
        json(
          200,
          await service.staff.template(
            session.username,
            template[1],
            await body(req),
          ),
        );
        return;
      }
      if (path.startsWith('/admin/api/billing/')) {
        const base = '/admin/api/billing/';
        if (req.method === 'GET' && path === base + 'requests') {
          const data = await service.billing.list(url.searchParams);
          const names = await service.identity.query(
            'SELECT subject::text,role,display_name FROM identity_accounts WHERE subject::text=ANY($1::text[])',
            [data.items.map((r) => r.subject)],
          );
          for (const row of data.items)
            row.account_name =
              names.rows.find(
                (a) => a.subject === row.subject && a.role === row.account_type,
              )?.display_name ?? row.subject;
          json(200, data);
          return;
        }
        if (req.method === 'GET' && path === base + 'settings') {
          json(200, await service.billing.settings());
          return;
        }
        if (req.method === 'GET' && path === base + 'deposits') {
          json(200, await service.billing.deposits());
          return;
        }
        const proofHistory = path.match(
          /^\/admin\/api\/billing\/requests\/([a-f0-9-]{36})\/proofs$/i,
        );
        if (req.method === 'GET' && proofHistory) {
          json(200, await service.billing.proofHistory(proofHistory[1]));
          return;
        }
        const historicalProof = path.match(
          /^\/admin\/api\/billing\/proofs\/([a-f0-9-]{36})$/i,
        );
        if (req.method === 'GET' && historicalProof) {
          const image = await service.billing.historicalProof(
            historicalProof[1],
          );
          res.writeHead(200, {
            'content-type': image.mime,
            'content-length': image.data.length,
          });
          res.end(image.data);
          return;
        }
        const proof = path.match(
          /^\/admin\/api\/billing\/requests\/([a-f0-9-]{36})\/proof$/i,
        );
        if (req.method === 'GET' && proof) {
          const image = await service.billing.proof(proof[1]);
          res.writeHead(200, {
            'content-type': image.mime,
            'content-length': image.data.length,
          });
          res.end(image.data);
          return;
        }
        if (req.method === 'POST') {
          const data = await body(req);
          if (path === base + 'trials') {
            json(
              200,
              await service.billing.configureTrial(session.username, data),
            );
            return;
          }
          if (path === base + 'policy') {
            json(200, await service.billing.policy(session.username, data));
            return;
          }
          const accountStatus = path.match(
            /^\/admin\/api\/billing\/payment-accounts\/([a-f0-9-]{36})\/status$/i,
          );
          if (accountStatus) {
            json(
              200,
              await service.billing.paymentAccountStatus(
                session.username,
                accountStatus[1],
                data,
              ),
            );
            return;
          }
          if (path === base + 'payment-accounts') {
            json(
              200,
              await service.billing.paymentAccount(session.username, data),
            );
            return;
          }
          const action = path.match(
            /^\/admin\/api\/billing\/requests\/([a-f0-9-]{36})\/(review|verify-deposit|approve)$/i,
          );
          if (action) {
            json(
              200,
              await service.billing[
                action[2] === 'verify-deposit' ? 'verifyDeposit' : action[2]
              ](session.username, action[1], data),
            );
            return;
          }
        }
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
          if (
            !['merchant', 'customer'].includes(data.account_type) ||
            !['basic', 'silver', 'gold'].includes(data.tier)
          )
            throw error(422, 'اختر نوع الحساب وفئة الباقة.');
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
        if (subscription?.[2] === 'assign')
          throw error(410, 'يجب تفعيل الاشتراك من طلب موثق وإيداع متحقق منه.');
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
      if (res.headersSent) {
        res.destroy();
        return;
      }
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
