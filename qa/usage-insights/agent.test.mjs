import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { analyze, render } from './agent.mjs';
const input = () => JSON.parse(readFileSync(new URL('./example.json',import.meta.url)));
test('ranks search, content, actions and province; generates actionable hypotheses', () => {
  const out = analyze(input());
  assert.equal(out.sections.search[0].label,'الأقرب');
  assert.equal(out.sections.search[0].percentage,36);
  assert.equal(out.sections.studio[0].label,'العروض');
  assert.equal(out.sections.surface[0].label,'استكشف');
  assert.equal(out.sections.governorate[0].label,'أمانة العاصمة');
  assert.equal(out.hypotheses.length,3);
});
test('suppresses rare buckets and both directions of a rare outcome', () => {
  const data = input();
  data.buckets[0].outcome_people = 19;
  data.buckets[1].outcome_people = 120;
  data.buckets.push({dimension:'surface',category:'store',people:20});
  const out = analyze(data);
  assert(!render(data).includes('الجوف'));
  assert(out.sections.search.every(r => r.percentage === null));
  assert.equal(out.sections.surface.at(-1).people,20);
  assert(!out.hypotheses.some(x => x.includes('تحسين البحث')));
});
test('rejects private fields, free text and real inputs', () => {
  const data = input();
  assert.throws(() => analyze({...data,source:'production'}));
  assert.throws(() => analyze({...data,coordinates:[1,2]}));
  data.buckets[0].phone = 'PRIVATE-SENTINEL';
  assert.throws(() => analyze(data), {message:'Invalid or unsupported synthetic aggregate.'});
  delete data.buckets[0].phone;
  data.buckets[0].category = 'PRIVATE-SENTINEL';
  assert.throws(() => analyze(data));
});
test('rejects duplicate categories, impossible counts and overlapping date selector', () => {
  const data = input();
  assert.throws(() => analyze({...data,week_start:'2026-12-08'}));
  assert.throws(() => analyze({...data,buckets:[...data.buckets,data.buckets[0]]}));
  data.buckets[0].outcome_people = 161;
  assert.throws(() => analyze(data));
});
test('empty weeks do not invent findings', () => {
  const data = {...input(),buckets:[]};
  assert.deepEqual(analyze(data).hypotheses,[]);
  assert.match(render(data),/لا بيانات كافية/);
});

test('CLI output matches the example and errors do not echo the input', async () => {
  const { spawnSync } = await import('node:child_process');
  const cli = new URL('./agent.mjs',import.meta.url).pathname;
  const sample = new URL('./example.json',import.meta.url).pathname;
  const ok = spawnSync(process.execPath,[cli,sample],{encoding:'utf8'});
  assert.equal(ok.status,0);
  assert.equal(ok.stdout,readFileSync(new URL('./EXAMPLE_AR.md',import.meta.url),'utf8'));
  const bad = spawnSync(process.execPath,[cli,'PRIVATE-SENTINEL'],{encoding:'utf8'});
  assert.equal(bad.status,1);
  assert.equal(bad.stdout,'');
  assert(!bad.stderr.includes('PRIVATE-SENTINEL'));
});
