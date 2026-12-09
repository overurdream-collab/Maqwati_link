// Geometry and accessibility of the real Flutter homes on the isolated test server.
import assert from 'node:assert/strict';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.ok(origin && new URL(origin).hostname === '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
try {
  for (const {width, scale, dark} of [
    {width: 360, scale: 1, dark: 0},
    {width: 320, scale: 2, dark: 1},
  ]) {
    const sizes = [];
    for (const actor of ['merchant', 'linked']) {
      const page = await browser.newPage({viewport: {width, height: 1100}});
      const errors = [];
      page.on('pageerror', error => errors.push(error.message));
      await page.goto(origin + '/?' + new URLSearchParams({actor, textScale: scale, dark}));
      await page.getByRole('heading', {
        name: actor === 'merchant' ? 'أرصدة المتجر' : 'ملخص الحسابات', exact: true,
      }).waitFor({timeout: 45000});
      const tiles = ['الريال اليمني', 'الريال السعودي', 'الدولار الأمريكي']
        .map(name => page.getByRole('button', {name: new RegExp('^' + name + ':')}));
      const rows = [];
      for (const tile of tiles) {
        await tile.waitFor();
        const box = await tile.boundingBox();
        assert.ok(box.height >= 48 && box.height < (scale === 1 ? 70 : 112), JSON.stringify(box));
        rows.push(box);
      }
      const close = (a, b) => Math.abs(a - b) <= 1; // CSS subpixel rounding
      assert.ok(rows.every(r => close(r.width, rows[0].width) &&
        close(r.height, rows[0].height)),
      'three equal currency controls: ' + JSON.stringify(rows));
      sizes.push(rows.map(({width, height}) => ({width, height})));
      await tiles[1].dispatchEvent('click');
      await page.getByLabel(/الريال السعودي: المسدد المعتمد/).waitFor();
      assert.deepEqual(errors, []);
      await page.close();
    }
    assert.ok(sizes[0].every((tile, n) =>
      Math.abs(tile.width - sizes[1][n].width) <= 1 &&
      Math.abs(tile.height - sizes[1][n].height) <= 1),
    'merchant and customer tile geometry matches: ' + JSON.stringify(sizes));
    console.log('PASS shared home currency tiles', JSON.stringify({width, scale, tiles: sizes[0]}));
  }
} finally {
  await browser.close();
}
