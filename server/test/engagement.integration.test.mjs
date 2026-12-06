import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID, randomBytes } from 'node:crypto';
import { Pool } from 'pg';
import sharp from 'sharp';
import { Fin08Store } from '../src/store.mjs';
import { AdminService } from '../src/admin/service.mjs';
import { csvCell } from '../src/engagement_validation.mjs';
const url = process.env.FIN08_TEST_DATABASE_URL;

test(
  'targeted, versioned surveys validate all question types and anonymously separate issuance from responses, suppress small samples, prevent duplicates and keep drafts private',
  { skip: !url },
  async () => {
    const pool = new Pool({ connectionString: url });
    const store = new Fin08Store(pool, {
      cursorSecret: randomBytes(32).toString('hex'),
      privacySecret: randomBytes(32).toString('hex'),
    });
    const admin = new AdminService({ finance: pool, identity: pool });
    const engage = store.engagement,
      operator = 'engagement-test-admin',
      reason = 'اختبار خصوصية ومشاركة معزول';
    const users = Array.from({ length: 6 }, () => ({
        id: randomUUID(),
        role: 'merchant',
      })),
      customer = { id: randomUUID(), role: 'customer' };
    try {
      for (const actor of [...users, customer])
        await pool.query(
          'INSERT INTO subscription_account_profiles(subject,account_type,account_name,registered_at) VALUES($1,$2,$3,now())',
          [actor.id, actor.role, 'اسم خاص ' + actor.id],
        );
      const settings = await engage.settings();
      await engage.configure(operator, {
        ...settings,
        enabled: true,
        survey_notifications_enabled: true,
        attachments_enabled: true,
        privacy_min_responses: 5,
        reason,
      });
      const survey = await engage.saveSurvey(operator, {
        title: 'استبيان اختبار موجه',
        description: 'لا تكتب معلومات شخصية',
        audience: { roles: ['merchant'] },
        anonymous: true,
        allow_edit: true,
        starts_at: new Date(Date.now() - 60000).toISOString(),
        ends_at: new Date(Date.now() + 86400000).toISOString(),
        status: 'published',
        notify_audience: true,
        questions: [
          {
            label: 'خيار واحد',
            type: 'single',
            required: true,
            options: [{ label: 'الأول' }, { label: 'الثاني' }],
          },
          {
            label: 'خيارات متعددة',
            type: 'multiple',
            required: true,
            options: [{ label: 'أ' }, { label: 'ب' }],
          },
          { label: 'تقييم', type: 'rating', required: true },
          { label: 'نص قصير', type: 'short_text', required: true },
          { label: 'نص طويل', type: 'long_text', required: false },
          { label: 'نعم أو لا', type: 'yes_no', required: true },
          {
            label: 'مقياس رضا',
            type: 'scale',
            required: true,
            min_value: 0,
            max_value: 10,
          },
        ],
        reason,
      });
      assert.equal(
        (await engage.available(customer, new URLSearchParams())).items.some(
          (s) => s.id === survey.id,
        ),
        false,
      );
      await assert.rejects(() => engage.detail(customer, survey.id), {
        status: 404,
      });
      assert.ok(
        (await engage.notifications(users[0])).items.some((n) =>
          n.message.includes(survey.title),
        ),
      );
      assert.equal((await engage.notifications(customer)).items.length, 0);
      const future = await engage.saveSurvey(operator, {
        title: 'استبيان مجدول للمستقبل',
        audience: { roles: ['merchant'] },
        anonymous: false,
        allow_edit: false,
        starts_at: new Date(Date.now() + 3600000).toISOString(),
        ends_at: new Date(Date.now() + 86400000).toISOString(),
        status: 'published',
        notify_audience: true,
        questions: [{ label: 'سؤال مستقبلي', type: 'yes_no', required: true }],
        reason,
      });
      assert.equal(
        (await engage.notifications(users[0])).items.some((n) =>
          n.message.includes(future.title),
        ),
        false,
      );
      const notice = (
        await pool.query(
          'SELECT available_at FROM engagement_notifications WHERE entity_id=$1 LIMIT 1',
          [future.id],
        )
      ).rows[0];
      assert.ok(notice.available_at > new Date());
      const detail = await engage.detail(users[0], survey.id),
        q = detail.questions;
      const answer = {
        [q[0].id]: q[0].options[0].id,
        [q[1].id]: [q[1].options[1].id],
        [q[2].id]: 5,
        [q[3].id]: '=HYPERLINK("https://example.invalid")',
        [q[4].id]: 'نص طويل آمن',
        [q[5].id]: true,
        [q[6].id]: 8,
      };
      await assert.rejects(
        () =>
          engage.grant(users[0], survey.id, {
            token: randomBytes(32).toString('base64url'),
            answers: {},
          }),
        { status: 422 },
      );
      await engage.draft(users[0], survey.id, {
        version: 0,
        answers: { [q[0].id]: q[0].options[0].id },
      });
      assert.equal((await engage.detail(users[0], survey.id)).draft.version, 1);
      await assert.rejects(
        () =>
          engage.saveSurvey(
            operator,
            {
              ...survey,
              starts_at: survey.starts_at.toISOString(),
              ends_at: survey.ends_at.toISOString(),
              questions: survey.questions.map((question, i) =>
                i ? question : { ...question, label: 'تغيير يشوه النتائج' },
              ),
              reason,
            },
            survey.id,
          ),
        { status: 409 },
      );
      const cap = { token: randomBytes(32).toString('base64url') };
      Object.assign(
        cap,
        await engage.grant(users[0], survey.id, { ...cap, answers: answer }),
      );
      const issuance = (
        await pool.query(
          'SELECT xmin::text AS tx FROM survey_participation WHERE survey_id=$1 AND subject_hash=$2',
          [survey.id, engage.participation(users[0], survey.id)],
        )
      ).rows[0].tx;
      const saved = await engage.respond(users[0], survey.id, {
        ...cap,
        answers: answer,
      });
      assert.equal(saved.version, 1);
      assert.equal(
        (await engage.respond(users[0], survey.id, { ...cap, answers: answer }))
          .replayed,
        true,
      );
      assert.equal(
        (await engage.responseAccess(users[0], survey.id, cap)).response
          .version,
        1,
      );
      await assert.rejects(
        () => engage.responseAccess(users[1], survey.id, cap),
        { status: 404 },
      );
      await assert.rejects(
        () =>
          engage.grant(users[0], survey.id, {
            token: randomBytes(32).toString('base64url'),
            answers: answer,
          }),
        { status: 409 },
      );
      const anonymous = (
        await pool.query(
          'SELECT *,xmin::text AS tx FROM survey_responses WHERE survey_id=$1',
          [survey.id],
        )
      ).rows[0];
      assert.equal(anonymous.subject, null);
      assert.equal(anonymous.account_type, null);
      assert.equal(anonymous.respondent_name, null);
      assert.deepEqual(anonymous.cohort, {});
      assert.notEqual(anonymous.tx, issuance);
      assert.equal(
        (
          await pool.query(
            'SELECT count(*)::int n FROM survey_drafts WHERE survey_id=$1',
            [survey.id],
          )
        ).rows[0].n,
        0,
      );
      const hidden = await admin.engagement.reportData(survey.id);
      assert.equal(hidden.suppressed, true);
      assert.equal(hidden.participants, null);
      const optionalOmitted = { ...answer };
      delete optionalOmitted[q[4].id];
      for (const user of users.slice(1, 5)) {
        const own = { token: randomBytes(32).toString('base64url') };
        Object.assign(
          own,
          await engage.grant(user, survey.id, {
            ...own,
            answers: optionalOmitted,
          }),
        );
        await engage.respond(user, survey.id, {
          ...own,
          answers: optionalOmitted,
        });
      }
      const report = await admin.engagement.reportData(survey.id);
      assert.equal(report.suppressed, false);
      assert.equal(report.participants, 5);
      assert.equal(report.respondents, undefined);
      assert.equal(report.questions[0].options[0].count, 5);
      assert.equal(report.questions[2].average, 5);
      assert.equal(report.questions[4].suppressed, true);
      assert.equal(report.questions[4].answered, null);
      assert.deepEqual(report.questions[4].texts, []);
      await assert.rejects(
        () =>
          admin.engagement.reportData(
            survey.id,
            new URLSearchParams({ role: 'merchant' }),
          ),
        { status: 422 },
      );
      let csv = '';
      for await (const chunk of admin.engagement.exportSurvey(
        survey.id,
        new URLSearchParams(),
      ))
        csv += chunk;
      assert.match(csv, /'=HYPERLINK/);
      assert.ok(!csv.includes('نص طويل آمن'));
      assert.ok(csv.includes('حجبت نتائج السؤال لصغر العينة'));
      for (const user of users) assert.ok(!csv.includes(user.id));
      await engage.respond(users[0], survey.id, {
        ...cap,
        answers: { ...answer, [q[2].id]: 4 },
        version: 1,
      });
      assert.equal(
        (await engage.responseAccess(users[0], survey.id, cap)).response
          .version,
        2,
      );
      const audit = (
        await pool.query(
          "SELECT actor FROM admin_audit_events WHERE entity_id=$1 AND action='survey.response.saved'",
          [survey.id],
        )
      ).rows;
      assert.ok(audit.every((r) => r.actor === 'anonymous_participant'));
      const clone = await engage.cloneSurvey(operator, survey.id, { reason });
      assert.equal(clone.edition, 2);
      assert.equal(clone.status, 'draft');
      assert.notEqual(clone.questions[0].id, q[0].id);
      await engage.saveSurvey(
        operator,
        {
          ...clone,
          starts_at: clone.starts_at.toISOString(),
          ends_at: clone.ends_at.toISOString(),
          title: 'إصدار جديد',
          reason,
        },
        clone.id,
      );
      await assert.rejects(
        () =>
          pool.query('UPDATE survey_questions SET label=$2 WHERE id=$1', [
            q[0].id,
            'تغيير مباشر',
          ]),
        /locked/i,
      );
      assert.equal(csvCell(' \t=2+2'), '"\' \t=2+2"');
    } finally {
      await pool.end();
    }
  },
);

test(
  'anonymous feedback has private ownership, sanitized attachment metadata, isolated internal notes, versioned replies and persisted notifications',
  { skip: !url },
  async () => {
    const pool = new Pool({ connectionString: url });
    const store = new Fin08Store(pool, {
      cursorSecret: randomBytes(32).toString('hex'),
      privacySecret: randomBytes(32).toString('hex'),
    });
    const engage = store.engagement;
    const actor = { id: randomUUID(), role: 'customer' },
      stranger = { id: randomUUID(), role: 'customer' },
      operator = 'support-test-operator',
      reason = 'معالجة مشاركة اصطناعية';
    try {
      const settings = await engage.settings();
      await engage.configure(operator, {
        ...settings,
        enabled: true,
        attachments_enabled: true,
        privacy_min_responses: 5,
        reason,
      });
      const original = await sharp({
        create: { width: 16, height: 16, channels: 3, background: '#7939ea' },
      })
        .withExif({ IFD0: { Artist: 'Private identity metadata' } })
        .jpeg()
        .toBuffer();
      const ticket = await engage.createTicket(actor, {
        kind: 'suggestion',
        anonymous: true,
        title: 'فكرة جديدة',
        description: 'اقتراح لتحسين التجربة',
        category: 'سهولة الاستخدام',
        attachment_mime: 'image/jpeg',
        attachment_base64: original.toString('base64'),
      });
      const raw = (
        await pool.query('SELECT * FROM feedback_tickets WHERE id=$1', [
          ticket.id,
        ])
      ).rows[0];
      assert.equal(raw.subject, null);
      assert.notEqual(raw.owner_hash, actor.id);
      await assert.rejects(() => engage.ticket(stranger, ticket.id), {
        status: 404,
      });
      const own = await engage.ticket(actor, ticket.id);
      assert.equal(own.attachments.length, 1);
      const picture = await engage.attachment(own.attachments[0].id, actor);
      assert.equal(picture.mime, 'image/webp');
      assert.equal((await sharp(picture.data).metadata()).exif, undefined);
      await assert.rejects(
        () => engage.attachment(own.attachments[0].id, stranger),
        { status: 404 },
      );
      let current = await engage.ticketAction(operator, ticket.id, {
        version: ticket.version,
        status: 'reviewing',
        internal: true,
        message: 'ملاحظة سرية للفريق',
        reason,
      });
      assert.equal((await engage.ticket(actor, ticket.id)).messages.length, 0);
      const publicBefore = await engage.ticket(actor, ticket.id),
        noticeBefore = (await engage.notifications(actor)).items.length;
      current = await engage.ticketAction(operator, ticket.id, {
        version: current.version,
        status: current.status,
        internal: true,
        message: 'تفصيل داخلي ثان',
        reason,
      });
      const publicAfter = await engage.ticket(actor, ticket.id);
      assert.equal(publicAfter.version, publicBefore.version);
      assert.equal(
        publicAfter.updated_at.toISOString(),
        publicBefore.updated_at.toISOString(),
      );
      assert.equal(
        (await engage.notifications(actor)).items.length,
        noticeBefore,
      );
      current = await engage.ticketAction(operator, ticket.id, {
        version: current.version,
        internal: false,
        message: 'شكرًا على اقتراحك، نحتاج توضيحًا.',
        reason,
      });
      const visible = await engage.ticket(actor, ticket.id);
      assert.equal(visible.messages.length, 1);
      assert.ok(!JSON.stringify(visible).includes('ملاحظة سرية'));
      await engage.ticketReply(actor, ticket.id, {
        version: visible.version,
        message: 'هذا التوضيح المطلوب.',
      });
      assert.equal((await engage.ticket(actor, ticket.id)).messages.length, 2);
      assert.ok((await engage.notifications(actor)).items.length >= 2);
      assert.equal((await engage.notifications(stranger)).items.length, 0);
      const admin = await engage.adminTicket(ticket.id);
      assert.equal(admin.subject, null);
      assert.equal(admin.owner_hash, undefined);
      assert.equal(admin.messages.length, 4);
      await assert.rejects(
        () =>
          engage.ticketAction(operator, ticket.id, {
            version: 1,
            status: 'closed',
            reason,
          }),
        { status: 409 },
      );
    } finally {
      await pool.end();
    }
  },
);
