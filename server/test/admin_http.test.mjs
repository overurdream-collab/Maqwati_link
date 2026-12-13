import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { createAdminAuth, hashAdminPassword } from '../src/admin/auth.mjs';
import { createAdminHandler, validateAdminOrigin } from '../src/admin/http.mjs';

test('admin passwords, session expiration, CSRF and bounded login attempts', () => {
  let now = Date.now();
  const password = randomBytes(24).toString('base64url');
  const auth = createAdminAuth({
    username: 'operator',
    passwordHash: hashAdminPassword(password),
    now: () => now,
  });
  const session = auth.login({ username: 'operator', password }, 'peer-one');
  assert.equal(
    auth.authenticate('maqwati_admin=' + session.id).username,
    'operator',
  );
  assert.throws(() => auth.authenticate('Bearer merchant-jwt'), {
    status: 401,
  });
  assert.throws(() => auth.requireCsrf(session, 'x'.repeat(64)), {
    status: 403,
  });
  assert.throws(() => auth.requireCsrf(session, 'أ'.repeat(64)), {
    status: 403,
  });
  auth.requireCsrf(session, session.csrf);
  now += 1_800_001;
  assert.throws(() => auth.authenticate('maqwati_admin=' + session.id), {
    status: 401,
  });
  for (let index = 0; index < 5; index++) {
    assert.throws(
      () => auth.login({ username: 'operator', password: 'wrong' }, 'attacker'),
      { status: 401 },
    );
  }
  assert.throws(
    () => auth.login({ username: 'operator', password }, 'attacker'),
    { status: 429 },
  );
  assert.throws(() => hashAdminPassword('short'));
  assert.throws(() => validateAdminOrigin('http://public.example.com'));
  assert.throws(() => validateAdminOrigin('https://user:password@example.com'));
});

test('admin HTTP isolates authentication, rejects cross-origin/CSRF and serves only approved assets', async () => {
  const password = randomBytes(24).toString('base64url');
  const auth = createAdminAuth({
    username: 'operator',
    passwordHash: hashAdminPassword(password),
  });
  let writes = 0;
  const service = {
    overview: async () => ({ merchants: 2 }),
    setService: async () => {
      writes++;
      return { enabled: false };
    },
    studioContent: async () => ({
      data: Buffer.from('synthetic-video'),
      mime: 'video/mp4',
    }),
  };
  const server = createServer();
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const origin = 'http://127.0.0.1:' + server.address().port;
  server.on('request', createAdminHandler({ service, auth, origin }));
  try {
    const index = await fetch(origin + '/admin/');
    assert.equal(index.status, 200);
    assert.match(
      index.headers.get('content-security-policy'),
      /frame-ancestors 'none'/,
    );
    assert.equal((await fetch(origin + '/admin/api/overview')).status, 401);
    const post = (path, data, headers = {}) =>
      fetch(origin + path, {
        method: 'POST',
        headers: { origin, 'content-type': 'application/json', ...headers },
        body: JSON.stringify(data),
      });
    assert.equal(
      (
        await post(
          '/admin/api/login',
          { username: 'operator', password },
          { origin: 'https://attacker.example' },
        )
      ).status,
      403,
    );
    const login = await post('/admin/api/login', {
      username: 'operator',
      password,
    });
    assert.equal(login.status, 200);
    const session = await login.json();
    const cookie = login.headers.get('set-cookie').split(';')[0];
    assert.match(login.headers.get('set-cookie'), /HttpOnly; SameSite=Strict/);
    assert.equal(
      (await fetch(origin + '/admin/api/overview', { headers: { cookie } }))
        .status,
      200,
    );
    assert.equal(
      (
        await post(
          '/admin/api/services/bookings',
          { enabled: false },
          { cookie },
        )
      ).status,
      403,
    );
    assert.equal(writes, 0);
    const headers = { cookie, 'x-admin-csrf': session.csrf };
    assert.equal(
      (await post('/admin/api/services/bookings', { enabled: false }, headers))
        .status,
      200,
    );
    assert.equal(writes, 1);
    assert.equal(
      (
        await post(
          '/admin/api/relationships/r/operations',
          { amount: '999' },
          headers,
        )
      ).status,
      404,
    );
    assert.equal(
      (await fetch(origin + '/admin/server/src/admin_server.mjs', { headers }))
        .status,
      404,
    );
    const range = await fetch(
      origin + '/admin/api/studio/m/media%3Ax/content',
      { headers: { cookie, range: 'bytes=0-3' } },
    );
    assert.equal(range.status, 206);
    assert.equal(await range.text(), 'synt');
    const suffix = await fetch(
      origin + '/admin/api/studio/m/media%3Ax/content',
      { headers: { cookie, range: 'bytes=-5' } },
    );
    assert.equal(suffix.status, 206);
    assert.equal(await suffix.text(), 'video');
    const beyond = await fetch(
      origin + '/admin/api/studio/m/media%3Ax/content',
      { headers: { cookie, range: 'bytes=0-9999' } },
    );
    assert.equal(beyond.status, 206);
    assert.equal(await beyond.text(), 'synthetic-video');
    const oversized = await post(
      '/admin/api/services/bookings',
      { reason: 'x'.repeat(9000) },
      headers,
    );
    assert.equal(oversized.status, 413);
    await post('/admin/api/logout', {}, headers);
    assert.equal(
      (await fetch(origin + '/admin/api/overview', { headers: { cookie } }))
        .status,
      401,
    );
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});

test('independent admin roles cannot inherit deposit approval or unrelated ledger permissions',async()=>{
  const {requireAdminPermission}=await import('../src/admin/permissions.mjs');
  const password='isolated-role-test-only';
  const auth=createAdminAuth({accounts:[{username:'packages-admin',passwordHash:hashAdminPassword(password),role:'package_manager'},{username:'bank-verifier',passwordHash:hashAdminPassword(password),role:'finance_verifier'}]});
  const packages=auth.login({username:'packages-admin',password},'role-test-one');
  const finance=auth.login({username:'bank-verifier',password},'role-test-two');
  assert.notEqual(packages.id,finance.id);
  assert.doesNotThrow(()=>requireAdminPermission(packages,'POST','/admin/api/plans'));
  assert.throws(()=>requireAdminPermission(packages,'POST','/admin/api/billing/requests/test/approve'),{status:403});
  assert.throws(()=>requireAdminPermission(packages,'POST','/admin/api/billing/requests/test/verify-deposit'),{status:403});
  assert.doesNotThrow(()=>requireAdminPermission(finance,'POST','/admin/api/billing/requests/test/verify-deposit'));
  assert.doesNotThrow(()=>requireAdminPermission(finance,'POST','/admin/api/billing/requests/test/approve'));
  assert.throws(()=>requireAdminPermission(finance,'POST','/admin/api/plans'),{status:403});
  assert.throws(()=>requireAdminPermission(finance,'GET','/admin/api/movements'),{status:403});
  assert.throws(()=>requireAdminPermission(finance,'POST','/admin/api/billing/payment-accounts'),{status:403});
});

test('operational reports require system admin and expose a read-only endpoint', async () => {
  const password = randomBytes(24).toString('base64url');
  const passwordHash = hashAdminPassword(password);
  const auth = createAdminAuth({ accounts: [
    {username:'root-operator', passwordHash, role:'system_admin'},
    {username:'support-operator', passwordHash, role:'customer_support'},
  ] });
  let reads = 0;
  const service = {
    operationalIncidents: async () => { reads++; return {items:[],limit:100}; },
  };
  const server = createServer();
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = 'http://127.0.0.1:' + server.address().port;
  server.on('request', createAdminHandler({service, auth, origin}));
  const path = origin + '/admin/api/operational-incidents';
  const login = async username => {
    const response=await fetch(origin+'/admin/api/login',{
      method:'POST',headers:{origin,'content-type':'application/json'},
      body:JSON.stringify({username,password}),
    });
    assert.equal(response.status,200);
    return {cookie:response.headers.get('set-cookie').split(';')[0], csrf:(await response.json()).csrf};
  };
  try {
    assert.equal((await fetch(path)).status,401);
    const support=await login('support-operator');
    assert.equal((await fetch(path,{headers:{cookie:support.cookie}})).status,403);
    assert.equal(reads,0);
    const admin=await login('root-operator');
    const response=await fetch(path,{headers:{cookie:admin.cookie}});
    assert.equal(response.status,200);
    assert.deepEqual(await response.json(),{items:[],limit:100});
    const write=await fetch(path,{
      method:'POST',headers:{origin,cookie:admin.cookie,'x-admin-csrf':admin.csrf},
    });
    assert.equal(write.status,405);
    assert.equal(reads,1);
  } finally {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  }
});
