import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const base = process.env.FINANCIAL_UI_ORIGIN ?? 'http://127.0.0.1:8788';
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM_PATH ?? '/usr/bin/chromium',
  headless: true, args: ['--no-sandbox','--disable-dev-shm-usage'],
});
const issues = [];
const name = 'عميل بانتظار الارتباط';
const balance = s => {
  const amount = s.currencies.find(x => x.currency === 'YER').balance;
  return amount === '0' ? '0.0000' : amount;
};
async function state() {
  const r = await fetch(base + '/qa/state');
  assert.ok(r.ok);
  return r.json();
}
async function eventually(fn, timeout = 24000) {
  let last;
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    try { return await fn(); } catch (e) { last = e; }
    await new Promise(r => setTimeout(r, 130));
  }
  throw last;
}
async function open(actor) {
  const context = await browser.newContext({viewport: {width: 430, height: 1150}});
  const page = await context.newPage();
  page.on('pageerror', e => issues.push(e.message));
  await page.goto(base + '/?actor=' + actor);
  await page.getByText(actor === 'merchant' ? 'أرصدة المتجر' : /^ملخص الحسابات/).waitFor({timeout: 45000});
  return page;
}
async function submit(page, type, amount, note) {
  const payment = type === 'payment';
  await page.getByRole('button', {name: payment ? 'تسجيل تسديد' : 'إضافة دين', exact: true}).dispatchEvent('click');
  const dialog = page.getByRole('alertdialog');
  for (const [label, value] of [['المبلغ', amount], ['الوصف (اختياري)', note]]) {
    const input = dialog.getByRole('textbox', {name: label, exact: true});
    await input.focus();
    await eventually(async () => assert.ok(await input.evaluate(e => e.getRootNode().activeElement === e)), 5000);
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    await input.fill(value);
    assert.equal(await input.inputValue(), value);
  }
  await dialog.getByRole('button', {name: payment ? 'حفظ المبلغ المستلم' : 'حفظ كدين معلق', exact: true}).dispatchEvent('click');
  await dialog.waitFor({state:'hidden'});
}
async function approve(page, note) {
  const item = page.getByRole('group', {name: note ? new RegExp(note) : /طلب الارتباط/}).last();
  const action = note ? item.getByRole('button', {name:'موافقة', exact:true}) : page.getByRole('button', {name:'موافقة', exact:true}).first();
  await action.dispatchEvent('click');
  const dialog = page.getByRole('alertdialog');
  await dialog.getByRole('button', {name:'تأكيد', exact:true}).dispatchEvent('click');
  await dialog.waitFor({state:'hidden'});
}
async function downloadPdf(page, locator, filename) {
  for (let scroll = 0; scroll < 24 && !(await locator.count()); scroll++) {
    await page.mouse.move(205, 800);
    await page.mouse.wheel(0, 490);
    await page.waitForTimeout(160);
  }
  await locator.waitFor();
  const pending = page.waitForEvent('download', {timeout: 35000});
  await locator.dispatchEvent('click');
  const download = await pending;
  assert.match(download.suggestedFilename(), filename);
  assert.equal(await download.failure(), null);
  const bytes = await readFile(await download.path());
  assert.equal(bytes.subarray(0, 5).toString(), '%PDF-');
  assert.ok(bytes.length > 1000);
}
let merchant, client;
try {
  merchant = await open('merchant');
  client = await open('pending');
  for (const [page, tab, heading] of [
    [merchant, 'الحركة', 'الحركة'],
    [merchant, 'مساحتي', 'مساحتي'],
    [client, 'الحركة', 'الحركة'],
    [client, 'التجار', 'التجار'],
  ]) {
    const homeBack = page.getByRole('button', {name:'العودة للرئيسية', exact:true});
    assert.equal(await homeBack.count(), 0);
    await page.getByRole('button', {name:tab, exact:true}).dispatchEvent('click');
    await page.getByRole('heading', {name:heading, exact:true}).waitFor();
    await homeBack.dispatchEvent('click');
    await homeBack.waitFor({state:'hidden'});
  }
  console.log('PASS styled tab headings and contextual return in both authenticated roles');
  await merchant.getByRole('button', {name:'العملاء', exact:true}).dispatchEvent('click');
  await merchant.getByRole('heading', {name:'العملاء', exact:true}).waitFor();
  const card = merchant.getByRole('button',{name:new RegExp(name)});
  await card.first().waitFor();
  assert.equal(await card.count(), 1);
  const initialList = await merchant.locator('body').ariaSnapshot();
  const header = initialList.indexOf('إجمالي الرصيد المعتمد');
  assert.ok(header >= 0 && header < initialList.indexOf('قائمة العملاء'), initialList);
  for (const label of ['الريال اليمني: 0','الريال السعودي: 0','الدولار الأمريكي: 0']) {
    assert.ok(initialList.includes(label), initialList);
  }
  const pendingText='الارتباط بانتظار الموافقة';
  await eventually(async () => assert.ok((await card.ariaSnapshot()).includes(pendingText)));
  await client.getByRole('button', {name:/^طلبات ارتباط التجار/}).dispatchEvent('click');
  await client.getByRole('heading', {name:'طلبات ارتباط التجار', exact:true}).waitFor();
  await approve(client);
  await eventually(async () => {
    assert.equal(await card.count(), 1);
    const a = await card.ariaSnapshot();
    assert.ok(a.includes('مرتبط'), a);
    assert.ok(!a.includes(pendingText), a);
    assert.equal((await state()).snapshots.pending.contacts.items[0].relationship_status, 'approved');
  });
  await card.dispatchEvent('click');
  await merchant.getByRole('button', {name:'العودة للعملاء', exact:true}).waitFor();
  for (const [type,amount,note] of [['debt','25','ACCOUNT-DETAIL-DEBT'],['payment','7','ACCOUNT-DETAIL-PAYMENT']]) {
    const before = await state();
    await submit(merchant,type,amount,note);
    await eventually(async () => {
      const snapshot = await state();
      const rows = snapshot.snapshots.pending.records.items.filter(x => x.description === note);
      assert.equal(rows.length, 1);
      assert.equal(rows[0].type, type);
      assert.equal(rows[0].status, type === 'debt' ? 'pending' : 'approved');
      if(type==='debt'){
        assert.equal(balance(snapshot.snapshots.pending), balance(before.snapshots.pending));
        assert.equal(balance(snapshot.snapshots.merchant), balance(before.snapshots.merchant));
      }else{
        assert.equal(rows[0].approval_method,'merchant_receipt');
        assert.equal(balance(snapshot.snapshots.pending),'18.0000');
        assert.equal(balance(snapshot.snapshots.merchant),'18.0000');
      }
    });
    await eventually(async () => {
      const account = await merchant.locator('body').ariaSnapshot();
      assert.ok(account.includes(note), account);
      const approvedNow = type === 'debt' ? '0' : '18';
      assert.ok(account.includes(`الريال اليمني: ${approvedNow}`), account);
    });
    if (type === 'debt') {
      for (const page of [client, merchant]) {
        await eventually(async () => {
          const a = await page.locator('body').ariaSnapshot();
          assert.match(a, /دين — بانتظار الموافقة 25\.0000 YER/);
        }, 8000);
      }
      console.log('PASS live financial arrival shown in both authenticated sessions');
      await client.getByRole('button', {name:'الرئيسية', exact:true}).dispatchEvent('click');
      await client.getByRole('button', {name:/^تحتاج إلى مراجعتك/}).dispatchEvent('click');
      await client.getByRole('group', {name:new RegExp(note)}).last().waitFor();
      await approve(client,note);
    }
    const expected = type === 'debt' ? '25.0000' : '18.0000';
    await eventually(async () => {
      const d = await state();
      assert.equal(balance(d.snapshots.pending), expected);
      assert.equal(balance(d.snapshots.merchant), expected);
      assert.equal(d.movements.filter(x => x.customer_id === d.actors.pending.id && x.type === type).length,1);
    });
  }
  await eventually(async () => {
    const account = await merchant.locator('body').ariaSnapshot();
    assert.match(account, /الرصيد الختامي المعتمد 18 YER/);
    for (const label of ['الريال اليمني: 18','الريال السعودي: 0','الدولار الأمريكي: 0']) {
      assert.ok(account.includes(label), account);
    }
  });
  await downloadPdf(merchant, merchant.getByRole('button', {name:'تصدير PDF', exact:true}),
    /^maqwati_statement_.*\.pdf$/);
  await downloadPdf(merchant, merchant.getByRole('button', {name:'مشاركة الكشف', exact:true}),
    /^maqwati_statement_.*\.pdf$/);
  console.log('PASS export and the web share fallback each deliver the merchant statement PDF');
  await merchant.getByRole('button', {name: 'العودة للعملاء', exact: true}).dispatchEvent('click');
  await eventually(async () => {
    const list = await merchant.locator('body').ariaSnapshot();
    assert.ok(list.includes('الريال اليمني: 18'), list);
  });
  await merchant.getByRole('button', {name:'مساحتي', exact:true}).dispatchEvent('click');
  const shortcut = name => merchant.getByRole('button', {name, exact:true});
  const backToSpace = () => shortcut('العودة إلى مساحتي').dispatchEvent('click');
  await merchant.getByRole('group', {name:/^واجهة المتجر/}).waitFor();
  await shortcut('بيانات المتجر').waitFor();
  await merchant.getByRole('button', {name:'إضافة أو تعديل عنوان المتجر'}).waitFor();
  const profile = await (await fetch(base + '/qa/session?actor=merchant')).json();
  async function storeRead(path) {
    const response = await fetch(base + '/v1/merchant/' + path, {
      headers: {Authorization:'Bearer ' + profile.token},
    });
    assert.ok(response.ok);
    return response.json();
  }
  const beforeSwitch = await storeRead('booking-settings');
  await eventually(async () => assert.match(await merchant.locator('body').ariaSnapshot(), /مفتوح/));
  const storeSwitch = merchant.getByRole('switch', {name:'فتح أو إغلاق المتجر'});
  await storeSwitch.waitFor();
  await storeSwitch.dispatchEvent('click');
  await eventually(async () => {
    assert.equal((await storeRead('storefront')).is_open, false);
    assert.match(await merchant.locator('body').ariaSnapshot(), /مغلق/);
  });
  await storeSwitch.dispatchEvent('click');
  await eventually(async () => {
    assert.equal((await storeRead('storefront')).is_open, true);
    assert.match(await merchant.locator('body').ariaSnapshot(), /مفتوح/);
  });
  assert.deepEqual(await storeRead('booking-settings'), beforeSwitch);
  console.log('PASS storefront switch on the hub published both states without changing booking settings');
  if (process.env.SPACE_UI_SCREENSHOT) {
    await merchant.screenshot({path: process.env.SPACE_UI_SCREENSHOT});
  }
  for (const [name, marker, unrelated] of [
    ['الاستوديو', 'استوديو التاجر', 'بيانات المتجر'],
    ['تنبيهات', 'الإرسال المباشر غير متاح', 'استوديو التاجر'],
    ['التقييمات', 'تقييمات العملاء غير متصلة بالخادم', 'تفاعل الجمهور'],
    ['الإحصاءات', 'بانتظار التأكيد: 0', 'تقييمات المتجر'],
  ]) {
    await shortcut(name).dispatchEvent('click');
    await eventually(async () => {
      const view = await merchant.locator('body').ariaSnapshot();
      assert.ok(view.includes(marker), view);
      assert.ok(!view.includes(unrelated), view);
      assert.equal(await shortcut('الرئيسية').count(), 1, 'bottom navigation remains accessible');
    });
    await backToSpace();
  }
  console.log('PASS merchant hub opens only the selected tools; disconnected sources are explicit');
  await merchant.getByRole('button', {name:/^الحجوزات/}).dispatchEvent('click');
  await downloadPdf(merchant, merchant.getByRole('button', {name:/استخراج كشف التجهيز اليومي PDF/}),
    /^maqwati_preparation_.*\.pdf$/);
  await downloadPdf(merchant, merchant.getByRole('button', {name:'مشاركة كشف التجهيز', exact:true}),
    /^maqwati_workers_.*\.pdf$/);
  console.log('PASS bookings download and web share fallback produce separate preparation PDFs');
  const beforeManual = (await state()).snapshots.merchant.contacts.items.length;
  await merchant.getByRole('button', {name:'العملاء', exact:true}).dispatchEvent('click');
  await merchant.getByRole('button', {name:'سجل مطالبات التاجر', exact:true}).dispatchEvent('click');
  await merchant.getByRole('heading', {name:'سجل مطالبات التاجر', exact:true}).waitFor();
  await merchant.getByRole('button', {name:'العملاء', exact:true}).dispatchEvent('click');
  await merchant.getByRole('heading', {name:'العملاء', exact:true}).waitFor();

  await merchant.getByRole('button', {name:'إضافة سريعة', exact:true}).dispatchEvent('click');
  const quickActionsOrder = ['تسجيل عميل جديد', 'مسح الباركود', 'تسجيل دين', 'استلام مبلغ'];
  await eventually(async () => {
    // Read the semantic order without relying on browser engine internals.
    const snapshot = await merchant.locator('body').ariaSnapshot();
    let prior = -1;
    for (const label of quickActionsOrder) {
      const button = merchant.getByRole('button', {name:label, exact:true});
      assert.equal(await button.count(), 1);
      const index = snapshot.indexOf('button "'+label+'"');
      assert.ok(index > prior, label+' is out of order');
      prior = index;
    }
  });
  const [navHome, lowerAction] = await Promise.all([
    merchant.getByRole('button', {name:'الرئيسية', exact:true}).boundingBox(),
    merchant.getByRole('button', {name:'استلام مبلغ', exact:true}).boundingBox(),
  ]);
  assert.ok(navHome && lowerAction && lowerAction.y + lowerAction.height <= navHome.y,
    JSON.stringify({navHome, lowerAction}));
  if (process.env.FINANCIAL_UI_CAPTURE_QUICK_ACTIONS === '1')
    await merchant.screenshot({path:'.audit/financial-cycle/quick-actions-glass.png'});
  console.log('PASS compact quick actions expose four ordered accessible buttons');
  await merchant.getByRole('button', {name:'استلام مبلغ', exact:true}).dispatchEvent('click');
  const quickPicker = merchant.getByRole('alertdialog').filter({has:merchant.getByRole('textbox', {name:'البحث بالاسم أو رقم الهاتف', exact:true})});
  await quickPicker.getByRole('textbox', {name:'البحث بالاسم أو رقم الهاتف', exact:true}).waitFor();
  assert.equal(await merchant.getByRole('heading', {name:'سجل مطالبات التاجر', exact:true}).count(), 0);
  await quickPicker.getByRole('button', {name:'إلغاء', exact:true}).dispatchEvent('click');
  await quickPicker.waitFor({state:'hidden'});
  await merchant.getByRole('button', {name:'إضافة سريعة', exact:true}).dispatchEvent('click');
  await merchant.getByRole('button', {name:'مسح الباركود', exact:true}).dispatchEvent('click');
  await merchant.getByRole('button', {name:'تسجيل العميل يدويًا', exact:true}).dispatchEvent('click');
  const contactDialog = merchant.getByRole('alertdialog');
  await contactDialog.getByRole('textbox', {name:'رقم الجوال', exact:true}).waitFor();
  await contactDialog.getByRole('button', {name:'إلغاء', exact:true}).dispatchEvent('click');
  assert.equal((await state()).snapshots.merchant.contacts.items.length, beforeManual);
  console.log('PASS web manual fallback opens real contact form and cancel does not write');
  assert.deepEqual(issues,[]);
  console.log('PASS one merchant card through live approval; debt/payment from the same details, debt posted once after customer approval and receipt posted once without it');
} catch (e) {
  for (const [label,page] of [['merchant',merchant],['customer',client]])
    if (page) console.error(label, (await page.locator('body').ariaSnapshot().catch(()=>'' )).slice(0,12000));
  throw e;
} finally { await browser.close(); }
