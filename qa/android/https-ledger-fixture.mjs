// Disposable loopback TLS gateway. Never assembled into a production image.
import {createServer} from 'node:https';
import {request} from 'node:http';
import {readFileSync} from 'node:fs';

const [keyFile, certFile] = process.argv.slice(2);
const target = 'http://127.0.0.1:8788';
const actors = new Map();
for (const [role, user] of [['merchant', 'merchant'], ['customer', 'linked']]) {
  const res = await fetch(target + '/qa/session?actor=' + user);
  if (!res.ok) throw Error('Fixture session setup failed');
  const account = await res.json();
  if (account.role !== role || typeof account.token !== 'string') throw Error('Role mismatch');
  actors.set('Bearer ' + account.token, role);
}
const served = {merchant:0, customer:0};
let ran = new Set();
const server = createServer({
  key: readFileSync(keyFile), cert: readFileSync(certFile), minVersion:'TLSv1.2',
}, (incoming, outgoing) => {
  const url = new URL(incoming.url, 'https://10.0.2.2:9443');
  if (url.origin !== 'https://10.0.2.2:9443' || !['GET','POST'].includes(incoming.method)) return outgoing.writeHead(405).end();
  if (incoming.method === 'GET' && url.pathname === '/__android_qa_ready' && url.search === '') {
    return outgoing.writeHead(200, {'content-type':'application/json'}).end(JSON.stringify({ready:true,served}));
  }
  const isSession = incoming.method === 'GET' && url.pathname === '/qa/session' && ['/qa/session?actor=merchant','/qa/session?actor=linked'].includes(url.pathname + url.search);
  if (!isSession && !url.pathname.startsWith('/v1/')) return outgoing.writeHead(404).end();
  const role = actors.get(incoming.headers.authorization);
  if (!isSession && !role) return outgoing.writeHead(401).end();
  const headers = incoming.headers.authorization ? {authorization:incoming.headers.authorization} : {};
  if (incoming.method === 'POST') {
    const route = url.pathname;
    const permitted = url.search === '' && (
      (role === 'merchant' && (route === '/v1/merchant/claims' ||
        /^\/v1\/relationships\/[\w-]+\/operations\/[\w-]+\/decision$/.test(route))) ||
      (role === 'customer' && (/^\/v1\/relationships\/[\w-]+\/operations$/.test(route) ||
        /^\/v1\/customer\/previous-claims\/[\w-]+\/decision$/.test(route)))
    );
    if (!permitted) return outgoing.writeHead(405).end();
    for (const name of ['content-type','content-length','idempotency-key']) {
      if (incoming.headers[name] !== undefined) headers[name] = incoming.headers[name];
    }
  }
  const forward = request(target + url.pathname + url.search, { method: incoming.method, headers,
  }, upstream => {
    outgoing.writeHead(upstream.statusCode, {'content-type':'application/json','cache-control':'no-store'});
    if (url.pathname === '/v1/financial/snapshot' && role && upstream.statusCode === 200) {
      served[role]++;
      if (!ran.has(role)) { console.log('Fin08 HTTPS snapshot 200: ' + role); ran.add(role); }
    }
    if (incoming.method === 'POST') console.log('Ledger UI write result',role,url.pathname.replace(/[a-f0-9-]{36}/g,'{id}'),upstream.statusCode);
    upstream.pipe(outgoing);
  });
  forward.on('error', () => outgoing.destroy());
  outgoing.on('close', () => { if (!outgoing.writableEnded) forward.destroy(); });
  incoming.pipe(forward);
});
server.listen(9443, '127.0.0.1');
