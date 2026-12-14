import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { createApi } from '../../server/src/http.mjs';
import { ApiError } from '../../server/src/validation.mjs';

// One decodable test clip reused under 10,000 distinct synthetic records.
// Real FIN08 HTTP projection; an in-memory storefront adapter, not PostgreSQL.
const bytes = readFileSync(process.argv[2]);
assert.ok(bytes.length > 100 && bytes.length < 800_000);
const data = bytes.toString('base64');
const shops = 1000, perShop = 10, fanout = 20;
const store = {
  storefront: { async publicDetail(_actor, key) {
    const id = Number(key);
    assert.ok(Number.isInteger(id) && id >= 0 && id < shops);
    return { store_name: 'Synthetic store '+key, media: Array.from({length:perShop},(_,j)=>({
      id: `video-${id}-${j}`, caption: `Synthetic clip ${id}-${j}`,mime:'video/mp4',
      kind:'video',data_base64:data })) };
  } }
};
const server = createApi({store,verify(auth){
  if(auth!=='Bearer studio-fixture') throw new ApiError(401,'unauthorized','Authentication required');
  return {id:'synthetic',role:'customer'};
}});
server.listen(0,'127.0.0.1');
await once(server,'listening');
const base=`http://127.0.0.1:${server.address().port}/v1/customer/stores/`;
const headers={authorization:'Bearer studio-fixture'};
const ids=new Set();
let size=0, samples=[];
try {
  assert.equal((await fetch(base+'0?videos=metadata')).status,401);
  for(let offset=0;offset<shops;offset+=fanout){
    await Promise.all(Array.from({length:fanout},async (_,idx)=>{
      const t=performance.now();
      const r=await fetch(base+(offset+idx)+'?videos=metadata',{headers});
      assert.equal(r.status,200);
      const raw=await r.text();
      samples.push(performance.now()-t);
      size+=Buffer.byteLength(raw);
      const rows=JSON.parse(raw).media;
      assert.equal(rows.length,perShop);
      for(const video of rows){
        assert.equal(video.download_deferred,true);
        assert.ok(!('data_base64' in video));
        assert.ok(!ids.has(video.id));
        ids.add(video.id);
      }
    }));
  }
  assert.equal(ids.size,10_000);
  const full=await fetch(base+'0',{headers});
  const fullRaw=await full.text();
  const clips=JSON.parse(fullRaw).media;
  assert.equal(clips.length,perShop);
  for(const row of clips) assert.deepEqual(Buffer.from(row.data_base64,'base64'),bytes);
  samples.sort((a,b)=>a-b);
  console.log(JSON.stringify({distinctVideos:ids.size,metadataRequests:shops,
    peakRequestedConcurrency:fanout,metadataResponseBodyBytes:size,
    videoPayloadBytesInMetadata:0,fixtureMp4Bytes:bytes.length,
    legacySingleStoreResponseBytes:Buffer.byteLength(fullRaw),legacySingleStoreVideos:clips.length,
    localMetadataP95Ms:Number(samples[Math.ceil(samples.length*.95)-1].toFixed(2))},null,2));
} finally {
  server.closeAllConnections();
  await new Promise(r=>server.close(r));
}
