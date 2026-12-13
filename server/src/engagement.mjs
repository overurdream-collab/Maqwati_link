import {
  randomUUID,
  createHmac,
  createHash,
  timingSafeEqual,
} from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { ApiError, uuid } from './validation.mjs';
import { subscriptionAudit } from './subscriptions.mjs';
import {
  engagementInvalid as invalid,
  engagementConflict as conflict,
  engagementText as text,
  audience as normalizeAudience,
  questions as normalizeQuestions,
  answers as normalizeAnswers,
  csvCell,
} from './engagement_validation.mjs';
import { engagementImage } from './engagement_media.mjs';
const missing = () =>
  new ApiError(
    404,
    'not_found',
    'المشاركة غير موجودة أو غير متاحة لهذا الحساب.',
  );
const participant = (actor) => {
  if (!actor || !['merchant', 'customer'].includes(actor.role))
    throw new ApiError(403, 'forbidden', 'حساب تاجر أو عميل موثق مطلوب.');
};
const SURVEY_COLUMNS =
  'id,series_id,edition,title,description,audience,anonymous,allow_edit,starts_at,ends_at,status,locked_at,version,created_at,updated_at';
const TICKET_COLUMNS =
  'id,subject,account_type,anonymous,kind,title,description,category,status,assigned_to,version,created_at,updated_at';
const PUBLIC_TICKET_COLUMNS = TICKET_COLUMNS.replace(
  'assigned_to,',
  '',
).replace(
  'version,created_at,updated_at',
  'public_version AS version,created_at,public_updated_at AS updated_at',
);
function page(params) {
  const offset = Number(params?.get('offset') ?? 0);
  if (!Number.isSafeInteger(offset) || offset < 0 || offset > 100000)
    throw invalid('صفحة غير صالحة.');
  return offset;
}
const digest = (value) =>
  createHash('sha256').update(JSON.stringify(value)).digest('hex');
const AUIDENCE_SQL = `FROM subscription_account_profiles p
 LEFT JOIN engagement_segments seg ON seg.subject=p.subject AND seg.account_type=p.account_type
 LEFT JOIN merchant_storefronts st ON st.merchant_id=p.subject AND p.account_type='merchant'
 LEFT JOIN merchant_subscriptions ms ON ms.merchant_id=p.subject AND p.account_type='merchant'
 LEFT JOIN account_subscriptions cs ON cs.subject=p.subject AND cs.account_type=p.account_type
 LEFT JOIN LATERAL (SELECT ep.plan_snapshot FROM effective_subscription_periods ep WHERE ep.subject=p.subject AND ep.account_type=p.account_type AND ep.starts_at<=now() AND ep.ends_at>now() ORDER BY ep.starts_at DESC,ep.created_at DESC LIMIT 1) period ON true
 WHERE p.account_type=ANY($1::text[])
 AND (cardinality($2::text[])=0 OR CASE WHEN p.account_type='merchant' THEN CASE WHEN ms.status='active' AND ms.ends_at>now() THEN COALESCE(period.plan_snapshot,ms.plan_snapshot)->>'tier' END ELSE CASE WHEN cs.status='active' AND cs.ends_at>now() THEN COALESCE(period.plan_snapshot,cs.plan_snapshot)->>'tier' END END=ANY($2::text[]))
 AND ($3::text IS NULL OR COALESCE(seg.region,st.governorate)=$3)
 AND ($4::text IS NULL OR seg.activity=$4)`;
const audienceParams = (value) => [
  value.roles,
  value.tiers,
  value.region,
  value.activity,
];
export class EngagementService {
  constructor(store) {
    this.store = store;
  }
  hash(namespace, value) {
    if (
      typeof this.store.privacySecret !== 'string' ||
      !/^[a-f0-9]{64}$/i.test(this.store.privacySecret)
    )
      throw new ApiError(
        503,
        'engagement_unconfigured',
        'لم تهيأ خدمة المشاركة الخاصة بعد.',
      );
    return createHmac('sha256', Buffer.from(this.store.privacySecret, 'hex'))
      .update(namespace + '\0' + value)
      .digest('hex');
  }
  owner(actor) {
    participant(actor);
    return this.hash('feedback-owner', actor.role + ':' + actor.id);
  }
  participation(actor, id) {
    participant(actor);
    return this.hash('survey-participation:' + id, actor.role + ':' + actor.id);
  }
  async settings() {
    return (
      await this.store.pool.query(
        'SELECT * FROM engagement_settings WHERE id=true',
      )
    ).rows[0];
  }
  async ready() {
    const settings = await this.settings();
    if (!settings.enabled)
      throw new ApiError(
        503,
        'engagement_disabled',
        'قسم الآراء غير مفعل حاليًا.',
      );
    return settings;
  }
  async configure(actor, body) {
    if (
      [
        'enabled',
        'attachments_enabled',
        'survey_notifications_enabled',
        'feedback_notifications_enabled',
      ].some((k) => typeof body[k] !== 'boolean') ||
      !Number.isInteger(body.privacy_min_responses) ||
      body.privacy_min_responses < 5 ||
      body.privacy_min_responses > 1000
    )
      throw invalid('إعدادات المشاركة أو حد الخصوصية غير صالحة.');
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM engagement_settings WHERE id=true FOR UPDATE',
        )
      ).rows[0];
      if (before.version !== body.version) throw conflict('تغير الإعداد.');
      const after = (
        await db.query(
          'UPDATE engagement_settings SET enabled=$1,attachments_enabled=$2,survey_notifications_enabled=$3,feedback_notifications_enabled=$4,privacy_min_responses=$5,version=version+1 WHERE id=true RETURNING *',
          [
            body.enabled,
            body.attachments_enabled,
            body.survey_notifications_enabled,
            body.feedback_notifications_enabled,
            body.privacy_min_responses,
          ],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'engagement.settings.updated',
        'engagement',
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async targetCount(value, db = this.store.pool) {
    return (
      await db.query(
        'SELECT count(*)::int AS count ' + AUIDENCE_SQL,
        audienceParams(value),
      )
    ).rows[0].count;
  }
  async matches(actor, survey, db = this.store.pool) {
    return (
      (
        await db.query(
          'SELECT 1 ' +
            AUIDENCE_SQL +
            ' AND p.subject=$5 AND p.account_type=$6 LIMIT 1',
          [...audienceParams(survey.audience), actor.id, actor.role],
        )
      ).rowCount > 0
    );
  }
  async cohort(actor, db = this.store.pool) {
    const row = (
      await db.query(
        `SELECT p.account_name,seg.activity,COALESCE(seg.region,st.governorate) AS region,CASE WHEN p.account_type='merchant' THEN CASE WHEN ms.status='active' AND ms.ends_at>now() THEN COALESCE(period.plan_snapshot,ms.plan_snapshot)->>'tier' END ELSE CASE WHEN cs.status='active' AND cs.ends_at>now() THEN COALESCE(period.plan_snapshot,cs.plan_snapshot)->>'tier' END END AS tier ` +
          AUIDENCE_SQL +
          ' AND p.subject=$5 LIMIT 1',
        [[actor.role], [], null, null, actor.id],
      )
    ).rows[0];
    return (
      row ?? { account_name: null, activity: null, region: null, tier: null }
    );
  }
  async questions(id, db = this.store.pool) {
    const qs = (
      await db.query(
        'SELECT * FROM survey_questions WHERE survey_id=$1 ORDER BY position,id',
        [id],
      )
    ).rows;
    const opts = (
      await db.query(
        'SELECT o.* FROM survey_options o JOIN survey_questions q ON q.id=o.question_id WHERE q.survey_id=$1 ORDER BY o.position,o.id',
        [id],
      )
    ).rows;
    return qs.map(({ survey_id, ...q }) => ({
      ...q,
      options: opts
        .filter((o) => o.question_id === q.id)
        .map(({ question_id, ...o }) => o),
    }));
  }
  async survey(id, db = this.store.pool) {
    const row = (
      await db.query(
        `SELECT ${SURVEY_COLUMNS},image IS NOT NULL AS has_image FROM engagement_surveys WHERE id=$1`,
        [uuid(id, 'survey_id')],
      )
    ).rows[0];
    if (!row) throw missing();
    row.questions = await this.questions(id, db);
    return row;
  }
  async surveys(params) {
    const offset = page(params);
    const rows = (
      await this.store.pool.query(
        `SELECT ${SURVEY_COLUMNS},image IS NOT NULL AS has_image,count(*) OVER()::int AS total FROM engagement_surveys ORDER BY created_at DESC,id DESC LIMIT 20 OFFSET $1`,
        [offset],
      )
    ).rows;
    return {
      items: rows,
      total: rows[0]?.total ?? offset,
      offset,
      limit: 20,
      has_more: offset + 20 < (rows[0]?.total ?? 0),
    };
  }
  async saveSurvey(actor, body, id) {
    const title = text(body.title, 2, 160),
      description = body.description ? text(body.description, 1, 2000) : '',
      audience = normalizeAudience(body.audience),
      questions = normalizeQuestions(body.questions);
    if (
      typeof body.anonymous !== 'boolean' ||
      typeof body.allow_edit !== 'boolean' ||
      !['draft', 'published', 'paused', 'closed'].includes(body.status) ||
      typeof body.starts_at !== 'string' ||
      typeof body.ends_at !== 'string' ||
      Number.isNaN(Date.parse(body.starts_at)) ||
      Number.isNaN(Date.parse(body.ends_at)) ||
      new Date(body.ends_at) <= new Date(body.starts_at)
    )
      throw invalid('أكمل إعدادات النشر والفترة والخصوصية.');
    return this.store.tx(async (db) => {
      const before = id
        ? (
            await db.query(
              'SELECT * FROM engagement_surveys WHERE id=$1 FOR UPDATE',
              [uuid(id, 'survey_id')],
            )
          ).rows[0]
        : null;
      if (id && (!before || before.version !== body.version))
        throw conflict('تغير إصدار الاستبيان.');
      const oldQuestions = before ? await this.questions(id, db) : [];
      if (
        before?.locked_at &&
        (!isDeepStrictEqual(oldQuestions, questions) ||
          before.title !== title ||
          before.description !== description ||
          !isDeepStrictEqual(before.audience, audience) ||
          before.anonymous !== body.anonymous ||
          before.starts_at.toISOString() !==
            new Date(body.starts_at).toISOString())
      )
        throw conflict(
          'بدأت المشاركة؛ أنشئ إصدارًا جديدًا لتغيير المحتوى أو الجمهور.',
        );
      const settings = (
        await db.query('SELECT * FROM engagement_settings WHERE id=true')
      ).rows[0];
      const count = await this.targetCount(audience, db);
      if (
        body.status === 'published' &&
        (!settings.enabled ||
          (body.anonymous && count < settings.privacy_min_responses))
      )
        throw conflict(
          'النشر غير متاح: فعّل الخدمة ووسّع الجمهور المجهول إلى حد الخصوصية على الأقل.',
        );
      const surveyId = id ?? randomUUID(),
        series = before?.series_id ?? surveyId;
      if (body.status === 'published')
        await db.query(
          "UPDATE engagement_surveys SET status='paused',version=version+1,updated_at=now() WHERE series_id=$1 AND id<>$2 AND status='published'",
          [series, surveyId],
        );
      const after = (
        await db.query(
          `INSERT INTO engagement_surveys(id,series_id,edition,title,description,audience,anonymous,allow_edit,starts_at,ends_at,status) VALUES($1,$2,$11,$3,$4,$5::jsonb,$6,$7,$8,$9,$10) ON CONFLICT(id) DO UPDATE SET title=EXCLUDED.title,description=EXCLUDED.description,audience=EXCLUDED.audience,anonymous=EXCLUDED.anonymous,allow_edit=EXCLUDED.allow_edit,starts_at=EXCLUDED.starts_at,ends_at=EXCLUDED.ends_at,status=EXCLUDED.status,version=engagement_surveys.version+1,updated_at=now() RETURNING ${SURVEY_COLUMNS}`,
          [
            surveyId,
            series,
            title,
            description,
            JSON.stringify(audience),
            body.anonymous,
            body.allow_edit,
            body.starts_at,
            body.ends_at,
            body.status,
            before?.edition ?? 1,
          ],
        )
      ).rows[0];
      if (!before?.locked_at) {
        await db.query('DELETE FROM survey_questions WHERE survey_id=$1', [
          surveyId,
        ]);
        for (const q of questions) {
          await db.query(
            'INSERT INTO survey_questions(id,survey_id,position,label,type,required,min_value,max_value,max_choices) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)',
            [
              q.id,
              surveyId,
              q.position,
              q.label,
              q.type,
              q.required,
              q.min_value,
              q.max_value,
              q.max_choices,
            ],
          );
          for (const o of q.options)
            await db.query(
              'INSERT INTO survey_options(id,question_id,position,label) VALUES($1,$2,$3,$4)',
              [o.id, q.id, o.position, o.label],
            );
        }
      }
      if (
        body.status === 'published' &&
        body.notify_audience === true &&
        settings.survey_notifications_enabled
      )
        await db.query(
          `INSERT INTO engagement_notifications(id,subject,account_type,source_event,kind,message,available_at,entity_id) SELECT gen_random_uuid(),p.subject,p.account_type,$5,'survey',$6,$7,$8 ` +
            AUIDENCE_SQL +
            ` ON CONFLICT DO NOTHING`,
          [
            ...audienceParams(audience),
            'survey:' + surveyId,
            'استبيان جديد: ' + title,
            after.starts_at,
            surveyId,
          ],
        );
      await db.query(
        "UPDATE engagement_notifications SET available_at=$2 WHERE entity_id=$1 AND kind='survey' AND read_at IS NULL",
        [surveyId, after.starts_at],
      );
      await subscriptionAudit(
        db,
        actor,
        before ? 'survey.updated' : 'survey.created',
        surveyId,
        before ? { version: before.version, status: before.status } : null,
        {
          version: after.version,
          status: after.status,
          anonymous: after.anonymous,
          targeted: count,
        },
        body.reason,
      );
      return { ...after, questions, targeted: count };
    });
  }
  async cloneSurvey(actor, id, body) {
    return this.store.tx(async (db) => {
      const old = (
        await db.query(
          'SELECT * FROM engagement_surveys WHERE id=$1 FOR UPDATE',
          [uuid(id, 'survey_id')],
        )
      ).rows[0];
      if (!old) throw missing();
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
        'survey-series:' + old.series_id,
      ]);
      const edition = (
        await db.query(
          'SELECT max(edition)+1 AS edition FROM engagement_surveys WHERE series_id=$1',
          [old.series_id],
        )
      ).rows[0].edition;
      const nextId = randomUUID();
      await db.query(
        `INSERT INTO engagement_surveys(id,series_id,edition,title,description,audience,anonymous,allow_edit,starts_at,ends_at,status,image,image_mime) VALUES($1,$2,$3,$4,$5,$6::jsonb,$7,$8,$9,$10,'draft',$11,$12)`,
        [
          nextId,
          old.series_id,
          edition,
          old.title,
          old.description,
          JSON.stringify(old.audience),
          old.anonymous,
          old.allow_edit,
          old.starts_at,
          old.ends_at,
          old.image,
          old.image_mime,
        ],
      );
      for (const q of await this.questions(id, db)) {
        const questionId = randomUUID();
        await db.query(
          'INSERT INTO survey_questions(id,survey_id,position,label,type,required,min_value,max_value,max_choices) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)',
          [
            questionId,
            nextId,
            q.position,
            q.label,
            q.type,
            q.required,
            q.min_value,
            q.max_value,
            q.max_choices,
          ],
        );
        for (const o of q.options)
          await db.query(
            'INSERT INTO survey_options(id,question_id,position,label) VALUES($1,$2,$3,$4)',
            [randomUUID(), questionId, o.position, o.label],
          );
      }
      await subscriptionAudit(
        db,
        actor,
        'survey.cloned',
        nextId,
        { source: id },
        { edition },
        body.reason,
      );
      return this.survey(nextId, db);
    });
  }
  async adminSurveyImage(id) {
    const row = (
      await this.store.pool.query(
        'SELECT image AS data,image_mime AS mime FROM engagement_surveys WHERE id=$1',
        [uuid(id, 'survey_id')],
      )
    ).rows[0];
    if (!row?.data) throw missing();
    return row;
  }
  async surveyImage(actor, id, body) {
    const image = await engagementImage(body);
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT locked_at,version FROM engagement_surveys WHERE id=$1 FOR UPDATE',
          [uuid(id, 'survey_id')],
        )
      ).rows[0];
      if (!before) throw missing();
      if (before.locked_at || before.version !== body.version)
        throw conflict('المحتوى مقفل أو تغير الإصدار.');
      await db.query(
        'UPDATE engagement_surveys SET image=$2,image_mime=$3,version=version+1,updated_at=now() WHERE id=$1',
        [id, image.data, image.mime],
      );
      await subscriptionAudit(
        db,
        actor,
        'survey.image.updated',
        id,
        before,
        { mime: image.mime, size: image.data.length },
        body.reason,
      );
      return { ok: true };
    });
  }
  async viewable(actor, id) {
    participant(actor);
    const settings = await this.settings();
    const survey = await this.survey(id);
    const hash = this.participation(actor, id);
    const marker = (
      await this.store.pool.query(
        'SELECT issued_commitment,named_submitted,EXISTS(SELECT 1 FROM survey_drafts d WHERE d.survey_id=$1 AND d.subject_hash=$2) AS has_draft FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2',
        [id, hash],
      )
    ).rows[0];
    const eligible =
      settings.enabled &&
      survey.status === 'published' &&
      survey.starts_at <= new Date() &&
      survey.ends_at > new Date() &&
      (await this.matches(actor, survey));
    if (!eligible && !marker?.issued_commitment && !marker?.named_submitted)
      throw missing();
    return { survey, marker, hash, eligible };
  }
  async available(actor, params) {
    participant(actor);
    await this.ready();
    const offset = page(params);
    const candidates = (
      await this.store.pool.query(
        `SELECT ${SURVEY_COLUMNS} FROM engagement_surveys WHERE status<>'draft' ORDER BY created_at DESC,id DESC LIMIT 20 OFFSET $1`,
        [offset],
      )
    ).rows;
    const items = [];
    for (const survey of candidates) {
      const marker = (
        await this.store.pool.query(
          'SELECT issued_commitment,named_submitted,EXISTS(SELECT 1 FROM survey_drafts d WHERE d.survey_id=$1 AND d.subject_hash=$2) AS has_draft FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2',
          [survey.id, this.participation(actor, survey.id)],
        )
      ).rows[0];
      if (
        marker?.issued_commitment ||
        marker?.named_submitted ||
        (survey.status === 'published' &&
          survey.starts_at <= new Date() &&
          survey.ends_at > new Date() &&
          (await this.matches(actor, survey)))
      )
        items.push({
          ...survey,
          privacy_scope: this.hash(
            'survey-local-key:' + survey.id,
            actor.role + ':' + actor.id,
          ),
          progress: marker?.named_submitted
            ? 'completed'
            : marker?.issued_commitment
              ? 'anonymous_issued'
              : marker?.has_draft
                ? 'draft'
                : 'available',
        });
    }
    return { items, offset, limit: 20, has_more: candidates.length === 20 };
  }
  async detail(actor, id) {
    const { survey, marker, hash, eligible } = await this.viewable(actor, id);
    await this.store.pool.query(
      'INSERT INTO survey_views(survey_id,viewer_hash) VALUES($1,$2) ON CONFLICT DO NOTHING',
      [id, this.hash('survey-view:' + id, actor.role + ':' + actor.id)],
    );
    const draft = (
      await this.store.pool.query(
        'SELECT answers,version FROM survey_drafts WHERE survey_id=$1 AND subject_hash=$2',
        [id, hash],
      )
    ).rows[0];
    const response = survey.anonymous
      ? null
      : ((
          await this.store.pool.query(
            'SELECT answers,version FROM survey_responses WHERE survey_id=$1 AND subject=$2 AND account_type=$3',
            [id, actor.id, actor.role],
          )
        ).rows[0] ?? null);
    const image = (
      await this.store.pool.query(
        'SELECT image,image_mime FROM engagement_surveys WHERE id=$1',
        [id],
      )
    ).rows[0];
    return {
      ...survey,
      eligible,
      issued: !!marker?.issued_commitment,
      draft: draft ?? null,
      response,
      privacy_scope: this.hash(
        'survey-local-key:' + id,
        actor.role + ':' + actor.id,
      ),
      ...(image?.image
        ? {
            image_base64: image.image.toString('base64'),
            image_mime: image.image_mime,
          }
        : {}),
    };
  }
  async draft(actor, id, body) {
    const { survey, hash, eligible, marker } = await this.viewable(actor, id);
    if (!eligible)
      throw conflict('الاستبيان مغلق أو لا يطابق جمهور حسابك حاليًا.');
    if (survey.anonymous && marker?.issued_commitment)
      throw conflict('بعد تهيئة الإرسال المجهول تحفظ مسودته على جهازك فقط.');
    if (marker?.named_submitted && !survey.allow_edit)
      throw conflict('لا يسمح هذا الاستبيان بتعديل الإجابة.');
    const answers = normalizeAnswers(body.answers, survey.questions);
    return this.store.tx(async (db) => {
      const locked = (
        await db.query(
          'SELECT * FROM engagement_surveys WHERE id=$1 FOR UPDATE',
          [id],
        )
      ).rows[0];
      if (
        locked.version !== survey.version ||
        locked.status !== 'published' ||
        locked.ends_at <= new Date() ||
        !(await this.matches(actor, locked, db))
      )
        throw conflict('تغير الاستبيان. حدّث الصفحة.');
      await db.query(
        'INSERT INTO survey_participation(survey_id,subject_hash) VALUES($1,$2) ON CONFLICT DO NOTHING',
        [id, hash],
      );
      const participant = (
        await db.query(
          'SELECT issued_commitment,named_submitted FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2',
          [id, hash],
        )
      ).rows[0];
      if (
        participant?.issued_commitment ||
        (participant?.named_submitted && !locked.allow_edit)
      )
        throw conflict('تغيرت حالة المشاركة؛ حدّث الصفحة.');
      const old = (
        await db.query(
          'SELECT version FROM survey_drafts WHERE survey_id=$1 AND subject_hash=$2 FOR UPDATE',
          [id, hash],
        )
      ).rows[0];
      if ((old?.version ?? 0) !== body.version)
        throw conflict('تغيرت المسودة.');
      const row = (
        await db.query(
          "INSERT INTO survey_drafts(survey_id,subject_hash,answers) VALUES($1,$2,$3::jsonb) ON CONFLICT(survey_id,subject_hash) DO UPDATE SET answers=EXCLUDED.answers,version=survey_drafts.version+1,updated_day=(now() AT TIME ZONE 'Asia/Aden')::date RETURNING answers,version",
          [id, hash, JSON.stringify(answers)],
        )
      ).rows[0];
      await db.query(
        'UPDATE engagement_surveys SET locked_at=COALESCE(locked_at,now()) WHERE id=$1',
        [id],
      );
      return row;
    });
  }
  capability(id, token) {
    if (typeof token !== 'string' || !/^[\w-]{43}$/.test(token))
      throw invalid('تعذر التحقق من مفتاح المشاركة الخاص بالجهاز.');
    return {
      commitment: createHash('sha256').update(token).digest('hex'),
      editHash: this.hash('survey-response:' + id, token),
      signature: this.hash('survey-grant:' + id, token),
    };
  }
  async grant(actor, id, body) {
    const { survey, hash, eligible } = await this.viewable(actor, id);
    if (!survey.anonymous || !eligible)
      throw conflict('الإرسال المجهول غير متاح.');
    normalizeAnswers(body.answers, survey.questions, { final: true });
    const cap = this.capability(id, body.token);
    return this.store.tx(async (db) => {
      const locked = (
        await db.query(
          'SELECT * FROM engagement_surveys WHERE id=$1 FOR UPDATE',
          [id],
        )
      ).rows[0];
      if (
        locked.version !== survey.version ||
        locked.status !== 'published' ||
        locked.ends_at <= new Date() ||
        !(await this.matches(actor, locked, db))
      )
        throw conflict('تغير الاستبيان. حدّث الصفحة.');
      const row = (
        await db.query(
          'SELECT issued_commitment FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2 FOR UPDATE',
          [id, hash],
        )
      ).rows[0];
      if (row?.issued_commitment && row.issued_commitment !== cap.commitment)
        throw conflict(
          'صدرت تذكرة مجهولة لهذا الحساب من جهاز آخر. لا تصدر إجابة ثانية.',
        );
      await db.query(
        'INSERT INTO survey_participation(survey_id,subject_hash,issued_commitment) VALUES($1,$2,$3) ON CONFLICT(survey_id,subject_hash) DO UPDATE SET issued_commitment=EXCLUDED.issued_commitment',
        [id, hash, cap.commitment],
      );
      await db.query(
        'DELETE FROM survey_drafts WHERE survey_id=$1 AND subject_hash=$2',
        [id, hash],
      );
      await db.query(
        'UPDATE engagement_surveys SET locked_at=COALESCE(locked_at,now()) WHERE id=$1',
        [id],
      );
      return { signature: cap.signature };
    });
  }
  async authenticateCapability(actor, id, body) {
    const cap = this.capability(id, body.token);
    if (
      typeof body.signature !== 'string' ||
      !/^[a-f0-9]{64}$/i.test(body.signature) ||
      !timingSafeEqual(
        Buffer.from(cap.signature, 'hex'),
        Buffer.from(body.signature, 'hex'),
      )
    )
      throw missing();
    const marker = (
      await this.store.pool.query(
        'SELECT issued_commitment FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2',
        [id, this.participation(actor, id)],
      )
    ).rows[0];
    if (marker?.issued_commitment !== cap.commitment) throw missing();
    return cap;
  }
  async responseAccess(actor, id, body) {
    const { survey } = await this.viewable(actor, id);
    if (!survey.anonymous) throw missing();
    const cap = await this.authenticateCapability(actor, id, body);
    const row = (
      await this.store.pool.query(
        'SELECT answers,version FROM survey_responses WHERE survey_id=$1 AND edit_hash=$2',
        [id, cap.editHash],
      )
    ).rows[0];
    return { response: row ?? null };
  }
  async respond(actor, id, body) {
    const { survey, hash, eligible } = await this.viewable(actor, id);
    const answer = normalizeAnswers(body.answers, survey.questions, {
        final: true,
      }),
      requestDigest = digest(answer);
    const cap = survey.anonymous
      ? await this.authenticateCapability(actor, id, body)
      : null;
    const cohort = survey.anonymous ? {} : await this.cohort(actor);
    return this.store.tx(async (db) => {
      const parent = (
        await db.query(
          'SELECT * FROM engagement_surveys WHERE id=$1 ' +
            (survey.anonymous ? 'FOR SHARE' : 'FOR UPDATE'),
          [id],
        )
      ).rows[0];
      if (parent.version !== survey.version) throw conflict('تغير الاستبيان.');
      await db.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [
        'survey-response:' +
          id +
          ':' +
          (cap?.editHash ?? actor.role + ':' + actor.id),
      ]);
      const prior = (
        await db.query(
          `SELECT * FROM survey_responses WHERE survey_id=$1 AND ${survey.anonymous ? 'edit_hash=$2' : 'subject=$2 AND account_type=$3'} FOR UPDATE`,
          survey.anonymous ? [id, cap.editHash] : [id, actor.id, actor.role],
        )
      ).rows[0];
      if (prior?.request_digest === requestDigest)
        return { version: prior.version, replayed: true };
      if (
        parent.status !== 'published' ||
        parent.starts_at > new Date() ||
        parent.ends_at <= new Date() ||
        !eligible ||
        !(await this.matches(actor, parent, db))
      )
        throw conflict('انتهت فترة المشاركة أو تغير جمهور الاستبيان.');
      if (prior && (!parent.allow_edit || prior.version !== body.version))
        throw conflict('الإجابة محفوظة. التعديل غير متاح أو تغير إصدارها.');
      let response;
      if (prior) {
        await db.query(
          'INSERT INTO survey_response_revisions(response_id,version,answers) VALUES($1,$2,$3::jsonb)',
          [prior.id, prior.version, JSON.stringify(prior.answers)],
        );
        response = (
          await db.query(
            'UPDATE survey_responses SET answers=$2::jsonb,request_digest=$3,version=version+1 WHERE id=$1 RETURNING version',
            [prior.id, JSON.stringify(answer), requestDigest],
          )
        ).rows[0];
      } else {
        response = (
          await db.query(
            'INSERT INTO survey_responses(id,survey_id,anonymous,subject,account_type,respondent_name,cohort,edit_hash,answers,request_digest) VALUES($1,$2,$3,$4,$5,$6,$7::jsonb,$8,$9::jsonb,$10) RETURNING version',
            [
              randomUUID(),
              id,
              survey.anonymous,
              survey.anonymous ? null : actor.id,
              survey.anonymous ? null : actor.role,
              survey.anonymous ? null : cohort.account_name,
              JSON.stringify(
                survey.anonymous
                  ? {}
                  : {
                      activity: cohort.activity,
                      region: cohort.region,
                      tier: cohort.tier,
                    },
              ),
              cap?.editHash ?? null,
              JSON.stringify(answer),
              requestDigest,
            ],
          )
        ).rows[0];
      }
      if (!survey.anonymous) {
        await db.query(
          'INSERT INTO survey_participation(survey_id,subject_hash,named_submitted) VALUES($1,$2,true) ON CONFLICT(survey_id,subject_hash) DO UPDATE SET named_submitted=true',
          [id, hash],
        );
        await db.query(
          'DELETE FROM survey_drafts WHERE survey_id=$1 AND subject_hash=$2',
          [id, hash],
        );
        await db.query(
          'UPDATE engagement_surveys SET locked_at=COALESCE(locked_at,now()) WHERE id=$1',
          [id],
        );
      }
      // Anonymous response transactions never write a participation/account link.
      await subscriptionAudit(
        db,
        survey.anonymous ? 'anonymous_participant' : actor.id,
        'survey.response.saved',
        id,
        null,
        { edition: survey.edition },
        'إرسال إجابة وفق خصوصية الاستبيان',
      );
      return { ...response, replayed: false };
    });
  }
  async reportData(id, params = new URLSearchParams(), db = this.store.pool) {
    const survey = await this.survey(id, db),
      settings = (
        await db.query('SELECT * FROM engagement_settings WHERE id=true')
      ).rows[0];
    const filters = {
      role: params.get('role') || null,
      region: params.get('region') ? text(params.get('region'), 1, 160) : null,
      activity: params.get('activity')
        ? text(params.get('activity'), 1, 160)
        : null,
      tier: params.get('tier') || null,
    };
    if (
      (filters.role && !['merchant', 'customer'].includes(filters.role)) ||
      (filters.tier && !['basic', 'silver', 'gold'].includes(filters.tier))
    )
      throw invalid('فئة تقرير غير صالحة.');
    if (survey.anonymous && Object.values(filters).some(Boolean))
      throw invalid(
        'تصفية النتائج المجهولة غير متاحة؛ تمنع التجميعات العامة استنتاج هوية أصحاب الشرائح الصغيرة.',
      );
    const values = [
      id,
      filters.role,
      filters.region,
      filters.activity,
      filters.tier,
    ];
    const where = `survey_id=$1 AND ($2::text IS NULL OR account_type=$2) AND ($3::text IS NULL OR cohort->>'region'=$3) AND ($4::text IS NULL OR cohort->>'activity'=$4) AND ($5::text IS NULL OR cohort->>'tier'=$5)`;
    const total = (
      await db.query(
        'SELECT count(*)::int AS count FROM survey_responses WHERE ' + where,
        values,
      )
    ).rows[0].count;
    const targeted = await this.targetCount(survey.audience, db);
    if (survey.anonymous && total < settings.privacy_min_responses)
      return {
        survey: {
          id: survey.id,
          title: survey.title,
          edition: survey.edition,
          anonymous: true,
        },
        suppressed: true,
        minimum: settings.privacy_min_responses,
        targeted,
        participants: null,
        questions: [],
      };
    const output = [];
    for (const q of survey.questions) {
      const textType = ['short_text', 'long_text'].includes(q.type),
        numeric = ['rating', 'scale'].includes(q.type);
      const answered = (
        await db.query(
          'SELECT count(*)::int AS count FROM survey_responses WHERE ' +
            where +
            ' AND answers ? $6',
          [...values, q.id],
        )
      ).rows[0].count;
      if (survey.anonymous && answered < settings.privacy_min_responses) {
        output.push({
          id: q.id,
          label: q.label,
          type: q.type,
          suppressed: true,
          answered: null,
          average: null,
          options: [],
          texts: [],
          text_total: 0,
        });
        continue;
      }
      const texts = textType
        ? (
            await db.query(
              'SELECT answers->>$6 AS value FROM survey_responses WHERE ' +
                where +
                ' AND answers ? $6 ORDER BY md5(id::text||$6) LIMIT 10',
              [...values, q.id],
            )
          ).rows.map((r) => r.value)
        : [];
      const counts = textType
        ? []
        : (
            await db.query(
              q.type === 'multiple'
                ? 'SELECT selected.value,count(*)::int AS count FROM survey_responses CROSS JOIN LATERAL jsonb_array_elements_text(answers->$6) AS selected(value) WHERE ' +
                    where +
                    ' GROUP BY selected.value ORDER BY selected.value'
                : 'SELECT answers->>$6 AS value,count(*)::int AS count FROM survey_responses WHERE ' +
                    where +
                    ' AND answers ? $6 GROUP BY answers->>$6 ORDER BY answers->>$6',
              [...values, q.id],
            )
          ).rows;
      const average = numeric
        ? (
            await db.query(
              'SELECT avg((answers->>$6)::numeric)::text AS value FROM survey_responses WHERE ' +
                where +
                ' AND answers ? $6',
              [...values, q.id],
            )
          ).rows[0].value
        : null;
      const labels = new Map(q.options.map((o) => [o.id, o.label]));
      output.push({
        id: q.id,
        label: q.label,
        type: q.type,
        answered,
        average: average === null ? null : Number(average),
        options: counts.map((r) => ({
          label:
            labels.get(r.value) ??
            (r.value === 'true' ? 'نعم' : r.value === 'false' ? 'لا' : r.value),
          count: r.count,
        })),
        texts,
        text_total: textType ? answered : 0,
      });
    }
    const viewers = (
      await db.query(
        'SELECT count(*)::int AS count FROM survey_views WHERE survey_id=$1',
        [id],
      )
    ).rows[0].count;
    const incomplete = (
      await db.query(
        'SELECT count(*)::int AS count FROM survey_drafts WHERE survey_id=$1',
        [id],
      )
    ).rows[0].count;
    const respondents = survey.anonymous
      ? []
      : (
          await db.query(
            'SELECT id AS response_id,subject,account_type,respondent_name AS name FROM survey_responses WHERE ' +
              where +
              ' ORDER BY id LIMIT 200',
            values,
          )
        ).rows;
    return {
      survey: {
        id: survey.id,
        title: survey.title,
        edition: survey.edition,
        anonymous: survey.anonymous,
      },
      suppressed: false,
      targeted,
      participants: total,
      viewers,
      incomplete,
      participation_percent: targeted ? (100 * total) / targeted : 0,
      questions: output,
      ...(!survey.anonymous
        ? { respondents, respondents_truncated: total > 200 }
        : {}),
    };
  }
  async namedResponse(id, responseId) {
    const survey = await this.survey(id);
    if (survey.anonymous) throw missing();
    const row = (
      await this.store.pool.query(
        'SELECT subject,account_type,respondent_name,answers,version FROM survey_responses WHERE survey_id=$1 AND id=$2 AND NOT anonymous',
        [id, uuid(responseId, 'response_id')],
      )
    ).rows[0];
    if (!row) throw missing();
    return { ...row, questions: survey.questions };
  }
  async *exportSurvey(id, params = new URLSearchParams()) {
    const db = await this.store.pool.connect();
    try {
      await db.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const report = await this.reportData(id, params, db);
      yield '\uFEFF' +
        ['قسم', 'السؤال', 'الإجابة', 'العدد'].map(csvCell).join(',') +
        '\r\n';
      if (report.suppressed) {
        yield ['خصوصية', 'حجبت النتائج لصغر العينة', '', '']
          .map(csvCell)
          .join(',') + '\r\n';
      } else
        for (const q of report.questions) {
          if (q.suppressed) {
            yield ['خصوصية', q.label, 'حجبت نتائج السؤال لصغر العينة', '']
              .map(csvCell)
              .join(',') + '\r\n';
            continue;
          }
          for (const row of q.options)
            yield ['نتائج', q.label, row.label, row.count]
              .map(csvCell)
              .join(',') + '\r\n';
          if (q.text_total) {
            let offset = 0;
            for (;;) {
              const rows = (
                await db.query(
                  `SELECT answers->>$2 AS text FROM survey_responses WHERE survey_id=$1 AND answers ? $2 AND ($4::text IS NULL OR account_type=$4) AND ($5::text IS NULL OR cohort->>'region'=$5) AND ($6::text IS NULL OR cohort->>'activity'=$6) AND ($7::text IS NULL OR cohort->>'tier'=$7) ORDER BY md5(id::text||$2) LIMIT 100 OFFSET $3`,
                  [
                    id,
                    q.id,
                    offset,
                    params.get('role') || null,
                    params.get('region') || null,
                    params.get('activity') || null,
                    params.get('tier') || null,
                  ],
                )
              ).rows;
              for (const row of rows)
                yield ['إجابة نصية', q.label, row.text, '']
                  .map(csvCell)
                  .join(',') + '\r\n';
              if (rows.length < 100) break;
              offset += 100;
            }
          }
        }
      await db.query('COMMIT');
    } finally {
      await db.query('ROLLBACK').catch(() => {});
      db.release();
    }
  }
  async segment(actor, body) {
    if (!['merchant', 'customer'].includes(body.account_type))
      throw invalid('نوع حساب غير صالح.');
    const subject = text(body.subject, 1, 200),
      activity = body.activity ? text(body.activity, 1, 160) : null,
      region = body.region ? text(body.region, 1, 160) : null;
    return this.store.tx(async (db) => {
      if (
        !(
          await db.query(
            'SELECT 1 FROM subscription_account_profiles WHERE subject=$1 AND account_type=$2',
            [subject, body.account_type],
          )
        ).rowCount
      )
        throw missing();
      const before =
        (
          await db.query(
            'SELECT * FROM engagement_segments WHERE subject=$1 AND account_type=$2 FOR UPDATE',
            [subject, body.account_type],
          )
        ).rows[0] ?? null;
      const after = (
        await db.query(
          'INSERT INTO engagement_segments(subject,account_type,activity,region) VALUES($1,$2,$3,$4) ON CONFLICT(subject,account_type) DO UPDATE SET activity=EXCLUDED.activity,region=EXCLUDED.region RETURNING *',
          [subject, body.account_type, activity, region],
        )
      ).rows[0];
      await subscriptionAudit(
        db,
        actor,
        'engagement.segment.updated',
        subject,
        before,
        after,
        body.reason,
      );
      return after;
    });
  }
  async tickets(actor, params) {
    participant(actor);
    const offset = page(params);
    const rows = (
      await this.store.pool.query(
        `SELECT ${PUBLIC_TICKET_COLUMNS},count(*) OVER()::int AS total FROM feedback_tickets WHERE owner_hash=$1 ORDER BY created_at DESC,id DESC LIMIT 20 OFFSET $2`,
        [this.owner(actor), offset],
      )
    ).rows;
    return {
      items: rows,
      total: rows[0]?.total ?? offset,
      offset,
      limit: 20,
      has_more: offset + 20 < (rows[0]?.total ?? 0),
    };
  }
  async createTicket(actor, body) {
    participant(actor);
    const settings = await this.ready();
    const owner = this.owner(actor);
    if (
      !['suggestion', 'complaint', 'note'].includes(body.kind) ||
      typeof body.anonymous !== 'boolean'
    )
      throw invalid('اختر نوع المشاركة والخصوصية.');
    const title = text(body.title, 2, 160),
      description = text(body.description, 3, 8000),
      category = text(body.category, 1, 100);
    const image = body.attachment_base64
      ? settings.attachments_enabled
        ? await engagementImage(body)
        : (() => {
            throw invalid('المرفقات غير مفعلة.');
          })()
      : null;
    return this.store.tx(async (db) => {
      const id = randomUUID();
      const row = (
        await db.query(
          `INSERT INTO feedback_tickets(id,owner_hash,subject,account_type,anonymous,kind,title,description,category) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING ${TICKET_COLUMNS}`,
          [
            id,
            owner,
            body.anonymous ? null : actor.id,
            actor.role,
            body.anonymous,
            body.kind,
            title,
            description,
            category,
          ],
        )
      ).rows[0];
      if (image)
        await db.query(
          'INSERT INTO feedback_attachments(id,ticket_id,mime,data) VALUES($1,$2,$3,$4)',
          [randomUUID(), id, image.mime, image.data],
        );
      if (settings.feedback_notifications_enabled)
        await db.query(
          "INSERT INTO engagement_notifications(id,account_type,owner_hash,source_event,kind,message) VALUES($1,$2,$3,$4,'feedback',$5)",
          [
            randomUUID(),
            actor.role,
            owner,
            'feedback-created:' + id,
            'استلمت الإدارة مشاركتك: ' + title,
          ],
        );
      await subscriptionAudit(
        db,
        body.anonymous ? 'anonymous_participant' : actor.id,
        'feedback.created',
        id,
        null,
        { kind: body.kind, anonymous: body.anonymous },
        'إنشاء مشاركة وفق خصوصية صاحبها',
      );
      return row;
    });
  }
  async ticket(actor, id) {
    participant(actor);
    const row = (
      await this.store.pool.query(
        `SELECT ${PUBLIC_TICKET_COLUMNS} FROM feedback_tickets WHERE id=$1 AND owner_hash=$2`,
        [uuid(id, 'ticket_id'), this.owner(actor)],
      )
    ).rows[0];
    if (!row) throw missing();
    const messages = (
      await this.store.pool.query(
        'SELECT id,author_type,admin_username,body,created_at FROM feedback_messages WHERE ticket_id=$1 AND NOT internal ORDER BY created_at,id',
        [id],
      )
    ).rows;
    const attachments = (
      await this.store.pool.query(
        'SELECT id,mime FROM feedback_attachments WHERE ticket_id=$1',
        [id],
      )
    ).rows;
    delete row.assigned_to;
    return { ...row, messages, attachments };
  }
  async ticketReply(actor, id, body) {
    const ticket = await this.ticket(actor, id);
    if (['closed', 'rejected'].includes(ticket.status))
      throw conflict('المشاركة مغلقة. أنشئ مشاركة متابعة عند الحاجة.');
    const message = text(body.message, 1, 4000);
    return this.store.tx(async (db) => {
      const current = (
        await db.query(
          'SELECT public_version AS version,status,anonymous FROM feedback_tickets WHERE id=$1 FOR UPDATE',
          [id],
        )
      ).rows[0];
      if (
        current.version !== body.version ||
        ['closed', 'rejected'].includes(current.status)
      )
        throw conflict('تغيرت المشاركة.');
      await db.query(
        "INSERT INTO feedback_messages(id,ticket_id,author_type,body) VALUES($1,$2,'user',$3)",
        [randomUUID(), id, message],
      );
      await db.query(
        'UPDATE feedback_tickets SET version=version+1,public_version=public_version+1,public_updated_at=now(),updated_at=now() WHERE id=$1',
        [id],
      );
      await subscriptionAudit(
        db,
        current.anonymous ? 'anonymous_participant' : actor.id,
        'feedback.user.replied',
        id,
        null,
        { replied: true },
        'إضافة توضيح من صاحب المشاركة',
      );
      return { ok: true };
    });
  }
  async adminTickets(params) {
    const offset = page(params),
      status = params.get('status') || null;
    if (
      status &&
      ![
        'new',
        'reviewing',
        'in_progress',
        'done',
        'rejected',
        'closed',
      ].includes(status)
    )
      throw invalid('حالة غير صالحة.');
    const rows = (
      await this.store.pool.query(
        `SELECT t.id,t.subject,t.account_type,t.anonymous,t.kind,t.title,t.description,t.category,t.status,t.assigned_to,t.version,t.created_at,t.updated_at,CASE WHEN t.anonymous THEN NULL ELSE p.account_name END AS account_name,count(*) OVER()::int AS total FROM feedback_tickets t LEFT JOIN subscription_account_profiles p ON p.subject=t.subject AND p.account_type=t.account_type WHERE ($1::text IS NULL OR t.status=$1) ORDER BY t.created_at DESC,t.id DESC LIMIT 20 OFFSET $2`,
        [status, offset],
      )
    ).rows;
    const counts = (
      await this.store.pool.query(
        'SELECT kind,status,count(*)::int AS count FROM feedback_tickets GROUP BY kind,status',
      )
    ).rows;
    const timing = (
      await this.store.pool.query(
        "SELECT avg(EXTRACT(epoch FROM (m.first_reply-t.created_at)))/3600 AS average_response_hours FROM feedback_tickets t JOIN LATERAL (SELECT min(created_at) AS first_reply FROM feedback_messages WHERE ticket_id=t.id AND author_type='admin' AND NOT internal) m ON m.first_reply IS NOT NULL",
      )
    ).rows[0];
    return {
      items: rows,
      counts,
      average_response_hours: timing.average_response_hours,
      average_resolution_hours: (
        await this.store.pool.query(
          'SELECT avg(EXTRACT(epoch FROM(resolved_at-created_at)))/3600 AS hours FROM feedback_tickets WHERE resolved_at IS NOT NULL',
        )
      ).rows[0].hours,
      by_category: (
        await this.store.pool.query(
          'SELECT category,count(*)::int AS count FROM feedback_tickets GROUP BY category ORDER BY count(*) DESC,category LIMIT 30',
        )
      ).rows,
      by_account_type: (
        await this.store.pool.query(
          'SELECT account_type,count(*)::int AS count FROM feedback_tickets GROUP BY account_type',
        )
      ).rows,
      offset,
      limit: 20,
      total: rows[0]?.total ?? offset,
      has_more: offset + 20 < (rows[0]?.total ?? 0),
    };
  }
  async adminTicket(id) {
    const ticket = (
      await this.store.pool.query(
        `SELECT ${TICKET_COLUMNS} FROM feedback_tickets WHERE id=$1`,
        [uuid(id, 'ticket_id')],
      )
    ).rows[0];
    if (!ticket) throw missing();
    return {
      ...ticket,
      messages: (
        await this.store.pool.query(
          'SELECT id,author_type,admin_username,internal,body,created_at FROM feedback_messages WHERE ticket_id=$1 ORDER BY created_at,id',
          [id],
        )
      ).rows,
      attachments: (
        await this.store.pool.query(
          'SELECT id,mime FROM feedback_attachments WHERE ticket_id=$1',
          [id],
        )
      ).rows,
    };
  }
  async ticketAction(actor, id, body, { assignees = [] } = {}) {
    if (
      (body.status !== undefined &&
        ![
          'new',
          'reviewing',
          'in_progress',
          'done',
          'rejected',
          'closed',
        ].includes(body.status)) ||
      (body.assigned_to !== undefined &&
        body.assigned_to !== null &&
        !assignees.includes(body.assigned_to)) ||
      (body.internal !== undefined && typeof body.internal !== 'boolean')
    )
      throw invalid('قرار معالجة أو إسناد غير صالح.');
    const message = body.message ? text(body.message, 1, 4000) : null;
    return this.store.tx(async (db) => {
      const before = (
        await db.query(
          'SELECT * FROM feedback_tickets WHERE id=$1 FOR UPDATE',
          [uuid(id, 'ticket_id')],
        )
      ).rows[0];
      if (!before) throw missing();
      if (before.version !== body.version) throw conflict('تغيرت المشاركة.');
      const publicChange =
        (body.status !== undefined && body.status !== before.status) ||
        !!(message && body.internal !== true);
      const after = (
        await db.query(
          `UPDATE feedback_tickets SET status=$2,assigned_to=$3,version=version+1,updated_at=now(),public_version=public_version+CASE WHEN $4 THEN 1 ELSE 0 END,public_updated_at=CASE WHEN $4 THEN now() ELSE public_updated_at END,resolved_at=CASE WHEN $2 IN ('done','closed','rejected') THEN COALESCE(resolved_at,now()) ELSE NULL END WHERE id=$1 RETURNING ${TICKET_COLUMNS}`,
          [
            id,
            body.status ?? before.status,
            body.assigned_to === undefined
              ? before.assigned_to
              : body.assigned_to,
            publicChange,
          ],
        )
      ).rows[0];
      if (message)
        await db.query(
          "INSERT INTO feedback_messages(id,ticket_id,author_type,admin_username,internal,body) VALUES($1,$2,'admin',$3,$4,$5)",
          [randomUUID(), id, actor, body.internal === true, message],
        );
      const settings = (
        await db.query('SELECT * FROM engagement_settings WHERE id=true')
      ).rows[0];
      if (
        settings.feedback_notifications_enabled &&
        ((body.status !== undefined && body.status !== before.status) ||
          (message && body.internal !== true))
      )
        await db.query(
          "INSERT INTO engagement_notifications(id,account_type,owner_hash,source_event,kind,message) VALUES($1,$2,$3,$4,'feedback',$5)",
          [
            randomUUID(),
            before.account_type,
            before.owner_hash,
            'feedback-update:' + id + ':' + after.version,
            'حدثت الإدارة مشاركتك: ' + before.title,
          ],
        );
      await subscriptionAudit(
        db,
        actor,
        'feedback.admin.updated',
        id,
        { status: before.status, assigned_to: before.assigned_to },
        {
          status: after.status,
          assigned_to: after.assigned_to,
          internal: body.internal === true,
          replied: !!message,
        },
        body.reason,
      );
      return after;
    });
  }
  async attachment(id, actor) {
    const row = (
      await this.store.pool.query(
        'SELECT a.data,a.mime,t.owner_hash FROM feedback_attachments a JOIN feedback_tickets t ON t.id=a.ticket_id WHERE a.id=$1',
        [uuid(id, 'attachment_id')],
      )
    ).rows[0];
    if (!row || (actor && row.owner_hash !== this.owner(actor)))
      throw missing();
    return { data: row.data, mime: row.mime };
  }
  async notifications(actor) {
    participant(actor);
    const rows = (
      await this.store.pool.query(
        `SELECT n.id,n.kind,n.message,n.created_at,n.entity_id FROM engagement_notifications n WHERE n.read_at IS NULL AND n.available_at<=now() AND ((n.subject=$1 AND n.account_type=$2) OR n.owner_hash=$3) AND (n.kind<>'survey' OR EXISTS(SELECT 1 FROM engagement_surveys s WHERE s.id=n.entity_id AND s.status='published' AND s.starts_at<=now() AND s.ends_at>now())) ORDER BY n.created_at DESC,n.id DESC LIMIT 20`,
        [actor.id, actor.role, this.owner(actor)],
      )
    ).rows;
    const items = [];
    for (const row of rows) {
      if (
        row.kind === 'survey' &&
        !(await this.matches(actor, await this.survey(row.entity_id)))
      )
        continue;
      delete row.entity_id;
      items.push(row);
    }
    return { items };
  }
  async acknowledge(actor, id) {
    participant(actor);
    await this.store.pool.query(
      'UPDATE engagement_notifications SET read_at=COALESCE(read_at,now()) WHERE id=$1 AND ((subject=$2 AND account_type=$3) OR owner_hash=$4)',
      [uuid(id, 'notification_id'), actor.id, actor.role, this.owner(actor)],
    );
    return { ok: true };
  }
}
