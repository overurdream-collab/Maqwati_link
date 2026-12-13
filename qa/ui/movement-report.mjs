import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(origin).hostname, '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
try {
  const seed = await fetch(origin + '/qa/seed-queue');
  assert.ok(seed.ok);
  for (const actor of ['merchant', 'linked']) {
    const page = await browser.newPage({viewport: {width: 430, height: 1100}});
    await page.goto(origin + '/?actor=' + actor);
    await page.getByRole('button', {name: 'الحركة', exact: true}).dispatchEvent('click');
    if (actor === 'merchant') {
      const all = page.getByRole('button', {name: 'كل العملات', exact: true});
      await all.waitFor();
      await all.dispatchEvent('click');
    }
    const button = page.getByRole('button', {name: 'تصدير التقرير', exact: true});
    for (let scroll = 0; scroll < 30 && !(await button.isVisible()); scroll++) {
      await page.mouse.move(200, 700);
      await page.mouse.wheel(0, 1900);
      await page.waitForTimeout(150);
    }
    console.log('REPORT_DIAG start actor:',actor);
    const queried = page.waitForResponse(response =>
      new URL(response.url()).searchParams.get('report') === '1');
    const pending = page.waitForEvent('download', {timeout: 30000});
    // Observe failures immediately so teardown cannot mask the original error.
    void queried.catch(() => {});
    void pending.catch(() => {});
    await button.dispatchEvent('click');
    const response = await queried;
    console.log('REPORT_DIAG response status:',response.status());
    assert.ok(response.ok(), await response.text());
    const query = new URL(response.url()).searchParams;
    assert.match(query.get('from'), /^\d{4}-\d{2}-\d{2}$/);
    assert.match(query.get('to'), /^\d{4}-\d{2}-\d{2}$/);
    assert.ok(query.get('from') <= query.get('to'));
    assert.equal(query.get('currency'), null);
    const data = await response.json();
    console.log('REPORT_DIAG rows:',data.items?.length,'has next page:',Boolean(data.next_cursor),'has report version:',Boolean(data.report_version));
    assert.match(data.report_version, /^\d+$/);
    assert.equal(data.items.length, 60);
    const file = await pending;
    assert.ok(file.suggestedFilename().includes(query.get('from')));
    const bytes = readFileSync(await file.path());
    assert.equal(bytes.subarray(0, 5).toString(), '%PDF-');
    assert.equal([...bytes.toString('latin1').matchAll(/\/Type\s*\/Page\b/g)].length, 6);
    if (process.env.MOVEMENT_REPORT_TEST_PDF && actor === 'merchant') {
      await file.saveAs(process.env.MOVEMENT_REPORT_TEST_PDF);
    }
    console.log('PASS direct PDF download, 60 scoped records, six separate currency pages:', actor);
    await page.close();
  }
} finally {
  await browser.close();
}
