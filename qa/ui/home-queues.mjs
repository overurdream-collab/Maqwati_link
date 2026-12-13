// Browser and API acceptance for the three role-specific home queues.
// Only the disposable loopback fixture may be used.
import assert from 'node:assert/strict';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.ok(origin && new URL(origin).hostname === '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
const page = await browser.newPage({viewport: {width: 390, height: 1100}});
const request = page.request;
const get = async (path, actor, options = {}) => {
  const headers = actor ? {authorization: 'Bearer ' + actor.token} : {};
  const result = await request.fetch(origin + path, {...options, headers});
  assert.ok(result.ok(), path + ': ' + result.status() + ' ' + await result.text());
  return result.json();
};
const section = '/v1/financial/queue?bucket=';
try {
  const merchant = await get('/qa/session?actor=merchant');
  const customer = await get('/qa/session?actor=requester');
  const foreign = await get('/qa/session?actor=foreign');
  const baseline = await get('/v1/financial/snapshot?home_sections=1', merchant);
  await get('/v1/financial/relationships/request', customer, {
    method: 'POST', data: {merchant_id: merchant.id},
  });
  const changed = await get('/v1/financial/changes?home_sections=1&wait=0&after=' +
    encodeURIComponent(baseline.change_cursor), merchant);
  assert.ok(changed.home_queues.relationships.items.some(
    row => row.customer_id === customer.id && row.next_actor === 'merchant'));
  assert.ok(changed.home_queues.needs_action.items.every(row => row.source !== 'relationship'));
  assert.ok(changed.home_queues.waiting.items.every(row => row.source !== 'relationship'));
  assert.deepEqual((await get(section + 'relationships', foreign)).items, []);
  const first = await get(section + 'relationships&limit=1', merchant);
  assert.ok(first.next_cursor);
  const second = await get(section + 'relationships&limit=1&cursor=' +
    encodeURIComponent(first.next_cursor), merchant);
  assert.notEqual(second.items[0].id, first.items[0].id);
  const original = await get('/v1/financial/snapshot', merchant);
  assert.ok(original.needs_action.items.some(row => row.source === 'relationship'));
  assert.ok(original.waiting.items.some(row => row.source === 'relationship'));
  // The separate projection and paging must never claim approval happened.
  assert.ok((await get(section + 'relationships', customer)).items.every(
    row => row.status === 'pending' && row.next_actor === 'merchant'));

  for (const [actor, counterpart] of [['merchant', 'العملاء'], ['requester', 'التجار']]) {
    await page.goto(origin + '/?actor=' + actor);
    const labels = ['تحتاج إلى مراجعتك', 'في انتظار موافقة ' + counterpart, 'طلبات ارتباط ' + counterpart];
    const buttons = labels.map(label => page.getByRole('button', {name: new RegExp('^' + label)}));
    const positions = [];
    for (const button of buttons) {
      await button.waitFor({timeout: 25000});
      assert.equal(await button.count(), 1);
      positions.push((await button.boundingBox()).y);
    }
    assert.ok(positions[0] < positions[1] && positions[1] < positions[2], JSON.stringify(positions));
    assert.equal(await page.getByText('بحاجة لإجراء', {exact: true}).count(), 0);
    await buttons[2].dispatchEvent('click');
    await page.getByRole('heading', {name: labels[2], exact: true}).waitFor();
    const rows = (await get(section + 'relationships',
      actor === 'merchant' ? merchant : customer)).items;
    const pending = rows.find(row => row.customer_id === customer.id);
    assert.ok(pending);
    const name = actor === 'merchant' ? pending.contact_name : pending.merchant_name;
    const status = actor === 'merchant' ? 'بانتظار قرارك' : 'بانتظار موافقة الطرف الآخر';
    let snapshot = '';
    for (let attempt = 0; attempt < 60; attempt++) {
      snapshot = await page.locator('body').ariaSnapshot();
      if (snapshot.includes(name) && snapshot.includes(status)) break;
      await page.waitForTimeout(100);
    }
    assert.ok(snapshot.includes(name) && snapshot.includes(status), snapshot);
    if (actor === 'merchant') {
      assert.equal(await page.getByRole('button', {name: 'موافقة', exact: true}).count(), 1);
      // Click then cancel; the approval control is real and does not mutate on entry.
      await page.getByRole('button', {name: 'موافقة', exact: true}).dispatchEvent('click');
      await page.getByText('الموافقة على الطلب', {exact: true}).waitFor();
      await page.getByRole('button', {name: 'إلغاء', exact: true}).dispatchEvent('click');
    } else {
      assert.equal(await page.getByRole('button', {name: 'موافقة', exact: true}).count(), 0);
    }
    console.log('PASS three home queues and relationship actions:', actor);
  }
} finally {
  await browser.close();
}
