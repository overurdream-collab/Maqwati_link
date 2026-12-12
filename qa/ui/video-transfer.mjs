import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {chromium} from '../admin/node_modules/playwright/index.mjs';
const origin=process.env.FINANCIAL_UI_ORIGIN;
assert.equal(new URL(origin).hostname,'127.0.0.1');
const session=async actor=>(await fetch(origin+'/qa/session?actor='+actor)).json();
const merchant=await session('merchant'),customer=await session('linked'),other=await session('foreign');
const caption='فيديو اصطناعي لمسار النقل';
const bytes=Buffer.alloc(2_000_000, 0x71);
const media={id:'qa-video',kind:'video',mime:'video/mp4',caption,data_base64:bytes.toString('base64')};
const bearer=x=>({authorization:'Bearer '+x.token});
const saved=await fetch(origin+'/v1/merchant/storefront',{method:'POST',headers:{...bearer(merchant),'content-type':'application/json','idempotency-key':randomUUID()},body:JSON.stringify({store_name:'متجر الاختبار',is_open:true,media:[media]})});
assert.ok(saved.ok);
const detail='/v1/customer/merchants/'+merchant.id+'/storefront';
const exact=async(path,identity)=>{
  const response=await fetch(origin+path,{headers:bearer(identity)});
  return {status:response.status,body:await response.text()};
};
const full=await exact(detail,customer);
const reduced=await exact(detail+'?videos=metadata',customer);
assert.equal(full.status,200);assert.equal(reduced.status,200);
assert.equal(JSON.parse(full.body).media[0].data_base64,media.data_base64);
assert.deepEqual(JSON.parse(reduced.body).media,[{id:'qa-video',kind:'video',mime:'video/mp4',caption,download_deferred:true}]);
assert.ok(Buffer.byteLength(full.body)-Buffer.byteLength(reduced.body)>2_600_000);
assert.equal((await exact(detail+'?videos=metadata',other)).status,404);
assert.equal((await exact(detail+'?videos=metadata&videos=metadata',customer)).status,422);
assert.equal(JSON.parse((await exact('/v1/merchant/storefront',merchant)).body).media[0].data_base64,media.data_base64);
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH??'/usr/bin/chromium',args:['--no-sandbox','--disable-dev-shm-usage']});
try {
  const page=await browser.newPage({viewport:{width:390,height:880},hasTouch:true});
  page.setDefaultTimeout(25000);
  await page.goto(origin+'/?actor=linked');
  await page.getByRole('button',{name:'التجار',exact:true}).dispatchEvent('click');
  const received=page.waitForResponse(r=>new URL(r.url()).pathname===detail);
  await page.getByRole('button',{name:'دخول المتجر',exact:true}).dispatchEvent('click');
  const response=await received;
  assert.equal(new URL(response.url()).searchParams.get('videos'),'metadata');
  assert.ok(response.ok());
  assert.equal((await response.json()).media[0].download_deferred,true);
  let visible=false;
  for(let attempt=0;attempt<20;attempt++){
    if((await page.locator('body').ariaSnapshot()).includes(caption)){visible=true;break;}
    if(attempt>3){await page.mouse.move(155,650);await page.mouse.wheel(0,180);}
    await page.waitForTimeout(230);
  }
  assert.ok(visible,'deferred video still renders its caption in the actual mobile-width storefront');
  console.log('PASS mobile viewport video opens with metadata only; legacy='+Buffer.byteLength(full.body)+' bytes, metadata='+Buffer.byteLength(reduced.body)+' bytes; access unchanged');
}finally{await browser.close();}
