import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import sharp from 'sharp';
import { Pool } from 'pg';
import { ApiError } from '../src/validation.mjs';
import { AdminService } from '../src/admin/service.mjs';
import { createAdminHandler } from '../src/admin/http.mjs';
import { createAdminAuth, hashAdminPassword } from '../src/admin/auth.mjs';
import { createApi } from '../src/http.mjs';
import { createIdentityFinanceReadProxy } from '../src/identity_fin08_read_proxy.mjs';
import { normalizeHomeBannerUpdate } from '../src/home_banners.mjs';

const png = (await sharp({create:{width:10,height:10,channels:3,background:'#003399'}}).png().toBuffer()).toString('base64');
const update = (items=[], patch={}) => ({
  version:0, reason:'اختبار نشر', use_builtins:false, items, ...patch,
});
const banner = (audience='all', patch={}) => ({
  audience,label:'إعلان اختبار',mime:'image/png',data_base64:png,...patch,
});
test('platform banners accept approved raster and known built-ins only', async () => {
  assert.equal((await normalizeHomeBannerUpdate(update([banner()]))).items[0].mime,'image/png');
  for (const item of [
    banner('all',{mime:'image/svg+xml'}),
    banner('all',{data_base64:Buffer.from('<svg/>').toString('base64')}),
    banner('all',{mime:'image/jpeg'}),
    banner('invalid'), banner('all',{label:'  '}),
    {audience:'all',label:'إعلان',asset_id:'../../outside.jpg'},
  ]) await assert.rejects(()=>normalizeHomeBannerUpdate(update([item])),{status:400});
  const enlarged=Buffer.from(png,'base64');
  enlarged.writeUInt32BE(40000,16);
  await assert.rejects(()=>normalizeHomeBannerUpdate(update([
    banner('all',{data_base64:enlarged.toString('base64')})
  ])),{status:400});
});

test('unified HTTPS ingress forwards only the exact banner GET to Identity', async () => {
  const config = await readFile(new URL('../../deploy/fin25/Caddyfile', import.meta.url), 'utf8');
  const reads = config.match(/@financeRead\s*\{([^}]*)\}/)?.[1] ?? '';
  assert.match(reads, /^\s*method GET\s*$/m);
  assert.match(reads, /(?:^|\s)\/v1\/home\/banners(?=\s|$)/);
  assert.match(config, /handle @financeRead\s*\{\s*reverse_proxy identity:8090\s*\}/);
  assert.equal(config.match(/\/v1\/home\/banners/g)?.length, 1);
  assert.doesNotMatch(config, /\/admin\/api\/home-banners/);
});

const dbUrl=process.env.FIN08_TEST_DATABASE_URL;
test('real PostgreSQL and HTTP: admin publishes distinct audiences, participant read proxy and concurrency protect changes',
  {skip:!dbUrl}, async () => {
  const schema='home_banners_'+randomBytes(7).toString('hex');
  const adminRoot=new Pool({connectionString:dbUrl});
  await adminRoot.query('CREATE SCHEMA '+schema);
  const pool=new Pool({connectionString:dbUrl,options:'-c search_path='+schema});
  const servers=[];
  async function serve(server) {
    servers.push(server);
    await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
    return 'http://127.0.0.1:'+server.address().port;
  }
  try {
    await pool.query('CREATE TABLE admin_audit_events (id uuid, actor text, action text, entity_id text, before_value jsonb, after_value jsonb, reason text)');
    await pool.query(await readFile(new URL('../sql/023_home_banners.sql',import.meta.url),'utf8'));
    const adminService=new AdminService({finance:pool,identity:pool});
    const adminServer=createServer();
    const origin=await serve(adminServer);
    const password=randomBytes(24).toString('base64url');
    const passwordHash=hashAdminPassword(password);
    const auth=createAdminAuth({accounts:[
      {username:'operator',passwordHash,role:'system_admin'},
      {username:'support',passwordHash,role:'customer_support'},
    ]});
    adminServer.on('request',createAdminHandler({service:adminService,auth,origin}));
    const adminPath='/admin/api/home-banners';
    assert.equal((await fetch(origin+adminPath)).status,401);
    const post=(path,body,headers={})=>fetch(origin+path,{
      method:'POST',headers:{origin,'content-type':'application/json',...headers},
      body:JSON.stringify(body),
    });
    async function login(username) {
      const response=await post('/admin/api/login',{username,password});
      assert.equal(response.status,200);
      return {cookie:response.headers.get('set-cookie').split(';')[0],
        'x-admin-csrf':(await response.json()).csrf};
    }
    const operator=await login('operator'), support=await login('support');
    assert.equal((await fetch(origin+adminPath,{headers:support})).status,403);
    assert.equal((await post(adminPath,update(),support)).status,403);
    assert.equal((await post(adminPath,update(),{cookie:operator.cookie})).status,403);
    assert.equal((await post(adminPath,update(),{...operator,origin:'https://example.invalid'})).status,403);
    assert.equal((await post(adminPath,update([banner('all',{mime:'image/svg+xml'})]),operator)).status,400);
    const financeOrigin=await serve(createApi({
      store:{pool},
      verify(raw) {
        const role=raw?.split(' ')[1];
        if(!['merchant','customer','identity_service'].includes(role))
          throw new ApiError(401,'auth','No session');
        return {id:'test',role};
      },
    }));
    const proxy=createIdentityFinanceReadProxy({fetchImpl:fetch,financeBaseUrl:financeOrigin});
    const feed=(role,query='')=>proxy({
      method:'GET',url:'/v1/home/banners'+query,
      account:{id:'test',role},authorization:'Bearer '+role,
    });
    const blank=await feed('merchant');
    assert.equal(blank.use_builtins,true);
    assert.equal((await fetch(financeOrigin+'/v1/home/banners')).status,401);
    await assert.rejects(feed('identity_service'),{status:403});
    const content=update([
      banner('customer',{label:'خاصة للعميل'}),
      {label:'للواجهتين',asset_id:'welcome-blue',audience:'all'},
      banner('merchant',{label:'خاصة للتاجر'}),
    ]);
    const responses=await Promise.all([post(adminPath,content,operator),post(adminPath,content,operator)]);
    assert.deepEqual(responses.map(r=>r.status).sort(),[200,409]);
    const merchant=await feed('merchant');
    assert.deepEqual(merchant.items.map(x=>x.label),['للواجهتين','خاصة للتاجر']);
    assert.deepEqual((await feed('customer')).items.map(x=>x.label),['خاصة للعميل','للواجهتين']);
    assert.ok(merchant.items.every(x=>!Object.hasOwn(x,'audience')));
    assert.deepEqual(await feed('merchant','?version=1'),{version:1,unchanged:true});
    assert.equal((await post(adminPath,update([],{version:1}),operator)).status,200);
    assert.deepEqual(await feed('customer'),{version:2,use_builtins:false,items:[]});
    assert.equal((await post(adminPath,update([],{version:2,use_builtins:true}),operator)).status,200);
    const audit=await pool.query('SELECT action, after_value FROM admin_audit_events ORDER BY (after_value->>\'version\')::int');
    assert.equal(audit.rowCount,3);
    const item=audit.rows[0].after_value.items[0];
    assert.ok(item.sha256);
    assert.ok(!Object.hasOwn(item,'data_base64'));
    assert.equal(audit.rows[0].action,'home_banners.published');
  } finally {
    await Promise.all(servers.map(server=>new Promise(resolve=>server.close(resolve))));
    await pool.end();
    await adminRoot.query('DROP SCHEMA '+schema+' CASCADE');
    await adminRoot.end();
  }
});
