import test from 'node:test';
import assert from 'node:assert/strict';
import { describeOutage, incidentGuidance } from '../src/monitoring/incident-guidance.mjs';
import { incidentMessage } from '../src/monitoring/telegram.mjs';

test('the outage report distinguishes observation, impact, and safe next step',()=>{
  const text=describeOutage({reason:'تعذر الاتصال',recovery:false});
  assert.match(text,/المؤكد: فشل الفحص الخارجي 3 مرات/);
  assert.match(text,/الأثر: تسجيل الدخول والمزامنة قد يتعطلان/);
  assert.match(text,/الانطفاء غير مؤكد/);
  assert.match(text,/الآن: جرّب «فحص الوصول» من هاتف بوابة الرسائل/);
  assert.match(text,/لا تعِد تسجيل دين أو سداد/);
  assert.match(describeOutage({recovery:true}),/نجح الفحص الخارجي مرتين/);
});
test('finance alert uses an approved action without exposing raw routes or payloads',()=>{
  const id='01234567-0123-4123-8123-0123456789ab';
  const row={kind:'sync_failed',service:'flutter',route:'/v1/test-secret',
    release:'PRIVATE',description:'PRIVATE ACCOUNT',id,occurrences:2};
  const result=incidentMessage(row);
  for (const required of ['المؤكد:', 'الأثر:', 'الآن:', id, 'قبل تسجيل دين أو تسديد جديد'])
    assert.ok(result.includes(required));
  assert.doesNotMatch(result,/test-secret|PRIVATE/);
  assert.equal(incidentGuidance({kind:'__proto__',service:'constructor'}).service,'خدمة التطبيق');
});
