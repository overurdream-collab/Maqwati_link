import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {generateKeyPairSync, randomUUID, randomInt, sign} from 'node:crypto';
import {Pool} from 'pg';
import {createApi} from '../src/http.mjs';
import {createVerifier} from '../src/auth.mjs';
import {Fin08Store} from '../src/store.mjs';

const url = process.env.FIN08_TEST_DATABASE_URL;
test('release: invitation → hidden debt → consent → debt/payment postings → both notification histories',
  {skip: !url}, async () => {
    const pool = new Pool({connectionString: url});
    const store = new Fin08Store(pool, {cursorSecret: randomUUID() + randomUUID()});
    const {publicKey, privateKey} = generateKeyPairSync('rsa', {modulusLength: 2048});
    const issuer = 'synthetic-release-acceptance';
    const audience = 'fin08';
    const actors = {m: 'merchant', c: 'customer', s: 'identity_service'};
    const mint = role => {
      const iat = Math.floor(Date.now() / 1000);
      const payload = [
        {alg:'RS256', typ:'JWT'},
        {role, iat, exp: iat+300, iss: issuer, aud: audience, sub: randomUUID()},
      ].map(x => Buffer.from(JSON.stringify(x)).toString('base64url')).join('.');
      return payload + '.' + sign('RSA-SHA256', Buffer.from(payload), privateKey).toString('base64url');
    };
    const tokens = Object.fromEntries(Object.entries(actors).map(([k,v]) => [k, mint(v)]));
    const verify = createVerifier({publicKey, issuer, audience});
    const merchantId = verify('Bearer ' + tokens.m).id;
    const customerId = verify('Bearer ' + tokens.c).id;
    const server = createApi({store, verify});
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const origin = 'http://127.0.0.1:' + server.address().port;
    const request = async (who, path, body, expected=200, key) => {
      const response = await fetch(origin+path, {
        method: body === undefined ? 'GET' : 'POST',
        headers: {Authorization:'Bearer '+tokens[who], ...(body === undefined ? {} : {'Content-Type':'application/json'}),
          ...(key ? {'Idempotency-Key':key} : {})},
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      const payload = await response.json();
      assert.equal(response.status, expected, who+' '+path+' '+JSON.stringify(payload));
      return payload;
    };
    const snapshot = who => request(who,'/v1/financial/snapshot?home_sections=1');
    const inbox = async who => (await request(who,'/v1/notifications/inbox?limit=100')).items;
    const changes = (who,cursor) => request(who, '/v1/financial/changes?wait=0&after='+encodeURIComponent(cursor));
    const notices = xs => xs.filter(x => x.title === 'تحديث حركة مالية');
    const latest = async who => new Set(notices(await inbox(who)).map(x => x.id));
    const balance = async expected => {
      for (const who of ['m','c']) {
        const data = await snapshot(who);
        assert.deepEqual(Object.fromEntries(data.currencies.map(x=>[x.currency,x.balance === '0' ? '0.0000' : x.balance])),
          {YER:expected, SAR:'0.0000', USD:'0.0000'});
      }
    };
    try {
      const phone = '+96773'+String(randomInt(10_000_000)).padStart(7,'0');
      await request('s','/v1/internal/merchant-profiles',{merchant_id:merchantId,verified_display_name:'تاجر قبول اصطناعي'});
      await request('s','/v1/internal/verified-phones',{customer_id:customerId, phone, proof_reference: randomUUID()});
      const before = (await snapshot('c')).change_cursor;
      const {id:contactId} = await request('m','/v1/merchant/contacts',{name:'عميل قبول اصطناعي',phone},201);
      const {relationship_id:rel} = await request('m','/v1/merchant/relationship-requests',{contact_id:contactId},201);
      const debt = await request('m','/v1/merchant/claims',{
        contact_id:contactId, type:'debt', amount:'100.0001', currency:'YER',
      },201,randomUUID());
      const pre = await changes('c',before);
      const preInbox = await inbox('c');
      assert.equal(preInbox.filter(x=>x.id==='relationship:'+rel+':pending').length,1);
      assert.equal(notices(preInbox).length,0);
      assert.ok(!pre.items.some(x=>x.id===debt.id));
      assert.ok(!pre.events.some(x=>x.entity_id===debt.id));
      await balance('0.0000');

      const approved = await request('c','/v1/financial/relationships/'+rel+'/decision',{decision:'accept'});
      assert.equal(approved.newly_posted_movements,0);
      const afterLink = await changes('c',pre.change_cursor);
      const revealed = afterLink.items.filter(x=>x.id===debt.id);
      assert.equal(revealed.length,1);
      assert.equal(revealed[0].status,'pending');
      assert.equal(revealed[0].movement_id,null);
      assert.equal(notices(await inbox('c')).length,1);
      await balance('0.0000');

      await request('c','/v1/customer/previous-claims/'+debt.id+'/decision',{decision:'accept'});
      await balance('100.0001');

      const basePath='/v1/relationships/'+rel+'/operations';
      const paymentKey=randomUUID(), paymentBody={type:'payment',amount:'20.0000',currency:'YER'};
      const beforePayment=(await snapshot('m')).change_cursor;
      const prior=await latest('m');
      const payment=await request('c',basePath,paymentBody,201,paymentKey);
      assert.equal(payment.status,'pending');
      assert.equal(payment.ledger_posted,false);
      assert.equal((await request('c',basePath,paymentBody,200,paymentKey)).operation_id,payment.operation_id);
      const paymentDelta=await changes('m',beforePayment);
      assert.equal(paymentDelta.items.filter(x=>x.id===payment.operation_id && x.status==='pending').length,1);
      assert.equal([...(await latest('m'))].filter(x=>!prior.has(x)).length,1);
      await balance('100.0001');

      const beforeDecision=(await snapshot('c')).change_cursor;
      const customerPrior=await latest('c');
      const decisionPath=basePath+'/'+payment.operation_id+'/decision';
      const posted=await request('m',decisionPath,{decision:'accept'});
      assert.equal(posted.ledger_posted,true);
      assert.equal((await request('m',decisionPath,{decision:'accept'})).ledger_posted,false);
      const approvedDelta=await changes('c',beforeDecision);
      assert.equal(approvedDelta.items.filter(x=>x.id===payment.operation_id && x.status==='approved').length,1);
      assert.equal([...(await latest('c'))].filter(x=>!customerPrior.has(x)).length,1);
      assert.deepEqual((await changes('c',approvedDelta.change_cursor)).events,[]);
      await balance('80.0001');

      const receipts=await pool.query(`SELECT
        count(*) FILTER (WHERE source_claim_id=$1)::int AS debts,
        count(*) FILTER (WHERE source_operation_id=$2)::int AS payments
        FROM financial_movements WHERE source_claim_id=$1 OR source_operation_id=$2`,
        [debt.id,payment.operation_id]);
      assert.deepEqual(receipts.rows,[{debts:1,payments:1}]);
      const receiptKey=randomUUID();
      const receiptBody={type:'payment',amount:'5.0000',currency:'YER'};
      const receipt=await request('m',basePath,receiptBody,201,receiptKey);
      assert.equal(receipt.status,'approved');
      assert.equal(receipt.ledger_posted,true);
      assert.equal((await request('m',basePath,receiptBody,200,receiptKey)).operation_id,receipt.operation_id);
      await request('c',basePath+'/'+receipt.operation_id+'/decision',{decision:'accept'},409);
      const receiptCount=await pool.query('SELECT count(*)::int AS n FROM financial_movements WHERE source_operation_id=$1',[receipt.operation_id]);
      assert.equal(receiptCount.rows[0].n,1);
      await balance('75.0001');
      console.log('PASS merchant receipt 5.0000 posts at creation once; no customer action; both balances 75.0001 YER');
      console.log('PASS inviter → pending privacy → approved link with zero postings → debt 100.0001 → pending/replayed payment 20.0000 → both balances 80.0001 YER; SAR/USD 0; exactly two postings; inbox and delta verified');
    } finally {
      server.closeAllConnections();
      await new Promise(resolve=>server.close(resolve));
      await store.financialCycle.close();
      await pool.end();
    }
  });
