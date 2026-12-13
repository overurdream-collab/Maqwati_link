import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { setTimeout as sleep } from 'node:timers/promises';
import { createAdminAuth, hashAdminPassword } from '../src/admin/auth.mjs';
import { createAdminHandler } from '../src/admin/http.mjs';
import { OperationalMonitor } from '../src/monitoring/operational_monitor.mjs';
import { deliverNext, incidentMessage } from '../src/monitoring/telegram.mjs';

const surveyId = '01234567-0123-4123-8123-0123456789ab';
const exportPath = '/admin/api/engagement/surveys/' + surveyId + '/export';

async function exercise(t, securityMonitor) {
  const password = randomBytes(24).toString('base64url');
  const passwordHash = hashAdminPassword(password);
  const auth = createAdminAuth({ accounts: [
    { username: 'synthetic-admin', passwordHash, role: 'system_admin' },
    { username: 'synthetic-support', passwordHash, role: 'customer_support' },
  ] });
  const service = { engagement: { async *exportSurvey() { yield 'synthetic-result\n'; } } };
  const server = createServer();
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const origin = 'http://127.0.0.1:' + server.address().port;
  server.on('request', createAdminHandler({ service, auth, origin, securityMonitor }));
  const login = (username, secret = password) => fetch(origin + '/admin/api/login', {
    method: 'POST', headers: { origin, 'content-type': 'application/json' },
    body: JSON.stringify({ username, password: secret }),
  });
  const get = async (path, cookie) => {
    const res = await fetch(origin + path, { headers: cookie ? { cookie } : {} });
    return [res.status, await res.text()];
  };
  const credential = async username => {
    const res = await login(username);
    assert.equal(res.status, 200);
    await res.arrayBuffer();
    return res.headers.get('set-cookie').split(';')[0];
  };
  assert.equal((await get(exportPath))[0], 401);
  assert.equal((await get(exportPath, await credential('synthetic-support')))[0], 403);
  const admin = await credential('synthetic-admin');
  assert.deepEqual(await get(exportPath, admin), [200, 'synthetic-result\n']);
  for (const expected of [401, 401, 401, 429, 429]) {
    const res = await login('synthetic-admin', password + 'x');
    assert.equal(res.status, expected);
    await res.arrayBuffer();
  }
}

test('only actual admin handler decisions emit fixed, private security signals', async t => {
  const events = [];
  await exercise(t, { queueObservation: info => events.push(info) });
  assert.deepEqual(events.map(e => e.kind), [
    'admin_login', 'admin_login', 'admin_survey_export', 'admin_login_limited', 'admin_login_limited',
  ]);
  for (const event of events) {
    assert.deepEqual(Object.keys(event).sort(), ['durationMs','kind','route','service']);
    const alert = incidentMessage({ ...event, username: 'synthetic-admin', id: surveyId });
    assert.match(alert, /المؤكد:.*\nالأثر:.*\nالآن:/);
    assert.doesNotMatch(alert, /synthetic|\/admin\/api/);
  }
});

test('normal app diagnostics cannot supply a privileged security incident', async () => {
  const monitor = new OperationalMonitor({});
  await assert.rejects(monitor.record({
    service: 'flutter', kind: 'admin_login', route: '/admin/api/login',
  }), /Unsupported diagnostic category/);
  await assert.rejects(monitor.clientEvent({ id: 'customer' }, {
    event_id: surveyId, kind: 'admin_login', screen: 'login', platform: 'android',
    release: 'unknown', duration_ms: 0,
  }), { status: 422 });
});

const pgUrl = process.env.MONITOR_TEST_DATABASE_URL;
test('disposable PostgreSQL: limited writer, durable grouping, priority and retry', { skip: !pgUrl }, async t => {
  const testUrl = new URL(pgUrl);
  assert.equal(testUrl.hostname, '127.0.0.1', 'Use only a disposable loopback server');
  assert.equal(testUrl.pathname, '/monitor_test', 'The test creates database objects');
  assert.equal(testUrl.search, '', 'Do not allow connection overrides');
  const { Pool } = await import('pg');
  const pool = new Pool({ connectionString: pgUrl });
  t.after(() => pool.end());
  const script = path => readFile(new URL(path, import.meta.url), 'utf8');
  await pool.query(await script('../sql/022_operational_monitoring.sql'));
  await pool.query('CREATE ROLE admin_monitor_writer NOLOGIN');
  await pool.query(await script('../../deploy/monitoring/admin-writer-grants.sql'));
  await pool.query('CREATE TABLE fake_private_ledger(id int)');
  const writer = new Pool({ connectionString: pgUrl, options: '-c role=admin_monitor_writer', max: 2 });
  t.after(() => writer.end());
  await assert.rejects(writer.query('SELECT * FROM fake_private_ledger'), { code: '42501' });
  await assert.rejects(writer.query('DELETE FROM operational_incidents'), { code: '42501' });
  const errors = [];
  const monitor = new OperationalMonitor(writer, {logger: {error: s => errors.push(s)}});
  const ops = new OperationalMonitor(pool);
  await ops.record({ kind: 'slow_request' });
  await exercise(t, monitor);
  for (let i=0; i<200 && (monitor.pendingObservations.size || monitor.observationWork); i++)
    await sleep(10);
  assert.deepEqual(errors, []);
  assert.equal(monitor.observationWork, 0);
  const kinds = await pool.query("SELECT kind, occurrences FROM operational_incidents WHERE service='admin' ORDER BY kind");
  assert.deepEqual(kinds.rows.map(r=>r.kind), ['admin_login','admin_login_limited','admin_survey_export']);
  assert.equal(Number(kinds.rows[0].occurrences), 2);
  const sent = [];
  assert.equal(await deliverNext(pool, async () => { throw Error('temporary transport issue'); }), true);
  const retry = await pool.query("SELECT d.state FROM operational_alert_deliveries d JOIN operational_incidents i ON i.id=d.incident_id WHERE i.service='admin' AND attempts=1");
  assert.deepEqual(retry.rows, [{state: 'pending'}]);
  await pool.query("UPDATE operational_alert_deliveries SET next_attempt_at=now()");
  while (await deliverNext(pool, async message => {sent.push(message);})) {}
  assert.equal(sent.length, 4);
  assert.ok(sent.slice(0,3).every(message => message.includes('تنبيه أمان لوحة الإدارة')));
  assert.ok(sent[3].includes('الخادم المالي'));
});
