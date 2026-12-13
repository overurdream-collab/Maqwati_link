import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';

const uuid = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
const idPattern = new RegExp('^' + uuid + '$', 'i');
const inbox = process.env.SUPPORT_FIXTURE_INBOX;
if (!idPattern.test(inbox ?? '')) throw Error('Set SUPPORT_FIXTURE_INBOX');
const ld = 'http://127.0.0.1:39218';
const port = 39219;
const origin = 'http://127.0.0.1:' + port;
const prefix = '/api/v1/widget/chat/conversations/';
const staticFiles = new Map(await Promise.all([
  ['/support', 'index.html', 'text/html; charset=utf-8'],
  ['/support.js', 'support.js', 'text/javascript; charset=utf-8'],
  ['/support.css', 'support.css', 'text/css; charset=utf-8'],
].map(async ([url, file, mime]) => [
  url, [mime, await readFile(new URL(file, import.meta.url))],
])));
function json(res, status, data = {}) {
  res.writeHead(status, {'Content-Type': 'application/json; charset=utf-8'});
  res.end(JSON.stringify(data));
}
function ticket(data) {
  return {
    status: data.conversation?.status,
    messages: Array.isArray(data.messages) ? data.messages
      .filter(m => typeof m.text_content === 'string' && m.text_content.trim())
      .map(m => ({text: m.text_content, author: m.author?.type === 'agent' ? 'agent' : 'visitor'})) : [],
  };
}
const server = createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Content-Security-Policy',
    "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
  if (req.headers.host !== '127.0.0.1:' + port) return json(res, 403);
  const asset = staticFiles.get(req.url);
  if (req.method === 'GET' && asset) {
    res.writeHead(200, {'Content-Type': asset[0]});
    return res.end(asset[1]);
  }
  const creating = req.method === 'POST' && req.url === '/ticket';
  const candidate = req.method === 'GET' && req.url?.startsWith('/ticket/')
    ? req.url.slice(8) : '';
  if (!creating && !idPattern.test(candidate)) return json(res, 404);
  const headers = {'X-Libredesk-Inbox-ID': inbox, Accept: 'application/json'};
  let body;
  if (creating) {
    if (req.headers.origin !== origin ||
        req.headers['content-type'] !== 'application/json') return json(res, 403);
    const chunks = [];
    let length = 0;
    try {
      for await (const chunk of req.iterator({destroyOnReturn:false})) {
        if ((length += chunk.length) > 8192) {
          req.resume();
          return json(res, 413);
        }
        chunks.push(chunk);
      }
      const data = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      if (Object.keys(data).length !== 1 ||
          typeof data.message !== 'string' ||
          !data.message.trim() || data.message.length > 500) {
        return json(res, 400);
      }
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify({
        subject: 'بلاغ مقوتي التجريبي', message: data.message.trim(),
      });
    } catch {
      return json(res, 400);
    }
  } else {
    const auth = req.headers.authorization;
    if (!/^Bearer [A-Za-z0-9._~-]{20,2048}$/.test(auth ?? '')) return json(res, 401);
    headers.Authorization = auth;
  }
  try {
    const upstream = await fetch(ld + prefix + (creating ? 'init' : candidate), {
      headers, body, method: req.method, signal: AbortSignal.timeout(5000), redirect: 'error',
    });
    if (!upstream.ok) {
      await upstream.body?.cancel();
      return json(res, [400, 401, 403, 404, 429].includes(upstream.status) ? upstream.status : 502);
    }
    const {data} = await upstream.json();
    if (creating) {
      const id = data.conversation?.uuid;
      if (!idPattern.test(id ?? '') || typeof data.session_token !== 'string') return json(res, 502);
      return json(res, 201, {id, token: data.session_token, ...ticket(data)});
    }
    return json(res, 200, ticket(data));
  } catch {
    return json(res, 502);
  }
});
server.requestTimeout = 15000;
server.listen(port, '127.0.0.1');
