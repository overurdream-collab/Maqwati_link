import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { analyze } from './agent.mjs';

const dayMs = 86_400_000;
const rateDimensions = { journey: 'معدل التعثر', search: 'نسبة البحث بلا نتيجة', studio: 'نسبة إكمال المشاهدة' };
const thresholds = { journey: 15, search: 25, studio: 45 };
const tests = {
  journey: ['إزالة خطوة معطلة أو تحسين رسالتها بعد فحصها في بيئة اختبار.', 'خفض نسبة من واجهوا التعثر دون زيادة إعادة المحاولة.'],
  search: ['تحسين تغطية نتائج الفئة والمرادفات في نسخة اختبار.', 'خفض نسبة الباحثين بلا نتيجة دون تراجع فتح صفحة المتجر.'],
  studio: ['مقارنة نسخة مختصرة من المحتوى بالنسخة المعتادة على عينة اختبار.', 'رفع إكمال المشاهدة دون زيادة استهلاك البيانات.'],
};
export function compareWeeks(current, previous) {
  const now = analyze(current), then = analyze(previous);
  if (Date.parse(now.week) - Date.parse(then.week) !== 7 * dayMs) {
    throw new Error('Expected adjacent closed weeks in newest-first order.');
  }
  const changes = [], priorities = [];
  for (const dimension of Object.keys(rateDimensions)) {
    for (const row of now.sections[dimension]) {
      const before = then.sections[dimension].find(v => v.label === row.label);
      if (row.people < 100 || !before || before.people < 100
          || row.percentage === null || before.percentage === null) continue;
      const delta = row.percentage - before.percentage;
      if (Math.abs(delta) < 5) continue;
      const worsened = dimension === 'studio' ? delta < 0 : delta > 0;
      changes.push({ dimension, label: row.label, from: before.percentage, to: row.percentage, delta, worsened });
      const elevated = dimension === 'studio' ? row.percentage <= thresholds[dimension]
                                              : row.percentage >= thresholds[dimension];
      if (worsened && elevated) priorities.push({ dimension, label: row.label, priority: dimension === 'journey' ? 1 : 2,
        impact: Math.round(row.people * Math.abs(delta) / 100), test: tests[dimension][0], metric: tests[dimension][1] });
    }
  }
  priorities.sort((a,b) => a.priority - b.priority || b.impact - a.impact || a.label.localeCompare(b.label,'ar'));
  const candidate = now.sections.governorate[0];
  const stableRegion = candidate?.people >= 100 && then.sections.governorate[0]?.label === candidate.label
    && then.sections.governorate[0].people >= 100 ? candidate.label : null;
  return { now: now.week, then: then.week, changes, priorities: priorities.slice(0,3), stableRegion };
}

export function renderWeekly(current, previous) {
  const out = compareWeeks(current, previous);
  const lines = ['# مقوتي | تقرير قرار أسبوعيّ', '', '**نموذج بأرقام اصطناعية، لا يصلح كقرار عن العملاء.**',
    `أسبوع ${out.now} مقابل ${out.then}؛ تاريخ الأسبوع بتوقيت اليمن.`,
    'تُقارن المؤشرات عند ١٠٠ مستخدم فأكثر لكل فئة في الأسبوعين، وبعد بوابة الحجب، وبفرق ٥ نقاط مئوية على الأقل. الفرق إشارة أولية، وليس إثباتًا سببيًا أو اختبار دلالة.',
    '', '## ماذا تغيّر؟'];
  for (const x of out.changes) lines.push(`- ${x.label} (${rateDimensions[x.dimension]}): ${x.from}٪ ← ${x.to}٪؛ ${Math.abs(x.delta)} نقاط مئوية ${x.delta > 0 ? 'ارتفاعًا' : 'انخفاضًا'}.`);
  if (!out.changes.length) lines.push('- لا تغيّر قابل للعرض وفق الشروط الحالية.');
  lines.push('', '## ما نجربه أولًا؟');
  for (const [index,x] of out.priorities.entries()) lines.push(`${index + 1}. **${x.label}:** ${x.test} معيار النجاح: ${x.metric}`);
  if (!out.priorities.length) lines.push('- لا توصية تنفيذية من هذه المقارنة وحدها.');
  if (out.stableRegion) lines.push('', `**فرصة تسويقية عامة:** تكرّر تصدّر «${out.stableRegion}» في الأسبوعين؛ اختبر رسالة عامة، وقِس فتح «استكشف» ثم فتح صفحة متجر. لا قوائم أشخاص ولا إرسال أو إنفاق تلقائي.`);
  lines.push('');
  return lines.join('\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const load = path => {
      const raw = readFileSync(path);
      if (raw.length > 32768) throw new Error('File too large');
      return JSON.parse(raw.toString('utf8'));
    };
    process.stdout.write(renderWeekly(load(process.argv[2]),load(process.argv[3])));
  } catch {
    console.error('تعذّر إعداد المقارنة: يلزم ملفان اصطناعيان لأسبوعين متتاليين، الأحدث أولًا.');
    process.exitCode = 1;
  }
}
