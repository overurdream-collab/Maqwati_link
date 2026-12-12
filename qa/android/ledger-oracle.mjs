// Read-only assertion against the isolated fixture; never writes the ledger.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const data=JSON.parse(readFileSync(0,'utf8'));
const phase=process.argv[2];
const expected={
  initial:['0.0000',0],
  debtPending:['0.0000',0],
  debtPosted:['100.0001',1],
  paymentPending:['100.0001',1],
  final:['80.0001',2],
}[phase];
assert.ok(expected);
const [yer,count]=expected;
const out={phase,balances:{},postings:count};
function canonical(x) {
  assert.match(String(x), /^-?\d+(?:\.\d{1,4})?$/);
  const [whole,fraction='']=String(x).split('.');
  return whole+'.'+fraction.padEnd(4,'0');
}
for(const role of ['merchant','linked']){
  const snapshot=data.snapshots[role];
  const map=Object.fromEntries(snapshot.currencies.map(r=>[r.currency,canonical(r.balance)]));
  assert.deepEqual(map,{YER:yer,SAR:'0.0000',USD:'0.0000'});
  out.balances[role]=map;
}
assert.equal(data.movements.length,count);
for (const m of data.movements) {
  assert.equal(m.merchant_id,data.actors.merchant.id);
  assert.equal(m.customer_id,data.actors.linked.id);
  assert.equal(m.currency,'YER');
}
if(count>=1) assert.deepEqual(data.movements.filter(x=>x.type==='debt').map(x=>canonical(x.amount)),['100.0001']);
if(count===2) assert.deepEqual(data.movements.filter(x=>x.type==='payment').map(x=>canonical(x.amount)),['20.0000']);
if(phase==='debtPending') {
  assert.ok(data.snapshots.linked.records.items.some(x=>x.description==='ANDROIDQADEBT'&&x.status==='pending'));
}
if(phase==='paymentPending') {
  assert.ok(data.snapshots.merchant.records.items.some(x=>x.type==='payment'&&x.status==='pending'));
}
console.log(JSON.stringify(out,null,2));