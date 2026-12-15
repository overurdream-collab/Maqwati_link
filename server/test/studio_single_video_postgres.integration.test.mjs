import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { test } from 'node:test';
import { Pool } from 'pg';
import { createApi } from '../src/http.mjs';
import { Fin08Store } from '../src/store.mjs';
import { ApiError } from '../src/validation.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
test('single clip HTTP and ranges through migrated PostgreSQL', { skip: !url }, async () => {
  const pool = new Pool({ connectionString:url });
  const store = new Fin08Store(pool, { cursorSecret:'studio-read-test-fixture-key-not-production' });
  const tag = randomUUID();
  const merchant = {id:'m-'+tag,role:'merchant'};
  const customer = {id:'c-'+tag,role:'customer'};
  const identity = {id:'test-issuer',role:'identity_service'};
  const publicPath = '/v1/customer/stores/'+merchant.id+'/videos/one';
  const linkedPath = '/v1/customer/merchants/'+merchant.id+'/storefront/videos/one';
  const payload = Buffer.from('sample-first-clip');
  const item = (id,bytes) => ({id,kind:'video',mime:'video/mp4',data_base64:bytes.toString('base64')});
  let server;
  try {
    await store.onboardMerchant(identity,{merchant_id:merchant.id,verified_display_name:'Synthetic'});
    const phone = '+9677'+String(BigInt('0x'+tag.replaceAll('-','').slice(0,12)) % 100000000n).padStart(8,'0');
    const contact = await store.createContact(merchant,{name:'Synthetic',phone});
    await store.verifyPhone(identity,{customer_id:customer.id,phone,proof_reference:tag});
    const pending = await store.requestRelationship(merchant,{contact_id:contact.id});
    await store.storefront.save(merchant,{store_name:'Synthetic',media:[item('one',payload),item('two',Buffer.alloc(512000,3))]});
    server = createApi({store,verify(auth) {
      if (auth !== 'Bearer synthetic') throw new ApiError(401,'unauthorized','Authentication required');
      return customer;
    }});
    server.listen(0,'127.0.0.1');
    await once(server,'listening');
    async function request(path, headers={}) {
      const response = await fetch('http://127.0.0.1:'+server.address().port+path, {
        headers:{authorization:'Bearer synthetic',...headers},
      });
      return {status:response.status, headers:response.headers, data:Buffer.from(await response.arrayBuffer())};
    }
    assert.equal((await request(linkedPath)).status,404);
    assert.deepEqual((await request(publicPath)).data,payload);
    await store.decideRelationship(customer,pending.relationship_id,{decision:'accept'});
    assert.deepEqual((await request(linkedPath)).data,payload);
    const ranged = await request(linkedPath,{range:'bytes=1-3'});
    assert.equal(ranged.status,206);
    assert.equal(ranged.headers.get('content-range'),'bytes 1-3/'+payload.length);
    assert.deepEqual(ranged.data,payload.subarray(1,4));

    await pool.query('INSERT INTO admin_media_moderation (merchant_id,item_key,hidden,reason) VALUES ($1,$2,true,$3)',[merchant.id,'media:one','synthetic']);
    assert.equal((await request(publicPath)).status,404);
    assert.equal((await request(linkedPath)).status,404);
    assert.equal((await request(publicPath.replace(/one$/,'two'))).data.length,512000);
    await pool.query('INSERT INTO admin_store_moderation (merchant_id,hidden,reason) VALUES ($1,true,$2)',[merchant.id,'synthetic']);
    assert.equal((await request(publicPath.replace(/one$/,'two'))).status,404);
    assert.equal((await request(linkedPath.replace(/one$/,'two'))).status,404);
    const {rows} = await pool.query('SELECT count(*)::int AS n FROM financial_movements WHERE merchant_id=$1',[merchant.id]);
    assert.equal(rows[0].n,0);
  } finally {
    if (server?.listening) await new Promise(resolve=>server.close(resolve));
    await pool.end();
  }
});
