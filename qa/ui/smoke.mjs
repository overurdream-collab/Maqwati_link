// Uses only the disposable financial fixture and its synthetic signed sessions.
import {chromium} from '../admin/node_modules/playwright/index.mjs';
import assert from 'node:assert/strict';
import {mkdirSync,writeFileSync} from 'node:fs';
const base=process.env.FINANCIAL_UI_ORIGIN;
assert.ok(base&&new URL(base).hostname==='127.0.0.1','Use the isolated loopback fixture');
const output='.audit/ui-review';mkdirSync(output,{recursive:true});
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH??'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
const report={started_at:new Date().toISOString(),scope:'Real Flutter web UI, isolated PostgreSQL and signed synthetic merchant/customer sessions. No Android/device or production claim.',checks:[],variants:[],errors:[]};
let activePage;
const check=name=>{report.checks.push(name);console.log('PASS '+name);};
const button=(page,name)=>page.getByRole('button',{name,exact:true});
async function tap(page,name){const target=button(page,name);await target.waitFor();await target.dispatchEvent('click');await page.waitForTimeout(250);}
async function home(page){await tap(page,'الرئيسية');}
async function content(page,text){
 const deadline=Date.now()+15000;
 do {
  if((await page.locator('body').ariaSnapshot()).includes(text))return;
  await page.waitForTimeout(100);
 }while(Date.now()<deadline);
 assert.fail('Expected destination content: '+text);
}

try {
 for(const actor of ['merchant','linked']){
  for(const width of [320,430]){
   for(const [dark,pink] of [[0,0],[1,0],[0,1],[1,1]]){
    const context=await browser.newContext({viewport:{width,height:850}});
    const page=await context.newPage();activePage=page;page.setDefaultTimeout(15000);
    console.log("CHECK "+JSON.stringify({actor,width,dark,pink}));
    page.on('pageerror',e=>report.errors.push(e.message));
    const variant={actor,width,dark,pink};
    await page.goto(base+'/?'+new URLSearchParams({actor,dark:String(dark),pink:String(pink)}));
    await page.getByText(actor==='merchant'?'أرصدة المتجر':/^ملخص الحسابات/).waitFor({timeout:45000});
    await page.waitForTimeout(300);
    for(const name of actor==='merchant'?['الحركة','العملاء','مساحتي','الرئيسية']:['الحركة','استديو','التجار','اكتشف','الرئيسية']){
      await tap(page,name);
      assert.equal(await button(page,'الرئيسية').count(),1);
      const merchantTitles={'الحركة':'جميع تعاملاتك المالية','مساحتي':'خدمات المتجر','الرئيسية':'أرصدة المتجر'};
      const customerTitles={'الحركة':'سجل الحركة','استديو':'استوديو التجار','التجار':'التجار وحساباتك','اكتشف':'استكشف المتاجر العاملة الآن'};
      const title=actor==='merchant'?merchantTitles[name]:customerTitles[name];
      if (actor === 'merchant' && name === 'العملاء') {
        await page.getByRole('heading', {name:'العملاء', exact:true}).waitFor();
        await content(page, 'قائمة العملاء');
        await page.getByRole('button', {name:/عميل مرتبط/}).first().waitFor();
        assert.equal(await page.getByRole('button', {name:/حساب مستقل/}).count(), 0);
      } else {
        await content(page,title??'ملخص الحسابات');
      }
      if(actor==='merchant'&&name==='مساحتي'&&width===430)
        await page.screenshot({path:output+'/merchant-space-'+dark+'-'+pink+'.png'});

    }
    const label=dark?'الوضع النهاري':'الوضع الليلي';
    await tap(page,label);
    await button(page,dark?'الوضع الليلي':'الوضع النهاري').waitFor();
    await tap(page,dark?'الوضع الليلي':'الوضع النهاري');
    await tap(page,'التنبيهات');
    await page.getByText('التنبيهات والحجوزات',{exact:true}).first().waitFor();
    await page.keyboard.press('Escape');await page.waitForTimeout(250);
    // Flutter removes hidden navigation from semantics as well as hit testing.
    await page.mouse.move(width/2,500);
    await page.mouse.wheel(0,350);await page.waitForTimeout(700);
    assert.equal(await button(page,'الرئيسية').count(),0,'down scroll hides navigation');
    await page.mouse.wheel(0,-120);await page.waitForTimeout(600);
    assert.equal(await button(page,'الرئيسية').count(),1,'up scroll restores navigation');
    await home(page);
    if(actor==='merchant'){
      await tap(page,'إضافة سريعة');
      for(const name of ['تسجيل دين','استلام مبلغ','تسجيل عميل جديد','مسح الباركود'])assert.equal(await button(page,name).count(),1);
      await tap(page,'إغلاق');
      await tap(page,'إضافة سريعة');await tap(page,'تسجيل دين');
      const picker = page.getByRole('alertdialog').filter({
        has: page.getByRole('textbox', {name:'البحث بالاسم أو رقم الهاتف', exact:true}),
      });
      await picker.getByRole('button', {name:/^عميل مرتبط /}).waitFor();
      await page.keyboard.press('Escape');
      await picker.waitFor({state:'hidden'});
      await button(page,'الرئيسية').waitFor();
      await home(page);
    }else{
      await tap(page,'التجار');await tap(page,'دخول المتجر');
      assert.equal(await button(page,'الرئيسية').count(),1,'store retains navigation');
      if(width===430){
        await page.waitForTimeout(400);
        await page.screenshot({path:output+'/customer-store-'+dark+'-'+pink+'.png'});
      }
      await tap(page,'معاينة كشف الحساب');
      await page.getByRole('heading',{name:'الدفتر المالي المشترك',exact:true}).waitFor();
      assert.equal(await button(page,'الرئيسية').count(),1,'second-level ledger retains navigation');
      await home(page);
    }
    if(width===430&&dark===0&&pink===0){
      const destinations=[['الباقات','باقتي واشتراكاتي'],['شاركنا رأيك','شاركنا رأيك'],['حسابات العمل','حسابات العمل']];
      if(actor==='merchant')destinations.push(['موظفو المتجر','موظفو المتجر']);
      for(const [label,title] of destinations){
        await tap(page,'الضبط');
        const destination=page.getByRole('button',{name:new RegExp('^'+label)});
        for(let attempt=0;attempt<6&&await destination.count()===0;attempt++){
          await page.mouse.move(width/2,550);await page.mouse.wheel(0,220);await page.waitForTimeout(200);
        }
        await destination.dispatchEvent('click');
        await page.getByRole('heading',{name:title,exact:true}).waitFor();
        assert.equal(await button(page,'الرئيسية').count(),1,'settings destination retains navigation');
        await home(page);
      }
      check(actor+': settings routes retain navigation and return to the account');
    }
    // Capture the top of home after scrolling back, and pause the banner so
    // evidence does not accidentally show the middle of its slide transition.
    await page.mouse.move(width/2,500);await page.mouse.wheel(0,-12000);
    await page.waitForTimeout(600);
    await page.mouse.move(width/2,170);await page.mouse.down();
    await page.waitForTimeout(500);
    await page.screenshot({path:output+'/'+actor+'-'+width+'-'+dark+'-'+pink+'.png'});
    await page.mouse.up();
    report.variants.push(variant);
    await context.close();
   }
  }
  check(actor+': 8 theme/width variants, all main destinations, theme toggle, notifications, scroll navigation and nested financial routes');
 }
 assert.deepEqual(report.errors,[]);
 check('No unhandled browser exceptions');
 report.completed_at=new Date().toISOString();
} catch(error) {report.failure=error.message;if(activePage&&!activePage.isClosed()){await activePage.screenshot({path:output+'/failure.png'});writeFileSync(output+'/failure-aria.txt',await activePage.locator('body').ariaSnapshot());}throw error;}
finally {writeFileSync(output+'/results.json',JSON.stringify(report,null,2));await browser.close();}
