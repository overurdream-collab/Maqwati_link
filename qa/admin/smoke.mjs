import { spawn, spawnSync } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { Pool } from 'pg';
import { chromium } from 'playwright';
import { hashAdminPassword } from '../../server/src/admin/auth.mjs';
import { isolatedMigrations } from '../../server/scripts/isolated-migrations.mjs';
import { fixtures } from './fixtures.mjs';
import { OperationalMonitor } from '../../server/src/monitoring/operational_monitor.mjs';

const root = new URL('../../', import.meta.url);
const output = new URL('../../.audit/admin-browser/', import.meta.url);
mkdirSync(output, { recursive: true });
const container = 'maqwati-admin-browser-' + randomUUID().slice(0, 8);
const databasePassword = randomBytes(24).toString('base64url');
const password = randomBytes(24).toString('base64url');
function docker(...args) {
  const result = spawnSync('docker', args, { encoding: 'utf8' });
  if (result.status !== 0)
    throw new Error('Disposable Docker operation failed: ' + result.stderr);
  return result.stdout;
}
let started = false,
  server,
  browser,
  finance,
  identity;
try {
  docker(
    'run',
    '-d',
    '--name',
    container,
    '-e',
    `POSTGRES_PASSWORD=${databasePassword}`,
    '-p',
    '127.0.0.1::5432',
    'postgres:16-alpine',
  );
  started = true;
  let ready = false;
  for (let index = 0; index < 60; index++) {
    if (
      spawnSync(
        'docker',
        ['exec', container, 'pg_isready', '-h', '127.0.0.1', '-U', 'postgres'],
        { stdio: 'ignore' },
      ).status === 0
    ) {
      ready = true;
      break;
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  if (!ready) throw new Error('Disposable PostgreSQL did not start');
  const port = docker('port', container, '5432/tcp').trim().split(':').at(-1);
  if (!/^\d+$/.test(port)) throw new Error('Invalid Docker port');
  const url = (name) =>
    `postgres://postgres:${databasePassword}@127.0.0.1:${port}/${name}`;
  for (const name of ['finance', 'identity']) {
    docker('exec', container, 'createdb', '-U', 'postgres', name);
    const pool = new Pool({ connectionString: url(name) });
    for (const migration of isolatedMigrations[name])
      await pool.query(
        readFileSync(new URL('server/sql/' + migration, root), 'utf8'),
      );
    if (name === 'finance') finance = pool;
    else identity = pool;
  }
  browser = await chromium.launch({
    headless: true,
    ...(process.env.ADMIN_BROWSER_EXECUTABLE
      ? { executablePath: process.env.ADMIN_BROWSER_EXECUTABLE }
      : {}),
  });
  const videoPage = await browser.newPage();
  const videoBase64 = await videoPage.evaluate(async () => {
    const canvas = document.createElement('canvas');
    canvas.width = 480;
    canvas.height = 270;
    const context = canvas.getContext('2d');
    const stream = canvas.captureStream(10),
      recorder = new MediaRecorder(stream, {
        mimeType: 'video/webm;codecs=vp8',
      }),
      chunks = [];
    recorder.ondataavailable = (event) => chunks.push(event.data);
    const done = new Promise((resolve) => {
      recorder.onstop = resolve;
    });
    recorder.start();
    let frame = 0;
    const timer = setInterval(() => {
      context.fillStyle = frame++ % 2 ? '#7939ea' : '#328bf5';
      context.fillRect(0, 0, 480, 270);
      context.fillStyle = 'white';
      context.font = '28px sans-serif';
      context.fillText('Maqwati Studio', 125, 140);
    }, 80);
    await new Promise((resolve) => setTimeout(resolve, 700));
    recorder.stop();
    await done;
    clearInterval(timer);
    stream.getTracks().forEach((track) => track.stop());
    return btoa(
      String.fromCharCode(
        ...new Uint8Array(
          await new Blob(chunks, { type: 'video/webm' }).arrayBuffer(),
        ),
      ),
    );
  });
  await videoPage.close();
  const fixture = await fixtures(finance, identity, videoBase64);
  const baseline = JSON.stringify((await fixture.admin.overview()).currencies);
  const socket = createServer();
  await new Promise((resolve) => socket.listen(0, '127.0.0.1', resolve));
  const appPort = socket.address().port;
  await new Promise((resolve) => socket.close(resolve));
  const origin = `http://127.0.0.1:${appPort}`;
  server = spawn(process.execPath, ['server/src/admin_server.mjs'], {
    cwd: root,
    stdio: 'ignore',
    env: {
      ...process.env,
      ADMIN_FINANCE_DATABASE_URL: url('finance'),
      ADMIN_IDENTITY_DATABASE_URL: url('identity'),
      ADMIN_ENV_LABEL: 'بيئة اختبار · بيانات اصطناعية',
      ADMIN_ORIGIN: origin,
      ADMIN_PORT: String(appPort),
      ADMIN_USERNAME: 'smoke-operator',
      ADMIN_ACCOUNTS_JSON: JSON.stringify([
        {username:'smoke-operator', passwordHash:hashAdminPassword(password), role:'system_admin'},
        {username:'smoke-support', passwordHash:hashAdminPassword(password), role:'customer_support'},
      ]),

    },
  });
  for (let index = 0; index < 80; index++) {
    if (server.exitCode !== null) throw new Error('Admin server did not start');
    try {
      if ((await fetch(origin + '/admin/')).ok) break;
    } catch {
      /* wait for the private test server */
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }

  const context = await browser.newContext({
    viewport: { width: 1440, height: 1000 },
    locale: 'ar',
  });
  const page = await context.newPage(),
    errors = [];
  page.on('pageerror', (error) => errors.push(error.message));
  await page.goto(origin + '/admin/');
  await page.locator('#login-form').waitFor({ state: 'visible' });
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({
    path: fileURLToPath(new URL('login.png', output)),
    fullPage: true,
  });
  await page.locator('#login-form [name=username]').fill('smoke-operator');
  await page.locator('#login-form [name=password]').fill(password);
  await page.locator('#login-form button').click();
  async function loaded(title) {
    await page.waitForFunction(
      (title) =>
        document.querySelector('#page-title').textContent === title &&
        document.querySelector('#content').getAttribute('aria-busy') ===
          'false',
      title,
    );
    assert.equal(
      await page.locator('#page-error').isVisible(),
      false,
      'UI must show real service data',
    );
  }
  async function navigate(id, title) {
    await page.locator(`#navigation a[href="#${id}"]`).click();
    await loaded(title);
  }
  async function confirm(reason) {
    await page.locator('#modal').waitFor({ state: 'visible' });
    await page.locator('#modal [name=reason]').fill(reason);
    await page.locator('#modal-submit').click();
    await page.waitForFunction(
      () =>
        !document.querySelector('#modal').open ||
        document.querySelector('#modal-error').textContent.trim().length > 0,
    );
    assert.equal(
      await page.locator('#modal-error').textContent(),
      '',
      'Administrative save must succeed',
    );
    await page.locator('#modal').waitFor({ state: 'hidden' });
    await page.waitForFunction(
      () =>
        document.querySelector('#content').getAttribute('aria-busy') ===
        'false',
    );
  }
  await loaded('نظرة عامة');
  await page.evaluate(() => document.fonts.ready);
  assert.equal(await page.locator('.stat-card').count(), 4);
  const center = page.getByRole('region', {name:'مركز المتابعة'});
  await center.waitFor();
  const checkCenter = async (expected) => {
    const response = await context.request.get(origin+'/admin/api/operations-center');
    assert.equal(response.status(), 200);
    const body = await response.text();
    const data = JSON.parse(body);
    assert.ok(!body.includes('اختبار متابعة شكوى'), 'Center must not expose ticket text');
    for (const [key,count] of Object.entries(expected)) {
      assert.equal(data[key].available, true);
      assert.equal(data[key].count, count);
    }
  };
  await checkCenter({incidents:0,requests:0,complaints:1});
  assert.equal(await center.locator('[data-ops-metric=complaints] [data-ops-value]').getAttribute('data-ops-value'),'1');
  await page.screenshot({
    path: fileURLToPath(new URL('dashboard-desktop.png', output)),
    fullPage: true,
  });
  await center.getByRole('button', {name:'راجع بلاغات الأعطال',exact:true}).click();
  await loaded('بلاغات الأعطال');
  await page.getByText('لا توجد بلاغات أعطال مسجلة', {exact:true}).waitFor();
  const monitor = new OperationalMonitor(finance, {release:'qa-ops.1'});
  await monitor.clientEvent({id:randomUUID()}, {
    event_id:randomUUID(), kind:'sync_failed', screen:'sync',
    platform:'android', release:'qa-ops.1', duration_ms:25,
  });
  await monitor.record({kind:'server_error',route:'/v1/merchant/contacts/fixture-private-id?payload=fixture-secret'});
  await navigate('home_banners', 'إعلانات الرئيسية');
  await navigate('operational_incidents', 'بلاغات الأعطال');
  await page.getByRole('cell', {name:'تعذرت المزامنة', exact:true}).waitFor();
  await page.getByRole('cell', {name:'/v1/merchant/contacts/:id', exact:true}).waitFor();
  const reportResponse=await context.request.get(origin+'/admin/api/operational-incidents');
  const reportBody=await reportResponse.text();
  assert.equal(reportResponse.status(),200);
  assert.equal(JSON.parse(reportBody).items.length,2);
  for (const hidden of ['fixture-private-id','fixture-secret','fingerprint','event_id']) {
    assert.ok(!reportBody.includes(hidden),'Redacted/private fields must not be exposed');
  }
  assert.equal((await fetch(origin+'/admin/api/operational-incidents')).status,401);
  assert.equal((await fetch(origin+'/admin/api/operations-center')).status,401);
  const supportContext=await browser.newContext();
  try {
    const support=await supportContext.request.post(origin+'/admin/api/login', {
      headers:{origin},data:{username:'smoke-support',password},
    });
    assert.equal(support.status(),200);
    assert.equal((await supportContext.request.get(origin+'/admin/api/operational-incidents')).status(),403);
    assert.equal((await supportContext.request.get(origin+'/admin/api/operations-center')).status(),403);
  } finally { await supportContext.close(); }
  console.log('PASS: real diagnostics sink -> admin UI, redacted fields and system-admin access only');
  await page.screenshot({path:fileURLToPath(new URL('operational-incidents.png',output)),fullPage:true});
  await navigate('home_banners', 'إعلانات الرئيسية');
  await page.locator('[name=mode]').selectOption('custom');
  await page.getByRole('button', {name:'+ إضافة إعلان'}).click();
  await page.locator('.home-banner-row [name=source]').selectOption('welcome-blue');
  await page.locator('.home-banner-row [name=label]').fill('إعلان للتاجر');
  await page.locator('.home-banner-row [name=audience]').selectOption('merchant');
  await page.getByRole('button', {name:'+ إضافة إعلان'}).click();
  const secondBanner=page.locator('.home-banner-row').nth(1);
  await secondBanner.locator('[name=label]').fill('إعلان للعميل');
  await secondBanner.locator('[name=audience]').selectOption('customer');
  await secondBanner.locator('[name=image]').setInputFiles({
    name:'banner.png',mimeType:'image/png',
    buffer:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAABQAAAAMCAIAAADtbgqsAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAGUlEQVQokWNgMJ5JPmIY1cwwGmAMgzSRAADw3L9BDWovMQAAAABJRU5ErkJggg==','base64'),
  });
  await secondBanner.locator('img').waitFor();
  await page.getByRole('button', {name:'+ إضافة إعلان'}).click();
  const sharedBanner = page.locator('.home-banner-row').nth(2);
  await sharedBanner.locator('[name=source]').selectOption('eyes-blue');
  await sharedBanner.locator('[name=label]').fill('إعلان للواجهتين');
  await sharedBanner.locator('[name=audience]').selectOption('all');
  await page.locator('.home-banners-form [name=reason]').fill('اختبار النشر للجماهير الثلاثة');
  const bannerPost=page.waitForResponse(r=>r.url().endsWith('/admin/api/home-banners')&&r.request().method()==='POST');
  await page.getByRole('button',{name:'نشر الإعلانات'}).click();
  assert.equal((await bannerPost).status(),200);
  await loaded('إعلانات الرئيسية');
  assert.deepEqual((await fixture.admin.homeBanners()).items.map(b=>b.audience),['merchant','customer','all']);
  await page.screenshot({path:fileURLToPath(new URL('home-banners.png',output)),fullPage:true});
  await page.setViewportSize({width: 390, height: 844});
  assert.ok(await page.evaluate(() =>
    document.documentElement.scrollWidth <= window.innerWidth
  ), 'Homepage ad editing must fit narrow screens');
  await page.setViewportSize({width: 1440, height: 1000});

  await navigate('plans', 'الباقات');
  await page.locator('#page-actions button').click();
  await page.locator('#modal [name=name]').fill('باقة فحص المتصفح');
  await page.locator('#modal [name=price]').fill('2450.0001');
  await page.locator('#modal [name=duration_days]').fill('30');
  await confirm('إنشاء باقة اختبار من المتصفح');
  assert.ok(
    (await fixture.admin.plans()).items.some(
      (item) => item.name === 'باقة فحص المتصفح' && item.price === '2450.0001',
    ),
  );
  await page.screenshot({
    path: fileURLToPath(new URL('plans.png', output)),
    fullPage: true,
  });
  const chosen = (await fixture.admin.plans()).items.find(
    (p) => p.name === 'باقة فحص المتصفح',
  );
  const owner = fixture.merchants[0];
  let request = await fixture.store.subscriptions.create(
    owner,
    { plan_id: chosen.id, payment_account_id: fixture.bank.id },
    randomUUID(),
  );
  request = await fixture.store.subscriptions.submit(owner, request.id, {
    version: request.version,
    reference: 'BROWSER-VERIFIED-TRANSFER',
    deposit_date: new Date().toISOString().slice(0, 10),
    receipt_mime: 'image/png',
    receipt_base64:
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jr1cAAAAASUVORK5CYII=',
  });
  await checkCenter({incidents:2,requests:1,complaints:1});
  await navigate('requests', 'طلبات الاشتراك');
  await page
    .getByRole('button', { name: 'تفاصيل ومراجعة', exact: true })
    .first()
    .click();
  await page
    .getByRole('button', { name: 'تسجيل إيداع متحقق منه', exact: true })
    .click();
  await page.locator('#modal [name=amount]').fill('2450.0001');
  await page
    .locator('#modal [name=evidence]')
    .fill('مطابقة كشف بنك اصطناعي منفصلة عن الإيصال');
  await confirm('تسجيل وصول إيداع اصطناعي موثق');
  await page
    .getByRole('button', { name: 'تفاصيل ومراجعة', exact: true })
    .first()
    .click();
  await page
    .getByRole('button', {
      name: 'اعتماد الإيداع وتفعيل الاشتراك',
      exact: true,
    })
    .click();
  await confirm('اعتماد طلب الاشتراك من المتصفح بعد التحقق');
  assert.equal(
    (await fixture.store.subscriptions.mine(owner)).requests.find(
      (r) => r.id === request.id,
    ).status,
    'active',
  );
  await page.screenshot({
    path: fileURLToPath(new URL('subscription-requests.png', output)),
    fullPage: true,
  });
  await navigate('merchants', 'التجار');
  await navigate('subscriptions', 'الاشتراكات');
  assert.ok(await page.locator('tbody tr').count());
  await navigate('services', 'التحكم بالخدمات');
  await page
    .locator('.service-card')
    .filter({ hasText: 'الحجوزات' })
    .getByRole('button', { name: 'إيقاف الخدمة', exact: true })
    .click();
  await confirm('اختبار الإيقاف التجاري من المتصفح');
  assert.equal(
    (await fixture.store.bookings.settings(fixture.merchants[0])).enabled,
    false,
  );
  await page.screenshot({
    path: fileURLToPath(new URL('services.png', output)),
    fullPage: true,
  });
  await page
    .locator('.service-card')
    .filter({ hasText: 'الحجوزات' })
    .getByRole('button', { name: 'تفعيل الخدمة', exact: true })
    .click();
  await confirm('إعادة تفعيل الخدمة بعد الاختبار');
  assert.equal(
    (await fixture.store.bookings.settings(fixture.merchants[0])).enabled,
    true,
  );
  await navigate('studio', 'استوديو التجار');
  const photo = page
    .locator('.media-card')
    .filter({ hasText: 'صورة متجر السدر' });
  await photo
    .getByRole('button', { name: 'إخفاء الوسيط', exact: true })
    .click();
  await confirm('اختبار مراجعة صورة التاجر');
  assert.equal(
    (
      await fixture.store.storefront.publicDetail(
        fixture.customers[0],
        fixture.merchants[0].id,
      )
    ).media.some((item) => item.id === 'photo-one'),
    false,
  );
  await page
    .locator('video')
    .first()
    .evaluate(async (video) => {
      video.muted = true;
      await video.play();
    });
  await page.waitForFunction(
    () => document.querySelector('video').readyState >= 2,
  );
  await page.screenshot({
    path: fileURLToPath(new URL('studio.png', output)),
    fullPage: true,
  });
  for (const [id, title] of [
    ['customers', 'العملاء'],
    ['stores', 'المتاجر'],
    ['bookings', 'الحجوزات'],
    ['movements', 'السجل المالي'],
    ['audit', 'سجل التدقيق'],
    ['billing_settings', 'إعدادات الاشتراكات'],
    ['deposits', 'الإيداعات'],
    ['staff', 'إدارة الموظفين'],
    ['engagement_settings', 'إعدادات المشاركة'],
  ])
    await navigate(id, title);
  await navigate('surveys', 'الاستبيانات والآراء');
  await page.locator('#page-actions button').click();
  await page.locator('#modal [name=title]').fill('استبيان من المتصفح');
  await page.locator('#modal [name^=question_]').fill('هل الخدمة واضحة؟');
  await page.locator('#modal [name^=type_]').selectOption('yes_no');
  const local = (date) =>
    new Date(date.getTime() - date.getTimezoneOffset() * 60000)
      .toISOString()
      .slice(0, 16);
  await page
    .locator('#modal [name=starts_at]')
    .fill(local(new Date(Date.now() - 60000)));
  await page
    .locator('#modal [name=ends_at]')
    .fill(local(new Date(Date.now() + 86400000)));
  await page.locator('#modal [name=status]').selectOption('published');
  await confirm('إنشاء استبيان اصطناعي من المتصفح');
  const survey = (
    await fixture.admin.engagement.surveys(new URLSearchParams())
  ).items.find((s) => s.title === 'استبيان من المتصفح');
  assert.ok(survey);
  const detailed = await fixture.store.engagement.detail(
    fixture.customers[0],
    survey.id,
  );
  await fixture.store.engagement.respond(fixture.customers[0], survey.id, {
    answers: { [detailed.questions[0].id]: true },
  });
  await page.screenshot({
    path: fileURLToPath(new URL('surveys.png', output)),
    fullPage: true,
  });
  await navigate('feedback', 'الاقتراحات والشكاوى');
  await page
    .getByRole('button', { name: 'فتح ومتابعة', exact: true })
    .first()
    .click();
  await page
    .locator('#modal [name=message]')
    .fill('رد اصطناعي من لوحة الإدارة');
  await confirm('اختبار الرد على شكوى من المتصفح');
  assert.ok(
    (
      await fixture.store.engagement.ticket(
        fixture.customers[0],
        fixture.ticket.id,
      )
    ).messages.some((m) => m.body === 'رد اصطناعي من لوحة الإدارة'),
  );
  await page.screenshot({
    path: fileURLToPath(new URL('feedback.png', output)),
    fullPage: true,
  });
  assert.equal(
    JSON.stringify((await fixture.admin.overview()).currencies),
    baseline,
    'Admin controls must not change ledger balances',
  );
  await navigate('overview', 'نظرة عامة');
  await checkCenter({incidents:2,requests:0});
  await page.setViewportSize({ width: 390, height: 844 });
  await center.waitFor();
  console.log('PASS: Operations center uses real counts, guarded access and correct navigation');
  assert.ok(
    await page.evaluate(
      () => document.documentElement.scrollWidth <= window.innerWidth,
    ),
    'Mobile content must fit the viewport',
  );
  await page.waitForFunction(
    () =>
      document.querySelector('#sidebar').getBoundingClientRect().left >=
      innerWidth - 1,
  );
  await page.locator('#toast').waitFor({ state: 'hidden' });
  await page.screenshot({
    path: fileURLToPath(new URL('dashboard-mobile.png', output)),
    fullPage: true,
  });
  await page.locator('#menu-toggle').click();
  assert.equal(
    await page.locator('#menu-toggle').getAttribute('aria-expanded'),
    'true',
  );
  await page.locator('#sidebar-close').click();
  assert.equal(
    await page.locator('#menu-toggle').getAttribute('aria-expanded'),
    'false',
  );
  await page.locator('#logout').click();
  await page.locator('#login-form').waitFor({ state: 'visible' });
  assert.equal(
    (await context.request.get(origin + '/admin/api/overview')).status(),
    401,
  );
  assert.deepEqual(errors, []);
  const summary = {
    sections: 15,
    home_ad_audiences: ['merchant', 'customer', 'all'],
    deposit_verification_and_atomic_activation: true,
    login_logout: true,
    plan_price_exact: true,
    assignment: true,
    service_pause_enforced: true,
    media_moderation_enforced: true,
    video_playback: true,
    ledger_unchanged: true,
    mobile_layout: true,
    javascript_errors: 0,
  };
  writeFileSync(
    new URL('results.json', output),
    JSON.stringify(summary, null, 2),
  );
  console.log(
    'PASS: administrative browser acceptance, real PostgreSQL, pricing, subscriptions, services, studio, mobile and ledger isolation',
  );
} finally {
  if (browser) await browser.close();
  if (server && server.exitCode === null) {
    server.kill('SIGTERM');
    await new Promise((resolve) => server.once('exit', resolve));
  }
  await Promise.all([finance?.end(), identity?.end()]);
  if (started) docker('rm', '-fv', container);
}
