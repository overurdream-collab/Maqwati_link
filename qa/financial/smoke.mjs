import {chromium} from '../admin/node_modules/playwright/index.mjs';
import assert from 'node:assert/strict';
import {performance} from 'node:perf_hooks';
import {writeFileSync,mkdirSync} from 'node:fs';
const base=process.env.FINANCIAL_UI_ORIGIN??'http://127.0.0.1:8788',output='.audit/financial-cycle';
mkdirSync(output,{recursive:true});
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH??'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
const contexts=[],pages={},errors=[],queueResponses=[],commits=new Map(),report={started_at:new Date().toISOString(),authentication:'Synthetic RSA-signed issuer fixtures verified by the actual finance JWT verifier. Separate browser storage for every actor. No real SMS or production data.',scope:process.env.FINANCIAL_UI_SCENARIO??'complete',checks:[],ui_delivery_ms:[]};
const check=name=>{report.checks.push(name);console.log('PASS '+name);};
async function state(){const response=await fetch(base+'/qa/state');assert.ok(response.ok);return response.json();}
async function eventually(fn,timeout=15000){const end=Date.now()+timeout;let last;while(Date.now()<end){try{return await fn();}catch(e){last=e;await new Promise(r=>setTimeout(r,100));}}throw last;}
async function open(actor){
 const context=await browser.newContext({viewport:{width:430,height:1000}});contexts.push(context);
 const page=await context.newPage();pages[actor]=page;
 page.on('response',async response=>{const url=new URL(response.url());if(response.ok()&&url.pathname==='/v1/financial/queue'&&url.searchParams.get('limit')==='50'){try{queueResponses.push({actor,data:await response.json()});}catch{}}});
 page.on('pageerror',error=>errors.push({actor,message:error.message}));
 page.on('response',response=>{if(response.request().method()==='POST'&&response.url().includes('/v1/merchant/claims')&&response.ok()){const data=response.request().postDataJSON();if(data?.description)commits.set(data.description,performance.now());console.log('COMMIT '+data?.description);}});
 await page.goto(base+'/?actor='+actor);
 await page.getByText(actor==='merchant'?'أرصدة المتجر':/^ملخص الحسابات/).waitFor({timeout:45000});
 return page;
}
async function home(page){
 const end=Date.now()+10000;
 while(Date.now()<end){
  const main=page.getByRole('button',{name:'الرئيسية',exact:true});
  if(await main.isVisible().catch(()=>false)){await main.dispatchEvent('click');return;}
  const contacts=page.getByRole('button',{name:'العودة للعملاء',exact:true});
  const back=page.getByRole('button',{name:'رجوع',exact:true}).last();
  if(await contacts.isVisible().catch(()=>false)){if(await contacts.isEnabled())await contacts.dispatchEvent('click');}
  else if(await back.isVisible().catch(()=>false))await back.dispatchEvent('click');
  await page.waitForTimeout(350);
 }
 throw new Error('Could not return to the real home screen');
}
async function debt(page,customer,amount,currency,marker){
 await home(page);
 await page.getByRole('button',{name:'إضافة سريعة',exact:true}).dispatchEvent('click');
 await page.getByRole('button',{name:'تسجيل دين',exact:true}).dispatchEvent('click');
 const picker=page.getByRole('alertdialog').filter({has:page.getByRole('textbox',{name:'البحث بالاسم أو رقم الهاتف',exact:true})});
 await picker.getByRole('button',{name:new RegExp('^'+customer+' ')}).dispatchEvent('click');
 const dialog=page.getByRole('alertdialog').filter({has:page.getByRole('textbox',{name:'المبلغ',exact:true})});
 const amountInput=dialog.getByRole('textbox',{name:'المبلغ',exact:true});
 await amountInput.click({force:true});await page.waitForTimeout(100);await amountInput.pressSequentially(amount,{delay:25});
 const descriptionInput=dialog.getByRole('textbox',{name:'الوصف (اختياري)',exact:true});
 await descriptionInput.click({force:true});await page.waitForTimeout(100);await descriptionInput.pressSequentially(marker,{delay:25});
 await descriptionInput.press('Tab');
 if(currency!=='YER'){await dialog.getByRole('button',{name:'YER',exact:true}).dispatchEvent('click');await page.getByRole('menuitem',{name:currency,exact:true}).dispatchEvent('click');}
 await dialog.getByRole('button',{name:'حفظ كدين معلق',exact:true}).dispatchEvent('click');
 await dialog.waitFor({state:'hidden'});
 await home(page);
}
async function approvals(page, links=false){await home(page);const title=links?(page===pages.merchant?'طلبات ارتباط العملاء':'طلبات ارتباط التجار'):'تحتاج إلى مراجعتك';await page.getByRole('button',{name:new RegExp('^'+title)}).dispatchEvent('click');await page.getByRole('heading',{name:title,exact:true}).waitFor();}
async function decideFirst(page,accept=true){
 const decision=page.getByRole('button',{name:accept?'موافقة':'رفض',exact:true}).first();
 await eventually(async()=>assert.equal(await decision.isEnabled(),true));
 await decision.dispatchEvent('click');
 await page.getByRole('alertdialog').getByRole('button',{name:'تأكيد',exact:true}).dispatchEvent('click');
 await page.getByRole('alertdialog').waitFor({state:'hidden'});
}
async function approveLinkedDebt(page, actor, marker, currency, amount) {
 const row=page.getByRole('group',{name:new RegExp(marker)}).last();
 const data=await state();
 const claim=data.snapshots.merchant.records.items.find(item=>item.description===marker);
 assert.ok(claim, 'Merchant has saved '+marker);
 const assertUnposted=async()=>{
   const current=await state();
   assert.equal(balance(current.snapshots[actor],currency),'0.0000');
   assert.equal(balance(current.snapshots.merchant,currency),'0.0000');
   assert.equal(current.movements.filter(m=>m.source_claim_id===claim.id).length,0);
 };
 await assertUnposted();
 assert.equal(await row.count(),0,'Debt hidden before relationship acceptance');
 await approvals(page,true);
 await decideFirst(page);
 await approvals(page);
 await row.waitFor();
 await assertUnposted();
 await decideFirst(page);
 await eventually(async()=>{
   const current=await state();
   assert.equal(balance(current.snapshots[actor],currency),amount);
   assert.equal(balance(current.snapshots.merchant,currency),amount);
   assert.equal(current.movements.filter(m=>m.source_claim_id===claim.id).length,1);
 });
}
function balance(snapshot,currency){const value=snapshot.currencies.find(r=>r.currency===currency).balance;return value==='0'?'0.0000':value;}
try {
 const merchant=await open('merchant'),customer=await open('linked');
 let data;
 if(process.env.FINANCIAL_UI_SCENARIO!=='queues'){
 await approvals(customer);
 const seen=customer.getByRole('group',{name:/UI-LINKED-ORIGINAL/}).last().waitFor().then(()=>performance.now());
 seen.catch(()=>{});
 await debt(merchant,'عميل مرتبط','100.0001','YER','UI-LINKED-ORIGINAL');
 const seenAt=await seen;
 report.ui_delivery_ms.push({action:'merchant debt to customer approval screen',ms:Math.max(0,seenAt-commits.get('UI-LINKED-ORIGINAL'))});
 data=await state();assert.equal(balance(data.snapshots.linked,'YER'),'0.0000');
 check('A merchant debt appears automatically in the independent customer UI and remains outside approved balances');
 await decideFirst(customer);
 await eventually(async()=>{const data=await state();assert.equal(balance(data.snapshots.merchant,'YER'),'100.0001');assert.equal(balance(data.snapshots.linked,'YER'),'100.0001');});
 await eventually(async()=>assert.match(await merchant.locator('body').ariaSnapshot(),/الريال اليمني: 100\.0001/));
 check('Customer approval posts one canonical debt and updates the merchant currency card without manual refresh');
 const pending=await open('pending');await approvals(pending);
 await debt(merchant,'عميل بانتظار الارتباط','50.0002','SAR','UI-PENDING-LINK');
 await approveLinkedDebt(pending,'pending','UI-PENDING-LINK','SAR','50.0002');
 check('Pending customer sees the debt after accepting the link and posts it only by a separate debt approval');
 await debt(merchant,'عميل ينضم لاحقًا','77.0003','USD','UI-BEFORE-SIGNUP');
 data=await state();assert.ok(data.snapshots.merchant.records.items.some(r=>r.description==='UI-BEFORE-SIGNUP'&&r.pending_reason==='registration'));
 await fetch(base+'/qa/verify-late');
 const late=await open('late');await approvals(late);
 await approveLinkedDebt(late,'late','UI-BEFORE-SIGNUP','USD','77.0003');
 check('An unregistered contact keeps its debt, receives it after verified joining, and approves the relationship and debt without loss or duplicate posting');
 await debt(merchant,'عميل مرتبط','12.0004','USD','UI-REJECTED');
 await customer.getByRole('group',{name:/UI-REJECTED/}).last().waitFor();
 await decideFirst(customer,false);
 await eventually(async()=>{const data=await state();assert.ok(data.snapshots.linked.records.items.some(r=>r.description==='UI-REJECTED'&&r.status==='rejected'));assert.equal(balance(data.snapshots.linked,'USD'),'0.0000');});
 check('Rejection removes the approval item, preserves its rejected history and has no balance effect');
 await home(customer);await customer.getByRole('button',{name:'التجار',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'دخول المتجر',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'معاينة كشف الحساب',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'تسجيل دفعة',exact:true}).dispatchEvent('click');
 let dialog=customer.getByRole('alertdialog');
 let input=dialog.getByRole('textbox',{name:'المبلغ',exact:true});
 await input.click({force:true});await customer.waitForTimeout(100);await input.pressSequentially('20',{delay:25});await input.press('Tab');
 await dialog.getByRole('button',{name:'إرسال الطلب',exact:true}).dispatchEvent('click');
 await dialog.waitFor({state:'hidden'});
 await approvals(merchant);await decideFirst(merchant);
 await eventually(async()=>{const d=await state();assert.equal(balance(d.snapshots.linked,'YER'),'80.0001');assert.equal(balance(d.snapshots.merchant,'YER'),'80.0001');assert.equal(balance(d.snapshots.merchant,'SAR'),'50.0002');assert.equal(balance(d.snapshots.merchant,'USD'),'77.0003');});
 check('The customer sends a cash payment without optional evidence, merchant approval updates both balances, and currencies stay independent');
 await home(merchant);
 const offlineRoute='**/v1/**';
 await merchant.route(offlineRoute,route=>route.abort('internetdisconnected'));
 await debt(merchant,'عميل مرتبط','9.0005','YER','UI-OFFLINE-LOST-ACK');
 data=await state();assert.ok(!data.snapshots.linked.records.items.some(r=>r.description==='UI-OFFLINE-LOST-ACK'));
 await merchant.reload();await merchant.getByText('أرصدة المتجر').waitFor({timeout:45000});
 await fetch(base+'/qa/drop-next');
 await merchant.unroute(offlineRoute);
 await eventually(async()=>{const d=await state();assert.equal(d.snapshots.linked.records.items.filter(r=>r.description==='UI-OFFLINE-LOST-ACK').length,1);},25000);
 await approvals(customer);await customer.getByRole('group',{name:/UI-OFFLINE-LOST-ACK/}).last().waitFor();await decideFirst(customer);
 await eventually(async()=>{const d=await state();assert.equal(balance(d.snapshots.linked,'YER'),'89.0006');assert.equal(balance(d.snapshots.merchant,'YER'),'89.0006');assert.equal(d.movements.filter(r=>r.customer_id===d.actors.linked.id&&r.type==='debt').length,2);});
 check('Offline debt survives browser reload, reconnects automatically, and a lost committed response retries without duplicate posting');
 await home(customer);await customer.getByRole('button',{name:'التجار',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'دخول المتجر',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'معاينة كشف الحساب',exact:true}).dispatchEvent('click');
 await customer.getByRole('button',{name:'تسجيل دفعة',exact:true}).dispatchEvent('click');
 await customer.route(offlineRoute,route=>route.abort('internetdisconnected'));
 dialog=customer.getByRole('alertdialog');input=dialog.getByRole('textbox',{name:'المبلغ',exact:true});
 await input.click({force:true});await customer.waitForTimeout(100);await input.pressSequentially('10.0001',{delay:25});await input.press('Tab');
 await dialog.getByRole('button',{name:'إرسال الطلب',exact:true}).dispatchEvent('click');await dialog.waitFor({state:'hidden'});
 await customer.reload();await customer.getByText(/^ملخص الحسابات/).waitFor({timeout:45000});
 await customer.unroute(offlineRoute);
 await eventually(async()=>{const d=await state();assert.equal(d.snapshots.merchant.queue_counts.needs_action,'1');},25000);
 await approvals(merchant);await decideFirst(merchant);
 await eventually(async()=>{const d=await state();assert.equal(balance(d.snapshots.linked,'YER'),'79.0005');assert.equal(balance(d.snapshots.merchant,'YER'),'79.0005');});
 check('The customer cash payment is durable offline across reload, uploads automatically and changes both balances only after merchant approval');
 await home(merchant);await merchant.route(offlineRoute,route=>route.abort('internetdisconnected'));
 await merchant.getByRole('button',{name:'إضافة سريعة',exact:true}).dispatchEvent('click');
 await merchant.getByRole('button',{name:'تسجيل عميل جديد',exact:true}).dispatchEvent('click');
 dialog=merchant.getByRole('alertdialog');
 const localContactName='عميل محلي جديد', localContactPhone='739881005';
 async function fillContactField(label,value){
  // The named accessibility textbox is the Flutter editor. Move focus
  // directly instead of Tab traversal followed by a pointer click, which
  // can blur or replace the editor while the input connection changes.
  const editor=dialog.getByRole('textbox',{name:label,exact:true});
  await editor.focus();
  await eventually(async()=>assert.equal(await editor.evaluate(input=>input.getRootNode().activeElement===input),true,'The intended contact field was not focused'),5000);
  await merchant.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
  await editor.fill(value);
  assert.equal(await editor.inputValue(),value,'The offline contact field did not receive the full fixture value');
 }
 await fillContactField('اسم العميل',localContactName);
 await fillContactField('رقم الجوال',localContactPhone.slice(1));
 const saveContact=dialog.getByRole('button',{name:'حفظ العميل',exact:true});
 await saveContact.dispatchEvent('click');
 await dialog.getByText('أدخل رقم جوال يمني أو رقمًا بالمفتاح الدولي.').waitFor();
 await fillContactField('رقم الجوال',localContactPhone);
 await saveContact.dispatchEvent('click');
 await dialog.waitFor({state:'hidden'});
 const marker='UI-OFFLINE-NEW-CONTACT';
 await debt(merchant,localContactName,'3.0007','USD',marker);
 const beforeSync=await state();
 assert.equal(beforeSync.snapshots.merchant.contacts.items.filter(c=>c.name===localContactName).length,0);
 assert.equal(beforeSync.snapshots.merchant.records.items.filter(r=>r.description===marker).length,0);
 await merchant.unroute(offlineRoute);
 await eventually(async()=>{
  const {snapshots}=await state(), snapshot=snapshots.merchant;
  const matchingContacts=snapshot.contacts.items.filter(c=>c.name===localContactName);
  const matchingRecords=snapshot.records.items.filter(r=>r.description===marker);
  assert.equal(matchingContacts.length,1,'One server contact must exist after reconnecting');
  assert.equal(matchingContacts[0].phone,'+967'+localContactPhone);
  assert.equal(matchingRecords.length,1,'One pending debt must exist after reconnecting');
  const [record]=matchingRecords;
  assert.equal(record.contact_id,matchingContacts[0].contact_id);
  assert.equal(record.status,'pending');
  assert.equal(record.pending_reason,'registration');
  assert.equal(record.amount,'3.0007');
  assert.equal(record.currency,'USD');
  assert.equal(balance(snapshot,'USD'),balance(beforeSync.snapshots.merchant,'USD'));
 },25000);
 check('The merchant creates an unregistered contact and its debt offline; ordered sync remaps them to exactly one server contact and pending debt');

 }
 await fetch(base+'/qa/seed-queue');
 await home(customer);
 await eventually(async()=>assert.match(await customer.locator('body').ariaSnapshot(),/تحتاج إلى مراجعتك[^\n]*60/));
 let aria=await customer.locator('body').ariaSnapshot();
 assert.equal((aria.match(/دين • 1\.0001 USD/g)??[]).length,0);
 await approvals(customer);
 const queueIds=new Set();
 async function collectQueueUntil(done){
  for(let i=0;i<100;i++){
   const visible=await customer.locator('body').ariaSnapshot();
   for(const id of visible.match(/PAGE-[0-9]+/g)??[])queueIds.add(id);
   if(await done())return;
   await customer.mouse.move(220,700);await customer.mouse.wheel(0,550);await customer.waitForTimeout(100);
  }
  throw new Error('Could not reach the end of the approvals page');
 }
 const more=customer.getByRole('button',{name:'تحميل المزيد',exact:true});
 await collectQueueUntil(()=>more.isVisible());assert.ok(queueIds.size>=40);
 assert.equal(queueResponses.filter(r=>r.actor==='linked').at(-1).data.items.length,50);
 writeFileSync(output+'/queue-first-page-aria.txt',await customer.locator('body').ariaSnapshot());
 await more.dispatchEvent('click');
 await collectQueueUntil(()=>customer.getByRole('group',{name:/PAGE-000/}).last().isVisible());
 assert.ok(queueIds.has('PAGE-000'));
 assert.equal(queueResponses.filter(r=>r.actor==='linked').at(-1).data.items.length,10);
 check('Home displays a single review card with the exact count; dedicated approvals load fifty then the remaining page');
 const requester=await open('requester');
 await requester.getByRole('button',{name:'اكتشف',exact:true}).dispatchEvent('click');
 await requester.getByRole('button',{name:'عرض تفاصيل المتجر',exact:true}).dispatchEvent('click');
 await requester.getByRole('button',{name:'طلب ارتباط مالي',exact:true}).waitFor();
 data=await state();assert.equal(data.snapshots.requester.contacts.items.length,0);
 await requester.getByRole('button',{name:'طلب ارتباط مالي',exact:true}).dispatchEvent('click');
 await requester.getByRole('alertdialog').getByRole('button',{name:'إرسال الطلب',exact:true}).dispatchEvent('click');
 await eventually(async()=>{const d=await state();assert.equal(d.snapshots.requester.contacts.items[0].relationship_status,'pending');assert.ok(d.snapshots.merchant.contacts.items.some(r=>r.customer_id===d.actors.requester.id));});
 await approvals(merchant,true);await decideFirst(merchant);
 await eventually(async()=>{const d=await state();assert.equal(d.snapshots.requester.contacts.items[0].relationship_status,'approved');assert.equal(balance(d.snapshots.requester,'YER'),'0.0000');});
 check('Browsing creates no financial relationship; the customer explicit request appears pending and only merchant acceptance links the accounts');
 assert.deepEqual(errors,[]);
 writeFileSync(output+'/customer-merchants-aria.txt',await customer.locator('body').ariaSnapshot());
 await merchant.screenshot({path:output+'/merchant-cycle.png'});await customer.screenshot({path:output+'/customer-cycle.png'});
 report.status='passed';report.errors=errors;
 writeFileSync(output+'/browser-results.json',JSON.stringify(report,null,2));
 console.log('UI financial cycle completed');
}catch(error){
 report.status='failed';report.failure=error.message;report.errors=errors;
 for(const [actor,page] of Object.entries(pages)){await page.screenshot({path:output+'/failure-'+actor+'.png'}).catch(()=>{});writeFileSync(output+'/failure-'+actor+'-aria.txt',await page.locator('body').ariaSnapshot().catch(()=>''));}
 writeFileSync(output+'/browser-results.json',JSON.stringify(report,null,2));throw error;
}finally{await browser.close();}
