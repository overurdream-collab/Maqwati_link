import { randomUUID } from 'node:crypto';
import { ApiError, uuid } from './validation.mjs';
export const engagementInvalid = (message) =>
  new ApiError(422, 'invalid_engagement', message);
export const engagementConflict = (message) =>
  new ApiError(409, 'engagement_conflict', message);
export function engagementText(value, min = 1, max = 500) {
  if (
    typeof value !== 'string' ||
    value.trim().length < min ||
    value.trim().length > max ||
    /[\u0000-\u0008\u000b\u000c\u000e-\u001f]/u.test(value)
  )
    throw engagementInvalid('تحقق من النصوص المطلوبة وأطوالها.');
  return value.trim();
}
export function audience(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value))
    throw engagementInvalid('حدد الجمهور المستهدف.');
  const roles = value.roles,
    tiers = value.tiers ?? [],
    region = value.region ? engagementText(value.region, 1, 160) : null,
    activity = value.activity ? engagementText(value.activity, 1, 160) : null;
  if (
    !Array.isArray(roles) ||
    !roles.length ||
    roles.some((v) => !['merchant', 'customer'].includes(v)) ||
    !Array.isArray(tiers) ||
    tiers.some((v) => !['basic', 'silver', 'gold'].includes(v))
  )
    throw engagementInvalid('فئة استهداف غير صالحة.');
  return {
    roles: [...new Set(roles)].sort(),
    tiers: [...new Set(tiers)].sort(),
    region,
    activity,
  };
}
export function questions(values) {
  if (!Array.isArray(values) || !values.length || values.length > 80)
    throw engagementInvalid('يتطلب الاستبيان من سؤال واحد إلى 80 سؤالًا.');
  const ids = new Set();
  return values.map((q, i) => {
    const id = q.id ? uuid(q.id, 'question_id') : randomUUID();
    if (ids.has(id)) throw engagementInvalid('معرف سؤال مكرر.');
    ids.add(id);
    if (
      ![
        'single',
        'multiple',
        'rating',
        'short_text',
        'long_text',
        'yes_no',
        'scale',
      ].includes(q.type) ||
      typeof q.required !== 'boolean'
    )
      throw engagementInvalid('نوع السؤال أو الإلزام غير صالح.');
    const label = engagementText(q.label, 1, 500),
      options = [];
    if (['single', 'multiple'].includes(q.type)) {
      if (
        !Array.isArray(q.options) ||
        q.options.length < 2 ||
        q.options.length > 30
      )
        throw engagementInvalid(
          'السؤال الاختياري يحتاج من خيارين إلى 30 خيارًا.',
        );
      for (const [position, o] of q.options.entries()) {
        const optionId = o.id ? uuid(o.id, 'option_id') : randomUUID();
        if (ids.has(optionId)) throw engagementInvalid('معرف خيار مكرر.');
        ids.add(optionId);
        options.push({
          id: optionId,
          position: position + 1,
          label: engagementText(o.label, 1, 200),
        });
      }
    }
    const min =
        q.type === 'rating' ? 1 : q.type === 'scale' ? q.min_value : null,
      max = q.type === 'rating' ? 5 : q.type === 'scale' ? q.max_value : null;
    if (
      q.type === 'scale' &&
      (!Number.isInteger(min) ||
        !Number.isInteger(max) ||
        min < 0 ||
        max > 100 ||
        min >= max)
    )
      throw engagementInvalid('حدد نطاق المقياس بين 0 و100.');
    const maxChoices =
      q.type === 'multiple' ? (q.max_choices ?? options.length) : null;
    if (
      maxChoices !== null &&
      (!Number.isInteger(maxChoices) ||
        maxChoices < 1 ||
        maxChoices > options.length)
    )
      throw engagementInvalid('عدد الاختيارات غير صالح.');
    return {
      id,
      position: i + 1,
      label,
      type: q.type,
      required: q.required,
      min_value: min,
      max_value: max,
      max_choices: maxChoices,
      options,
    };
  });
}
export function answers(values, definition, { final = false } = {}) {
  if (
    !values ||
    typeof values !== 'object' ||
    Array.isArray(values) ||
    Object.keys(values).some((id) => !definition.some((q) => q.id === id))
  )
    throw engagementInvalid('إجابات غير صالحة لهذا الإصدار.');
  const normalized = {};
  for (const q of definition) {
    let value = values[q.id];
    const empty =
      value === undefined ||
      value === null ||
      value === '' ||
      (Array.isArray(value) && !value.length);
    if (empty) {
      if (final && q.required)
        throw engagementInvalid('أكمل جميع الأسئلة الإجبارية.');
      continue;
    }
    if (['short_text', 'long_text'].includes(q.type))
      value = engagementText(value, 1, q.type === 'short_text' ? 500 : 8000);
    else if (q.type === 'yes_no') {
      if (typeof value !== 'boolean')
        throw engagementInvalid('اختر نعم أو لا.');
    } else if (['rating', 'scale'].includes(q.type)) {
      if (
        !Number.isInteger(value) ||
        value < q.min_value ||
        value > q.max_value
      )
        throw engagementInvalid('التقييم خارج نطاق السؤال.');
    } else if (q.type === 'single') {
      if (typeof value !== 'string' || !q.options.some((o) => o.id === value))
        throw engagementInvalid('اختر إجابة متاحة.');
    } else {
      if (
        !Array.isArray(value) ||
        new Set(value).size !== value.length ||
        value.length > q.max_choices ||
        value.some((id) => !q.options.some((o) => o.id === id))
      )
        throw engagementInvalid('الاختيارات المتعددة غير صالحة.');
      value = [...value].sort();
    }
    normalized[q.id] = value;
  }
  return normalized;
}
export function csvCell(value) {
  let text = String(value ?? '');
  if (/^[=+\-@]/.test(text.replace(/^[\s\p{Cf}]+/u, ''))) text = "'" + text;
  return '"' + text.replaceAll('"', '""') + '"';
}
