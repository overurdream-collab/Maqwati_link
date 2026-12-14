import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compareWeeks, renderWeekly } from './weekly.mjs';
const file = p => new URL(p,import.meta.url);
const load = p => JSON.parse(readFileSync(file(p),'utf8'));
const recent = () => load('./week-new.synthetic.json');
const previous = () => load('./week-old.synthetic.json');

test('prioritizes playback friction and ranks measured search and media changes', () => {
  const r = compareWeeks(recent(),previous());
  assert.deepEqual(r.changes.map(x => x.delta),[17,17,-17]);
  assert.deepEqual(r.priorities.map(x=>x.dimension),['journey','studio','search']);
  assert.equal(r.stableRegion,'أمانة العاصمة');
  assert(r.priorities.every(x => x.test && x.metric));
});

test('will not compare undersized or suppressed cohorts', () => {
  const a=recent(),b=previous();
  a.buckets.find(x=>x.dimension==='journey').outcome_people=19;
  b.buckets.find(x=>x.category==='nearby').people=99;
  assert.deepEqual(compareWeeks(a,b).changes.map(x=>x.dimension),['studio']);
});

test('does not suggest campaigns on a region that topped one week only', () => {
  const b=previous();
  b.buckets.find(x=>x.category==='aden').people=250;
  assert.equal(compareWeeks(recent(),b).stableRegion,null);
});

test('rejects reused, reversed and nonadjacent weeks and real input', () => {
  assert.throws(()=>compareWeeks(recent(),recent()));
  assert.throws(()=>compareWeeks(previous(),recent()));
  assert.throws(()=>compareWeeks(recent(),{...previous(),week_start:'2026-11-23'}));
  assert.throws(()=>compareWeeks({...recent(),source:'production'},previous()));
});

test('clear weeks yield no invented recommendations and CLI exactly matches the sample', () => {
  assert.deepEqual(compareWeeks({...recent(),buckets:[]},previous()).priorities,[]);
  assert.match(renderWeekly({...recent(),buckets:[]},previous()),/لا توصية تنفيذية/);
  const result=spawnSync(process.execPath, ['./weekly.mjs','week-new.synthetic.json','week-old.synthetic.json'],
    {cwd: file('./'),encoding:'utf8'});
  assert.equal(result.status,0);
  assert.equal(result.stdout,readFileSync(file('./WEEKLY_EXAMPLE_AR.md'),'utf8'));
});
