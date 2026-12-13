import { readFile, rename, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { sendTelegram } from './telegram.mjs';

const initial = { failures: 0, successes: 0, announcedDown: false };
const reasonCopy = {
  timeout: 'انتهت مهلة الاتصال',
  dns: 'تعذر حل عنوان الخادم',
  tls: 'تعذر التحقق من اتصال HTTPS',
  unreachable: 'تعذر الاتصال',
  unexpected: 'استجابة صحة غير متوقعة',
  http: 'أعادت الخدمة حالة HTTP غير جاهزة',
};

export function publicHealthUrl(raw) {
  const url = new URL(raw);
  if (url.protocol !== 'https:' || url.username || url.password ||
      url.search || url.hash || url.port || url.pathname !== '/healthz' ||
      !url.hostname.includes('.') || /^[0-9.]+$/.test(url.hostname) ||
      /\.(localhost|local|internal)$/.test(url.hostname))
    throw Error('Configure the public Maqwati HTTPS /healthz endpoint');
  return url;
}

export async function probe(url, { fetchImpl = fetch, timeoutMs = 5000 } = {}) {
  const signal = AbortSignal.timeout(timeoutMs);
  try {
    const response = await fetchImpl(url, {
      redirect: 'manual',
      headers: { Accept: 'application/json', 'Cache-Control': 'no-cache' },
      signal,
    });
    if (response.status !== 200) {
      await response.body?.cancel();
      return { ok: false, reason: 'http' };
    }
    if (!response.headers.get('content-type')?.toLowerCase().startsWith('application/json') ||
        !response.body) {
      await response.body?.cancel();
      return { ok: false, reason: 'unexpected' };
    }
    const reader = response.body.getReader();
    const parts = [];
    let bytes = 0;
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        bytes += value.byteLength;
        if (bytes > 2048) {
          await reader.cancel();
          return { ok: false, reason: 'unexpected' };
        }
        parts.push(Buffer.from(value));
      }
    } finally {
      reader.releaseLock();
    }
    try {
      return JSON.parse(Buffer.concat(parts).toString('utf8'))?.status === 'ready'
        ? { ok: true } : { ok: false, reason: 'unexpected' };
    } catch {
      return { ok: false, reason: 'unexpected' };
    }
  } catch (error) {
    const code = error.cause?.code ?? '';
    const reason = signal.aborted || error.name === 'TimeoutError' ? 'timeout'
      : ['ENOTFOUND', 'EAI_AGAIN'].includes(code) ? 'dns'
      : /^(ERR_TLS|CERT_|DEPTH_ZERO|UNABLE_TO_)/.test(code) ? 'tls'
      : 'unreachable';
    return { ok: false, reason };
  }
}

export async function updateHealth(state, sample, send) {
  const next = {
    failures: sample.ok ? 0 : Math.min(3, state.failures + 1),
    successes: sample.ok ? Math.min(2, state.successes + 1) : 0,
    announcedDown: state.announcedDown,
  };
  const outage = next.failures === 3 && !next.announcedDown;
  const recovery = next.successes === 2 && next.announcedDown;
  if (!outage && !recovery) return { state: next };
  const notice = outage
    ? `مقوتي لينك — تعذّر الوصول إلى خدمة التطبيق من نقطة مراقبة خارجية بعد 3 فحوصات متتالية. السبب المرصود: ${reasonCopy[sample.reason] ?? reasonCopy.unreachable}. هذا لا يحدد إن كان السبب انطفاء الخادم أو مشكلة اتصال.`
    : 'مقوتي لينك — عاد الوصول إلى خدمة التطبيق من نقطة المراقبة الخارجية بعد فحصين ناجحين.';
  try {
    await send(notice);
    next.announcedDown = outage;
    return { state: next, sent: outage ? 'outage' : 'recovery' };
  } catch {
    return { state: next, retry: true };
  }
}

async function savedState(path) {
  try {
    const s = JSON.parse(await readFile(path, 'utf8'));
    if (![s.failures,s.successes].every(Number.isSafeInteger) ||
        s.failures < 0 || s.failures > 3 || s.successes < 0 || s.successes > 2 ||
        typeof s.announcedDown !== 'boolean') throw new Error();
    return s;
  } catch (error) {
    if (error.code !== 'ENOENT') throw Error('External health monitor state is unavailable');
    return initial;
  }
}

async function main() {
  let target;
  try { target = publicHealthUrl(process.env.MAQWATI_EXTERNAL_HEALTH_URL); }
  catch { throw Error('External health URL is missing or invalid'); }
  const token = process.env.TELEGRAM_MONITOR_BOT_TOKEN;
  const chatId = process.env.TELEGRAM_MONITOR_CHAT_ID;
  if (!token || !chatId) throw Error('Configure Telegram on the separate monitoring host');
  const stateFile = process.env.MAQWATI_EXTERNAL_STATE_FILE || '/state/monitor.json';
  let state = await savedState(stateFile);
  const shutdown = new AbortController();
  for (const sig of ['SIGINT','SIGTERM']) process.once(sig, () => shutdown.abort());
  while (!shutdown.signal.aborted) {
    const sample = await probe(target);
    const result = await updateHealth(state, sample, text => sendTelegram({token,chatId,text}));
    state = result.state;
    await writeFile(stateFile+'.tmp', JSON.stringify(state), {mode:0o600});
    await rename(stateFile+'.tmp', stateFile);
    if (result.retry) console.error('[external-health] alert retry pending');
    try { await sleep(60000, undefined, {signal:shutdown.signal}); }
    catch (error) { if (error.name !== 'AbortError') throw error; }
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  await main().catch(() => {
    console.error('[external-health] startup or state error; check configuration privately');
    process.exitCode = 1;
  });
}
