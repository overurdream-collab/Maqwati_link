import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { test } from 'node:test';
import { createApi } from '../src/http.mjs';
import { ApiError } from '../src/validation.mjs';
import { streamMerchantStudioVideo } from '../src/identity_studio_video.mjs';

const media=Buffer.from('0123456789');
const path='/v1/merchant/storefront/videos/clip';
const bearer=(id)=>({authorization:'Bearer '+id});
async function local(server, run){
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  try {await run('http://127.0.0.1:'+server.address().port);}
  finally {await new Promise((resolve,reject)=>server.close(err=>err?reject(err):resolve()));}
}
test('merchant range route only reads owned selected video',async()=>{
  const store={storefront:{merchantVideo(actor,id){
    if(actor.id!=='owner'||id!=='clip')throw new ApiError(404,'not_found','Unavailable');
    return {id,kind:'video',mime:'video/mp4',data_base64:media.toString('base64')};
  }}};
  const api=createApi({store,verify(auth){
    if(!auth)throw new ApiError(401,'unauthorized','Authentication required');
    const id=auth.slice(7);
    return {id,role:id==='customer'?'customer':'merchant'};
  }});
  await local(api,async origin=>{
    const get=(headers)=>fetch(origin+path,{headers});
    let r=await get(bearer('owner'));
    assert.equal(r.status,200);
    assert.equal(await r.text(),media.toString());
    r=await get({...bearer('owner'),range:'bytes=1-3'});
    assert.equal(r.status,206);
    assert.equal(r.headers.get('content-range'),'bytes 1-3/10');
    assert.equal(await r.text(),'123');
    r=await get({...bearer('owner'),range:'bytes=30-'});
    assert.equal(r.status,416);
    assert.equal(r.headers.get('content-range'),'bytes */10');
    for(const [headers,status] of [[undefined,401],[bearer('other'),404],[bearer('customer'),403]]){
      r=await get(headers);assert.equal(r.status,status);await r.body.cancel();
    }
  });
});
test('identity streams first range bytes before upstream completes',async()=>{
  let finish;
  const proxy=createServer(async(req,res)=>{
    try{
      await streamMerchantStudioVideo({
        req,res,account:{role:'merchant'},financeBaseUrl:'http://private.test',
        fetchImpl:async(url,options)=>{
          assert.equal(url.pathname,path);
          assert.equal(options.headers.range,'bytes=2-5');
          assert.equal(options.headers.authorization,'Bearer owner');
          assert.equal(options.redirect,'error');
          return new Response(new ReadableStream({start(controller){
            controller.enqueue(Buffer.from('23'));
            finish=()=>{controller.enqueue(Buffer.from('45'));controller.close();};
          }}),{status:206,headers:{'content-type':'video/mp4','content-length':'4','content-range':'bytes 2-5/10'}});
        },
      });
    }catch(e){res.writeHead(e.status??500);res.end();}
  });
  await local(proxy,async origin=>{
    const response=await fetch(origin+path,{headers:{...bearer('owner'),range:'bytes=2-5'},signal:AbortSignal.timeout(2000)});
    assert.equal(response.status,206);
    assert.equal(response.headers.get('cache-control'),'private, no-store');
    const reader=response.body.getReader();
    assert.equal(Buffer.from((await reader.read()).value).toString(),'23');
    finish();
    assert.equal(Buffer.from((await reader.read()).value).toString(),'45');
    assert.equal((await reader.read()).done,true);
  });
});
