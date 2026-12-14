import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const minimum = 20;
const dimensions = Object.freeze({
  search: { store: 'متجر', nearby: 'الأقرب', open: 'مفتوح الآن', other: 'أخرى' },
  studio: { offer: 'العروض', product: 'المنتجات', promo: 'المحتوى الترويجي' },
  surface: { explore: 'استكشف', studio: 'الاستوديو', store: 'المتجر', bookings: 'الحجوزات' },
  journey: { sign_in: 'الدخول', studio_start: 'بدء تشغيل الفيديو', open_store: 'فتح صفحة المتجر' },
  governorate: { capital: 'أمانة العاصمة', sanaa: 'صنعاء', aden: 'عدن', taiz: 'تعز',
    ibb: 'إب', hodeidah: 'الحديدة', hadramout: 'حضرموت', jawf: 'الجوف', other: 'أخرى' }
});
const titles = { search: 'ماذا يبحثون؟', studio: 'ماذا يشاهدون؟', surface: 'أين يتفاعلون؟',
  governorate: 'أين يتركز الاستخدام؟', journey: 'أين تتعثر الرحلة؟' };
function hasKeys(obj, keys) {
  return obj !== null && typeof obj === 'object' && !Array.isArray(obj)
    && Object.keys(obj).length === keys.length && keys.every(key => Object.hasOwn(obj, key));
}
function check(ok) {
  if (!ok) throw new Error('Invalid or unsupported synthetic aggregate.');
}
function monday(string) {
  if (typeof string !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(string)) return false;
  const d = new Date(string);
  return Number.isFinite(+d) && d.toISOString().slice(0, 10) === string && d.getUTCDay() === 1;
}
export function analyze(input) {
  check(hasKeys(input, ['source','week_start','buckets']) && input.source === 'synthetic'
    && monday(input.week_start) && Array.isArray(input.buckets) && input.buckets.length <= 30);
  const sections = Object.fromEntries(Object.keys(dimensions).map(key => [key, []]));
  const seen = new Set();
  for (const row of input.buckets) {
    check(row && Object.hasOwn(dimensions, row.dimension)
      && Object.hasOwn(dimensions[row.dimension], row.category));
    const split = ['search','studio','journey'].includes(row.dimension);
    check(hasKeys(row, ['dimension','category','people', ...(split ? ['outcome_people'] : [])])
      && Number.isSafeInteger(row.people) && row.people >= 0
      && (!split || (Number.isSafeInteger(row.outcome_people)
        && row.outcome_people >= 0 && row.outcome_people <= row.people)));
    const id = row.dimension + ':' + row.category;
    check(!seen.has(id));
    seen.add(id);
    if (row.people < minimum) continue;
    const percentage = split && row.outcome_people >= minimum && row.people - row.outcome_people >= minimum
      ? Math.round(100 * (row.outcome_people / row.people)) : null;
    sections[row.dimension].push({label: dimensions[row.dimension][row.category],
      people: row.people, percentage });
  }
  for (const rows of Object.values(sections)) rows.sort((a,b) => b.people - a.people || a.label.localeCompare(b.label,'ar'));
  const hypotheses = [];
  const gap = sections.search.filter(r => r.percentage !== null && r.percentage >= 25)
    .sort((a,b) => b.percentage - a.percentage)[0];
  if (gap) hypotheses.push(`تحسين البحث «${gap.label}»: راجع التغطية والأسماء والمرادفات، ثم قِس نسبة من واجهوا بحثًا بلا نتائج.`);
  const content = sections.studio[0];
  if (content) hypotheses.push(`الاستوديو «${content.label}»: جرّب محتوى إضافيًا وقارن نسبة إكمال المشاهدة، لا عدد مرات فتح الصفحة وحده.`);
  const region = sections.governorate[0];
  if (region) hypotheses.push(`التسويق في «${region.label}»: اختبر رسالة عامة للمنطقة عبر القنوات المعتمدة دون قوائم مستخدمين أو استهداف فردي.`);
  return { week: input.week_start, sections, hypotheses };
}

export function render(input) {
  const report = analyze(input);
  const lines = ['# تقرير وكيل تحليل مقوتي', '', '**بيانات اصطناعية للتجربة؛ ليست نتيجة عن العملاء.**',
    `أسبوع يبدأ ${report.week}؛ الموقع محافظة اختيارية فقط.`, ''];
  for (const [key, rows] of Object.entries(report.sections)) {
    if (key === 'journey' && !rows.length) continue;
    lines.push(`## ${titles[key]}`);
    const rate = key === 'search' ? 'واجهوا بحثًا بلا نتيجة' : key === 'journey' ? 'واجهوا تعثرًا' : 'أكملوا مشاهدة مؤهلة';
    for (const row of rows) lines.push(`- ${row.label}: ${row.people} مستخدمًا مميزًا`
      + (row.percentage === null ? '' : `؛ ${row.percentage}٪ ${rate}`));
    if (!rows.length) lines.push('لا توجد فئة قابلة للعرض.');
    lines.push('');
  }
  lines.push('## فرضيات للاختبار، لا إجراءات آلية',
    ...(report.hypotheses.length ? report.hypotheses.map(x => '- ' + x) : ['- لا بيانات كافية للتوصية.']),
    '', 'قد يتكرر الشخص بين الفئات؛ لا تُجمع الأعداد. لا يُعرض المقياس الفرعي إذا كان أحد طرفيه أقل من ٢٠.', '');
  return lines.join('\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const raw = readFileSync(process.argv[2]);
    check(raw.length <= 32_768);
    process.stdout.write(render(JSON.parse(raw.toString('utf8'))));
  } catch {
    console.error('تعذّر التحليل: يلزم ملف مجمّع اصطناعي مطابق للمواصفات.');
    process.exitCode = 1;
  }
}
