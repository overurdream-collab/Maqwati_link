// Authenticated browser test on the disposable loopback application only.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(origin).hostname, '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

async function api(path, session, body) {
  const response = await fetch(origin + path, session ? {
    headers: {
      authorization: 'Bearer ' + session.token,
      ...(body ? {
        'content-type': 'application/json',
        'idempotency-key': randomUUID(),
      } : {}),
    },
    ...(body ? {method:'POST', body:JSON.stringify(body)} : {}),
  } : {});
  assert.ok(response.ok, path + ': ' + response.status + ' ' +
    await response.clone().text());
  return response.json();
}

async function awaitAlert(page, marker) {
  const until = Date.now() + 65000;
  let snapshot = '';
  while (Date.now() < until) {
    snapshot = await page.locator('body').ariaSnapshot();
    if (snapshot.split('\n').some(line =>
      line.includes('شخصية مقوتي لينك') && line.includes(marker))) return;
    await sleep(160);
  }
  assert.fail('Expected booking arrival for ' + marker + ' in ' + snapshot);
}

try {
  const merchantSession = await api('/qa/session?actor=merchant');
  const customerSession = await api('/qa/session?actor=linked');
  await api('/v1/merchant/booking-settings', merchantSession, {enabled:true, all_day:true});
  const merchant = await browser.newPage({viewport:{width:390,height:900}});
  const customer = await browser.newPage({viewport:{width:390,height:900}});
  const errors=[];
  for (const page of [merchant, customer]) page.on('pageerror', error=>errors.push(error.message));
  const baseline = (page, role) => page.waitForResponse(response =>
    new URL(response.url()).pathname === '/v1/' + role + '/booking-arrivals' &&
    response.ok(), {timeout:45000});
  const merchantBaseline = baseline(merchant, 'merchant');
  const customerBaseline = baseline(customer, 'customer');
  await Promise.all([
    merchant.goto(origin+'/?actor=merchant'),
    customer.goto(origin+'/?actor=linked&pink=1'),
  ]);
  assert.deepEqual((await (await merchantBaseline).json()).items, []);
  assert.deepEqual((await (await customerBaseline).json()).items, []);
  await sleep(350);
  const marker = 'حجز اختبار ' + randomUUID().slice(0,8);
  const tomorrow = new Date(Date.now() + 27*60*60*1000).toISOString().slice(0,10);
  await merchant.bringToFront();
  const booking = await api('/v1/customer/bookings', customerSession, {
    merchant_id:merchantSession.id, item:marker,
    booking_day:tomorrow, pickup_time:'11:00', bundles:1,
  });
  await awaitAlert(merchant, 'وصل حجز جديد');
  assert.ok(!(await customer.locator('body').ariaSnapshot()).includes('وصل حجز جديد'),
    'Own new booking should not replay as an incoming customer message');
  await api('/v1/merchant/bookings/'+booking.booking_id+'/status',
    merchantSession, {status:'confirmed'});
  await customer.bringToFront();
  await awaitAlert(customer, 'تحديث حالة الحجز');
  assert.deepEqual(errors, []);
  console.log('PASS future booking alerts show the shared animation in both scoped authenticated roles');
} finally {
  await browser.close();
}
