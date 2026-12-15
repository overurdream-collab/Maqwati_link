import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';
import { createApi } from '../src/http.mjs';
import { ApiError } from '../src/validation.mjs';

test('Studio selects one binary clip and honors visibility before serving', async () => {
  const seen=[];
  const payload=Buffer.from('synthetic-single-clip');
  const rows=[
    {id:'one', kind:'video', mime:'video/mp4', data_base64:payload.toString('base64')},
    {id:'two', kind:'video', mime:'video/mp4', data_base64:Buffer.alloc(5000, 7).toString('base64')},
    {id:'image', kind:'image', mime:'image/png', data_base64:'AAAA'},
  ];
  let hidden=false;
  const detail=(mode)=>(actor, merchant, options) => {
    seen.push([mode, actor.id, merchant, options?.videoId]);
    if (merchant !== 'shop' || (mode==='linked' && actor.id!=='linked')) {
      throw new ApiError(404,'not_found','Not found');
    }
    return { media: rows.filter((r)=>!hidden || r.id!=='one') };
  };
  const store={storefront:{publicDetail:detail('public'), customer:detail('linked')}};
  const server=createApi({store, verify(auth) {
    if (!auth) throw new ApiError(401,'unauthorized','Authentication required');
    const id=auth.slice(7);
    return {id,role:id==='merchant'?'merchant':'customer'};
  }});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const origin='http://127.0.0.1:'+server.address().port+'/v1/customer/';
  const publicPath='stores/shop/videos/one';
  const linkedPath='merchants/shop/storefront/videos/one';
  async function request(path, role='linked', extra={}) {
    const headers=role?{authorization:'Bearer '+role,...extra}:extra;
    const res=await fetch(origin+path,{headers});
    return { status:res.status, headers:res.headers, data:Buffer.from(await res.arrayBuffer()) };
  }
  try {
    const full=await request(publicPath);
    assert.equal(full.status,200);
    assert.equal(full.headers.get('content-type'),'video/mp4');
    assert.equal(full.headers.get('cache-control'),'private, no-store');
    assert.deepEqual(full.data,payload);
    assert.deepEqual(seen[0],['public','linked','shop','one']);
    assert.deepEqual((await request(linkedPath)).data,payload);
    assert.deepEqual(seen[1],['linked','linked','shop','one']);
    assert.equal((await request(linkedPath,'unlinked')).status,404);
    assert.equal((await request(publicPath,null)).status,401);
    assert.equal((await request(publicPath,'merchant')).status,403);
    assert.equal((await request('stores/other/videos/one')).status,404);
    assert.equal((await request('stores/shop/videos/image')).status,404);
    assert.equal((await request('stores/shop/videos/missing')).status,404);
    for (const [range, start, end] of [['bytes=2-5',2,5],['bytes=7-',7,payload.length-1],
        ['bytes=-4',payload.length-4,payload.length-1],['bytes=9-999',9,payload.length-1]]) {
      const part=await request(publicPath,'linked',{range});
      assert.equal(part.status,206);
      assert.equal(part.headers.get('content-range'),'bytes '+start+'-'+end+'/'+payload.length);
      assert.deepEqual(part.data,payload.subarray(start,end+1));
    }
    for (const range of ['bytes=99-','bytes=-0','bytes=5-2','bytes=1-2,4-5']) {
      const invalid=await request(publicPath,'linked',{range});
      assert.equal(invalid.status,416);
      assert.equal(invalid.data.length,0);
      assert.equal(invalid.headers.get('content-range'),'bytes */'+payload.length);
    }
    assert.deepEqual((await request(publicPath,'linked',{range:'bytes=0-3','if-range':'"old"'})).data,payload);
    assert.equal((await request('stores/shop?videos=metadata')).status,200);
    rows.push({...rows[0]});
    assert.equal((await request(publicPath)).status,404);
    rows.pop();
    hidden=true;
    assert.equal((await request(publicPath)).status,404);
    assert.equal((await request(linkedPath)).status,404);
  } finally {
    await new Promise(resolve=>server.close(resolve));
  }
});
