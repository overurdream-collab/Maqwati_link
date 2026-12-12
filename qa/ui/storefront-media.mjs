// Actual linked storefront presentation, not the global Studio feed.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {mkdirSync,writeFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {chromium} from '../admin/node_modules/playwright/index.mjs';

const sharp=createRequire(new URL('../../server/package.json',import.meta.url))('sharp');
const origin=process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(origin).hostname,'127.0.0.1');
const title='صورة متجر اصطناعية للتحقق';
const sessions=Object.fromEntries(await Promise.all(['merchant','linked','foreign'].map(async role=>{
  const response=await fetch(origin+'/qa/session?actor='+role);
  assert.ok(response.ok);
  return [role,await response.json()];
})));
async function req(role,path,body){
  return fetch(origin+path,{
    method:body?'POST':'GET',
    headers:{authorization:'Bearer '+sessions[role].token,
      ...(body?{'content-type':'application/json','idempotency-key':randomUUID()}:{})},
    ...(body?{body:JSON.stringify(body)}:{}),
  });
}
const pixels=await sharp({create:{width:180,height:120,channels:3,background:{r:255,g:0,b:253}}}).png().toBuffer();
const media={id:'qa-synthetic-pixel-marker',kind:'image',mime:'image/png',caption:title,data_base64:pixels.toString('base64')};
const save=await req('merchant','/v1/merchant/storefront',{store_name:'متجر الاختبار',is_open:true,media:[media]});
assert.ok(save.ok,'merchant can publish one image in the isolated fixture');
const detail='/v1/customer/merchants/'+sessions.merchant.id+'/storefront';
const denied=await req('foreign',detail);
assert.equal(denied.status,404);
assert.doesNotMatch(await denied.text(),/qa-synthetic-pixel-marker/);
const linked=await req('linked',detail);
assert.ok(linked.ok);
assert.equal((await linked.json()).media[0].id,media.id);

const browser=await chromium.launch({
  executablePath:process.env.CHROMIUM_PATH??'/usr/bin/chromium',
  args:['--no-sandbox','--disable-dev-shm-usage'],
});
const output='.audit/ui-review';mkdirSync(output,{recursive:true});
try{
  const page=await browser.newPage({viewport:{width:390,height:880},deviceScaleFactor:1,hasTouch:true});
  page.setDefaultTimeout(20000);
  await page.goto(origin+'/?actor=linked');
  await page.getByRole('button',{name:'التجار',exact:true}).dispatchEvent('click');
  const storefrontResponse=page.waitForResponse(r=>new URL(r.url()).pathname===detail);
  await page.getByRole('button',{name:'دخول المتجر',exact:true}).dispatchEvent('click');
  assert.ok((await storefrontResponse).ok(),'web app receives real scoped storefront response');
  let count=0, snapshot='', captions=0, ready=false;
  for(let attempt=0;attempt<24;attempt++){
    snapshot=await page.locator('body').ariaSnapshot();
    const screenshot=await page.screenshot({path:output+'/linked-mobile-storefront.png'});
    const raw=await sharp(screenshot).removeAlpha().raw().toBuffer();
    count=0;
    for(let i=0;i+2<raw.length;i+=3) if(raw[i]>240&&raw[i+1]<18&&raw[i+2]>235)count++;
    captions=snapshot.split(title).length-1;
    if(captions===1&&count>=1500){ready=true;break;}
    if(attempt>3){
      await page.mouse.move(175,640);
      await page.mouse.wheel(0,attempt<15?160:-100);
    }
    await page.waitForTimeout(230);
  }
  if(!ready) {
    writeFileSync(output+'/storefront-failure-aria.txt',snapshot.replace(/\\+?[0-9]{8,16}/g,'[redacted]'));
  }
  assert.ok(ready,`rendered image pixels=${count}, title occurrences=${captions}`);
  console.log(`PASS linked customer storefront shows actual image pixels (${count}) and one caption at viewport 390; unauthorized account denied by linked storefront endpoint`);
}finally{await browser.close();}
