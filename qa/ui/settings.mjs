// Isolated-only acceptance for the real merchant and customer settings route.
import assert from 'node:assert/strict';
import { chromium } from '../admin/node_modules/playwright/index.mjs';

const origin = process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(origin).hostname, '127.0.0.1');
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  headless: true,
  args: ['--no-sandbox', '--disable-dev-shm-usage'],
});
let activePage;
try {
  for (const actor of ['merchant', 'linked']) {
    const merchant = actor === 'merchant';
    const page = await browser.newPage({ viewport: { width: 390, height: 800 } });
    activePage = page;
    page.setDefaultTimeout(15000);
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    const button = name => page.getByRole('button', { name, exact: true });
    const heading = name => page.getByRole('heading', { name, exact: true });
    const pageBanner = name => page.getByRole('banner', { name, exact: true });
    const enter = async () => {
      await page.goto(origin + '/?actor=' + actor);
      await page.getByText(merchant ? 'أرصدة المتجر' : /^ملخص الحسابات/)
        .waitFor({ timeout: 45000 });
      await button('الضبط').dispatchEvent('click');
      await pageBanner('الضبط الحساب وتفضيلات التطبيق').waitFor();
    };
    await enter();
    assert.equal(await button('تغيير كلمة المرور').count(), 0);
    assert.equal(await button('موظفو المتجر').count(), merchant ? 1 : 0);
    await button('بيانات الحساب').dispatchEvent('click');
    await pageBanner('بيانات الحساب عرض بيانات الحساب').waitFor();
    assert.equal(await button('رقم الجوال').count(), 0);
    await button('رجوع').dispatchEvent('click');
    await pageBanner('الضبط الحساب وتفضيلات التطبيق').waitFor();
    await button('مظهر التطبيق').dispatchEvent('click');
    await pageBanner('الضبط الحساب وتفضيلات التطبيق').waitFor();
    await button('رجوع').dispatchEvent('click');
    await button('الوضع النهاري').waitFor();
    console.log('PASS ' + actor + ': read-only details, return, in-place dark mode and role filtering');

    for (const [label, destination] of [
      ['الباقات والاشتراك', 'باقتي واشتراكاتي'],
      ['حسابات العمل', 'حسابات العمل'],
      ['شاركنا رأيك', 'شاركنا رأيك'],
      ...(merchant ? [
        ['موظفو المتجر', 'موظفو المتجر'],
        ['السجل المالي', 'سجل مطالبات التاجر'],
      ] : []),
    ]) {
      await enter();
      for (let attempt = 0; attempt < 5 && !(await button(label).count()); attempt++) {
        await page.mouse.move(180, 630);
        await page.mouse.wheel(0, 260);
        await page.waitForTimeout(150);
      }
      await button(label).dispatchEvent('click');
      await heading(destination).waitFor();
      assert.equal(await button('الرئيسية').count(), 1);
      console.log('PASS ' + actor + ': ' + label + ' opened the connected screen');
    }
    assert.deepEqual(errors, []);
    await page.close();
  }
} catch (error) {
  if (activePage && !activePage.isClosed()) {
    console.error((await activePage.locator('body').ariaSnapshot().catch(() => '')).slice(0, 6500));
  }
  throw error;
} finally {
  await browser.close();
}
