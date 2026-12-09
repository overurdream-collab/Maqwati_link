// Exercises owner + customer entry points against the real loopback API/PG.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {chromium} from '../admin/node_modules/playwright/index.mjs';
const base=process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(base).hostname,'127.0.0.1');
const browser=await chromium.launch({
  executablePath:process.env.CHROMIUM_PATH??'/usr/bin/chromium',
  args:['--no-sandbox','--disable-dev-shm-usage'],
});
async function api(path, session, body) {
  const res=await fetch(base+path,{
    headers:{
      ...(session?{authorization:'Bearer '+session.token}:{}),
      ...(body?{'content-type':'application/json','idempotency-key':randomUUID()}:{}),
    },
    ...(body?{method:'POST',body:JSON.stringify(body)}:{}),
  });
  assert.ok(res.ok,path+' '+res.status+' '+await res.clone().text());
  return res.json();
}
const button=(page,name)=>page.getByRole('button',{name,exact:true});
async function click(page,name){const locator=button(page,name);await locator.waitFor({timeout:15000});await eventually(async()=>assert.equal(await locator.isEnabled(),true));await locator.dispatchEvent('click');}
const receipt=(page,path)=>{
  const pending=page.waitForResponse(r=>new URL(r.url()).pathname===path &&
    r.request().method()==='POST',{timeout:25000}).then(async r=>{
      assert.ok(r.ok(),path+' '+r.status()+' '+await r.text());return r;
    });
  pending.catch(()=>{});
  return pending;
};
async function eventually(fn,timeout=25000) {
  let error;
  for(const end=Date.now()+timeout;Date.now()<end;) {
    try{return await fn();}catch(e){error=e;}
    await new Promise(r=>setTimeout(r,200));
  }
  throw error;
}
try {
  const ms=await api('/qa/session?actor=merchant'),cs=await api('/qa/session?actor=linked');
  await api('/v1/merchant/booking-settings',ms,{enabled:true,all_day:true});
  const localNow = new Date(Date.now()+3*3600000);
  const today=localNow.toISOString().slice(0,10);
  if (localNow.getUTCHours() >= 15) localNow.setUTCDate(localNow.getUTCDate()+1);
  const expected=localNow.toISOString().slice(0,10);
  const common={booking_day:today,pickup_time:'11:00',bundles:2,settlement:'unpaid'};
  const offer=await api('/v1/merchant/bookings',ms,{
    ...common,customer_id:cs.id,item:'عرض التاجر',unit_price:'5',currency:'USD',
  });
  assert.equal(offer.booking_day,expected);
  const draft=async(item,price)=>api('/v1/customer/bookings',cs,{
    ...common,merchant_id:ms.id,item,unit_price:price,currency:'YER',
  });
  assert.equal((await draft('حجز العميل الأول','6')).booking_day,expected);
  await draft('حجز العميل الثاني','7.5');
  const settings={viewport:{width:430,height:980},timezoneId:'Asia/Aden'};
  const merchant=await browser.newPage(settings),customer=await browser.newPage(settings);
  const errors=[];
  for(const page of [merchant,customer])page.on('pageerror',e=>errors.push(e.message));
  await Promise.all([merchant.goto(base+'/?actor=merchant'),customer.goto(base+'/?actor=linked')]);
  await click(customer,'استديو');
  await customer.getByText('حجوزاتي',{exact:true}).click();
  await click(customer,'موافقة وتحديد الكمية');
  await customer.getByRole('textbox',{name:'الكمية',exact:true}).waitFor();
  const accepted=receipt(customer,`/v1/customer/bookings/${offer.booking_id}/confirm`);
  await click(customer.getByRole('alertdialog'),'اعتماد الحجز');
  assert.equal((await (await accepted).json()).bundles,2);

  console.log('PASS customer confirmed the merchant booking with the displayed quantity');
  await click(merchant,'مساحتي');
  await merchant.getByRole('button',{name:/^الحجوزات/}).dispatchEvent('click');
  await click(merchant,'إدارة الكل');
  const batchPath='/v1/merchant/bookings/batch';
  let result=receipt(merchant,batchPath);
  await click(merchant,'اعتماد الكل (2)');
  assert.equal((await (await result).json()).items.length,2);
  console.log('PASS merchant approved both customer bookings from the management screen');

  await click(merchant,'تحديد الكل');
  await click(merchant,'تسليم المحدد (3)');
  result=receipt(merchant,batchPath);
  await click(merchant.getByRole('alertdialog'),'تأكيد التسليم');
  assert.ok((await (await result).json()).items.every(b=>b.status==='collected'));

  await click(merchant,'تحديد الكل');
  await click(merchant,'تحويل المحدد إلى مديونية (3)');
  const review=merchant.getByRole('alertdialog');
  result=receipt(merchant,batchPath);
  await click(review,'إرسال طلبات المديونية');
  assert.ok((await (await result).json()).items.every(b=>b.debt_status==='pending'));
  assert.deepEqual((await api('/qa/state')).movements,[]);

  await click(customer,'الرئيسية');
  await customer.getByRole('button',{name:/^تحتاج إلى مراجعتك/}).dispatchEvent('click');
  const card=customer.getByRole('group',{name:/حجز: عرض التاجر/}).last();
  await card.waitFor({timeout:25000});
  await click(card,'موافقة');
  await click(customer.getByRole('alertdialog'),'تأكيد');
  await eventually(async()=>assert.deepEqual((await api('/qa/state')).movements.map(m=>[m.amount,m.currency]),[['10.0000','USD']]));
  const rejection=customer.getByRole('group',{name:/حجز: حجز العميل الأول/}).last();
  await click(rejection,'رفض');
  await click(customer.getByRole('alertdialog'),'تأكيد');
  await eventually(async()=>{
    const rows=(await api('/v1/customer/bookings',cs)).items;
    assert.deepEqual(new Map(rows.map(b=>[b.item,b.debt_status])),new Map([
      ['عرض التاجر','approved'],['حجز العميل الأول','rejected'],['حجز العميل الثاني','pending'],
    ]));
  });
  assert.deepEqual((await api('/qa/state')).movements.map(m=>[m.amount,m.currency]),[['10.0000','USD']]);
  for (const [page, actor] of [[merchant,'merchant'],[customer,'linked']]) {
    // Reload first: the inbox must not depend on an event having appeared as
    // an animation in this browser instance.
    await page.goto(base+'/?actor='+actor);
    await click(page,'التنبيهات');
    await page.getByText('التنبيهات والحجوزات',{exact:true}).waitFor();
    await eventually(async()=>{
      const inbox=await page.locator('body').ariaSnapshot();
      assert.match(inbox,/تحديث حالة الحجز/);
      assert.match(inbox,/تحديث حركة مالية/);
    });
  }
  console.log('PASS both role bells reload persisted booking and financial notifications from the server');
  assert.deepEqual(errors,[]);
  console.log('PASS two-role booking consent and quantity, bulk approval/delivery/debt across currencies, independent approval/rejection and one ledger posting');
} catch(error) {
  for(const context of browser.contexts()) for(const page of context.pages()) {
    console.log((await page.locator('body').ariaSnapshot()).slice(-12000));
  }
  throw error;
} finally {
  await browser.close();
}
