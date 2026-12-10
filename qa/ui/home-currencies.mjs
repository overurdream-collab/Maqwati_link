// Smoke the real Flutter homes on the isolated browser fixture.
// Exact banner/card geometry is asserted at the render-box level by Flutter.
import assert from 'node:assert/strict';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.ok(origin && new URL(origin).hostname === '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
try {
  for (const {width, scale, dark, pink} of [
    {width: 360, scale: 1, dark: 0, pink: 0},
    {width: 320, scale: 2, dark: 1, pink: 1},
  ]) {
    for (const actor of ['merchant', 'linked']) {
      const page = await browser.newPage({viewport: {width, height: 1100}});
      const errors = [];
      page.on('pageerror', error => errors.push(error.message));
      await page.goto(origin + '/?' + new URLSearchParams({
        actor, textScale: scale, dark, pink,
      }));
      await page.getByRole('heading', {
        name: actor === 'merchant' ? 'أرصدة المتجر' : 'ملخص الحسابات', exact: true,
      }).waitFor({timeout: 45000});
      await page.getByRole('img', {name: /^إعلان /}).first().waitFor();
      for (const [short, full] of [
        ['ريال يمني', 'الريال اليمني'],
        ['ريال سعودي', 'الريال السعودي'],
        ['دولار', 'الدولار الأمريكي'],
      ]) {
        await page.getByRole('button', {name: short, exact: true}).dispatchEvent('click');
        await page.getByText(new RegExp('^' + full + ': (?!المسدد)')).waitFor();
      }
      assert.deepEqual(errors, []);
      console.log('PASS advertised home and all three currency cards', {actor, width, scale, dark, pink});
      await page.close();
    }
  }
} finally {
  await browser.close();
}
