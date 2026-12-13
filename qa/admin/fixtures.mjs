import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { Fin08Store } from '../../server/src/store.mjs';
import { AdminService } from '../../server/src/admin/service.mjs';

// Called only after smoke.mjs creates brand-new disposable databases.
export async function fixtures(finance, identity, videoBase64) {
  const store = new Fin08Store(finance, {
    cursorSecret: randomBytes(32).toString('base64url'),
    privacySecret: randomBytes(32).toString('hex'),
  });
  const admin = new AdminService({ finance, identity });
  const issuer = { id: 'synthetic-browser-issuer', role: 'identity_service' };
  const merchantNames = [
    'متجر السدر',
    'روائع صنعاء',
    'متجر الوادي',
    'واحة الخير',
    'سوق المدينة',
    'نخبة عدن',
  ];
  const customerNames = [
    'أحمد محمد',
    'خالد علي',
    'عمر سالم',
    'محمد عبدالله',
    'حسن يحيى',
    'علي صالح',
  ];
  const markets = ['سوق معين', 'التحرير', 'المنصورة', 'حدة', 'كريتر', 'شعوب'];
  const exampleImage = readFileSync(
    new URL('../../assets/banners/01-welcome-blue.jpeg', import.meta.url),
  ).toString('base64');
  const otherImage = readFileSync(
    new URL('../../assets/banners/04-welcome-purple.jpeg', import.meta.url),
  ).toString('base64');
  const merchants = [],
    customers = [];
  for (let index = 0; index < 6; index++) {
    const merchant = { id: randomUUID(), role: 'merchant' },
      customer = { id: randomUUID(), role: 'customer' };
    const phone = '+9677000001' + String(index).padStart(2, '0');
    await store.onboardMerchant(issuer, {
      merchant_id: merchant.id,
      verified_display_name: merchantNames[index],
    });
    const contact = await store.createContact(merchant, {
      name: customerNames[index],
      phone,
    });
    await store.verifyPhone(issuer, {
      customer_id: customer.id,
      phone,
      proof_reference: randomUUID(),
    });
    const request = await store.requestRelationship(merchant, {
      contact_id: contact.id,
    });
    await store.decideRelationship(customer, request.relationship_id, {
      decision: 'accept',
    });
    await store.storefront.save(merchant, {
      store_name: merchantNames[index],
      governorate: index % 2 ? 'عدن' : 'صنعاء',
      market: markets[index],
      is_open: index !== 3,
      banner_mime: 'image/jpeg',
      banner_base64: exampleImage,
      media: [
        {
          id: 'photo-one',
          kind: 'image',
          mime: 'image/jpeg',
          caption: 'صورة ' + merchantNames[index],
          data_base64: otherImage,
        },
        ...(index % 2 === 0 && videoBase64
          ? [
              {
                id: 'video-one',
                kind: 'video',
                mime: 'video/webm',
                caption: 'فيديو ' + merchantNames[index],
                data_base64: videoBase64,
              },
            ]
          : []),
      ],
      ads: [{ title: 'عرض تعريفي', body: 'محتوى اختبار للعرض والمراجعة' }],
    });
    await store.bookings.updateSettings(merchant, {
      enabled: true,
      all_day: true,
    });
    const bookingDay = new Date(Date.now() + 86400000)
      .toISOString()
      .slice(0, 10);
    await admin.setMerchantContentVerification('fixture-admin', merchant.id, {verified:true, reason:'Synthetic booking fixture'});
    await store.bookings.createCustomer(
      customer,
      {
        merchant_id: merchant.id,
        item: 'طلب تجهيز',
        bundles: index + 1,
        booking_day: bookingDay,
        pickup_time: '12:00',
        currency: 'YER',
      },
      randomUUID(),
    );
    if (index === 0)
      await admin.setMerchantContentVerification('fixture-admin', merchant.id, {verified:false, reason:'Verify admin UI action on first store'});
    for (const [type, amount, currency] of [
      ['debt', '15400.1250', 'YER'],
      ['payment', '3000.0000', 'YER'],
      ['debt', '150.0000', 'SAR'],
    ]) {
      const operation = await store.ledger.createOperation(
        merchant,
        request.relationship_id,
        { type, amount, currency },
        randomUUID(),
      );
      const accept = () => store.ledger.decideOperation(
        customer, request.relationship_id, operation.operation_id, { decision: 'accept' },
      );
      const movementCount = async () => {
        const result = await finance.query(
          'SELECT count(*)::int AS n FROM financial_movements WHERE source_operation_id=$1',
          [operation.operation_id],
        );
        return result.rows[0].n;
      };
      if (type === 'payment') {
        assert.equal(operation.approval_method, 'merchant_receipt');
        assert.equal(operation.ledger_posted, true);
        assert.equal(await movementCount(), 1);
        const balances = () => store.ledger.balances(merchant, request.relationship_id);
        const before = (await balances()).currencies;
        await assert.rejects(accept, { status: 409 });
        assert.deepEqual((await balances()).currencies, before);
        assert.equal(await movementCount(), 1);
      } else {
        assert.equal(operation.status, 'pending');
        assert.equal(await movementCount(), 0);
        const decision = await accept();
        assert.equal(decision.status, 'approved');
        assert.equal(decision.ledger_posted, true);
        assert.equal(await movementCount(), 1);
      }
    }
    for (const [subject, role, name, number] of [
      [
        merchant.id,
        'merchant',
        merchantNames[index],
        '+9677100001' + String(index).padStart(2, '0'),
      ],
      [customer.id, 'customer', customerNames[index], phone],
    ]) {
      await identity.query(
        `INSERT INTO identity_accounts(subject,phone,role,display_name,finance_proof_reference,finance_provisioned_at)
        VALUES($1,$2,$3,$4,$5,now())`,
        [subject, number, role, name, randomUUID()],
      );
    }
    merchants.push(merchant);
    customers.push(customer);
  }
  const plan = await admin.savePlan('smoke-operator', {
    name: 'باقة الأعمال',
    price: '2500.0000',
    currency: 'YER',
    duration_days: 30,
    services: ['bookings', 'storefront', 'media_upload'],
    enabled: true,
    reason: 'بيانات اختبار معزولة',
  });
  await admin.assignPlan('smoke-operator', merchants[1].id, {
    plan_id: plan.id,
    reason: 'بيانات اختبار معزولة',
  });
  await admin.savePlan('smoke-operator', {
    name: 'باقة المتجر',
    price: '0',
    currency: 'YER',
    duration_days: 14,
    services: ['storefront'],
    enabled: true,
    reason: 'بيانات اختبار معزولة',
  });
  const bank = await admin.billing.paymentAccount('smoke-operator', {
    provider: 'synthetic-bank',
    recipient: 'ISOLATED-TEST-ACCOUNT',
    label: 'حساب اختبار فقط',
    instructions: 'بيانات اصطناعية؛ لا تحوّل أموالًا إلى هذا الحساب',
    reason: 'تهيئة اختبار معزول',
  });
  await admin.billing.policy('smoke-operator', {
    version: (await admin.billing.settings()).policy.version,
    renewal_mode: 'append',
    upgrade_mode: 'immediate',
    reason: 'تهيئة سياسة الاختبار المعزول',
  });
  await admin.syncCommercialProfiles('smoke-operator', {
    reason: 'تهيئة ملفات اختبار معزولة',
  });
  await admin.engagement.configure('smoke-operator', {
    ...(await admin.engagement.settings()),
    enabled: true,
    attachments_enabled: true,
    survey_notifications_enabled: true,
    feedback_notifications_enabled: true,
    privacy_min_responses: 5,
    reason: 'تهيئة اختبار المشاركة',
  });
  const ticket = await store.engagement.createTicket(customers[0], {
    kind: 'complaint',
    anonymous: true,
    title: 'اختبار متابعة شكوى',
    description: 'بيانات اصطناعية لفحص الردود والصلاحيات',
    category: 'فحص المتصفح',
  });
  return { store, admin, merchants, customers, bank, ticket };
}
