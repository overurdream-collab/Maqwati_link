# التسليم الحالي — مقوتي لينك

آخر تحديث: 7 ديسمبر 2026. **[ابدأ هنا](docs/handover/START_HERE_AR.md)** لاستلام النسخة الحالية. الحزمة مقسمة لتسهيل تحديث كل مرحلة دون خلط التاريخ بالحالة الحالية:

- [خريطة المكونات وتدفق المال](docs/handover/ARCHITECTURE_AR.md).
- [التشغيل وإعداد اللابتوب والترحيلات والاستعادة](docs/handover/RUNBOOK_AR.md).
- [الحالة الحالية](docs/IMPLEMENTATION_STATUS_AR.md)، [الخطوات](docs/handover/PROGRESS.json)، و[أدلة القبول والمتبقي](docs/handover/ACCEPTANCE_AR.md).
- [تقرير الدورة المالية](docs/financial-cycle/REPORT_AR.md)، [نتائج CI للنسخة البرمجية](docs/handover/evidence/ci-ec206700.json)، و[تفصيل المراحل](docs/handover/steps/STEP-20261207-01-financial-cycle.md).
- [سياسة التوثيق المستمر](docs/DEVELOPMENT_WORKFLOW_AR.md) و[قالب تسليم كل خطوة](docs/handover/STEP_TEMPLATE_AR.md).

المرجع البرمجي المختبر `ec206700`، على `fix/financial-cycle-sync-scale` في PR #2. لم ننشر إصلاحات هذه المرحلة. لا تعني شهادة بناء APK فحصه على هاتف أو اتصال SMS أو تيليجرام. عناوين البيئة ونتائج الأجهزة وأرقام الاختبارات في تسليم ديسمبر6 المؤرشف أدناه تخص تاريخها، ولا تثبت جاهزية النسخة الحالية.

<!-- current-handover:end -->

<details>
<summary>أرشيف الوثيقة السابقة — مرجع تاريخي مؤرخ، وليس الحالة الحالية</summary>

> **حالة أحدث — 6 ديسمبر 2026:** راجع [تقرير v1.1](docs/subscriptions/IMPLEMENTATION_V1_1_AR.md) و[تشغيل الأدمن والترحيلات](docs/ADMIN_PANEL_AR.md) قبل الاعتماد على وصف الميزات القديم أدناه. عدد التجار المرتبطين بالعميل مفتوح حاليًا، والتجديد بعد نهاية الفترة والترقية فور الاعتماد بلا احتساب فرق تلقائي. لم تُنشر هذه التغييرات على بيئة التشغيل.

# وثيقة التسليم الشاملة — مقوتي لينك (Maqwati Link)

> **هذه هي الوثيقة المرجعية للتسليم التقني والتشغيلي للمشروع.**
> لا تحتوي هذه الوثيقة على كلمات مرور، مفاتيح خاصة، رموز OTP، توكنات، أو ملفات `.env` حية.
> أي قيمة حساسة يجب أن تبقى على جهاز الخادم أو في مدير أسرار، ولا تُرفع إلى GitHub.

## 0. بطاقة الوثيقة

| البند | القيمة |
|---|---|
| اسم المشروع | مقوتي لينك — Maqwati Link |
| المستودع الرسمي | https://github.com/overurdream-collab/Maqwati_link |
| الفرع الأساسي | `main` |
| تاريخ التسليم | 2026-12-06 |
| مصدر التطوير | `Qat-Link-interface` |
| حالة التسليم | تسليم تقني لبيئة اختبار/UAT — **ليس إطلاق إنتاج** |
| نوع التطبيق | Flutter (Android/iOS/سطح المكتب) + Node.js + PostgreSQL |
| نطاق الخادم | FIN08/FIN13/FIN15/FIN16/FIN17/FIN19/FIN20 + Identity + FIN25 OTP + Bookings + Storefront |
| بيئة العرض الحية | `https://desktop-3jc03si.tail0e4691.ts.net` (Tailscale تجريبي) |
| الترخيص/الملكية | ملكية `overurdream-collab` — راجع المالك قبل أي إعادة نشر |

---

## 1. الملخص التنفيذي

المشروع تطبيق Flutter لإدارة العلاقات المالية بين التاجر والعميل، مع خادم Node.js/PostgreSQL، وخدمة هوية مستقلة، وبوابة OTP، وواجهة متجر عامة داخل التطبيق.

أهم ما تم إنجازه:

- تطبيق Flutter بواجهات تاجر وعميل كاملة، مع ثيم عربي RTL وهوية بصرية معتمدة.
- تسجيل دخول حقيقي عبر OTP وخدمة Identity، مع جلسات JWT وتخزين آمن.
- دفتر مالي موحد للمطالبات والديون والدفعات، مع منع تعديل القيود المعتمدة.
- موافقات مستقلة للعلاقة والحركة المالية، وفصل العملات، ومبالغ عشرية دقيقة.
- حجوزات تشغيلية لا تنشئ ديناً أو دفعة أو حركة مالية.
- صفحة متجر للتاجر مع بانر ووسائط وإعلانات وموقع وحالة فتح/إغلاق، ومحفوظة في الخادم.
- صفحة متجر للعميل تعرض نفس البيانات، ولا تُتاح إلا لعميل مرتبط بعلاقة معتمدة.
- اختبارات Flutter: **281 ناجحاً، 3 متخطاة**.
- اختبارات الخادم: **62 ناجحاً، 13 متخطى** (المتخطى يحتاج قاعدة PostgreSQL حية).
- `flutter analyze`: بلا أخطاء أو تحذيرات؛ تبقى ملاحظات `info` قديمة.
- APK اختباري مبني ومثبت على جهاز Android، مع التحقق من تشغيل التطبيق.

**الخلاصة:** المشروع صالح لاستكمال UAT والتحقق البصري، وليس جاهزاً لإطلاق إنتاج عام قبل معالجة المخاطر المذكورة في القسم 20.

---

## 2. نطاق التسليم

### 2.1 داخل النطاق

- تطبيق Flutter للتاجر والعميل.
- تسجيل دخول OTP عبر بوابة FIN25 وخدمة Identity.
- إدارة العلاقات والمطالبات والديون والدفعات.
- الدفتر المالي الموحد والكشوف والتخصيصات والتعديلات وحدود الائتمان.
- الحجوزات التشغيلية وإعدادات الحجز.
- واجهة المتجر (Storefront) مع الوسائط والإعلانات.
- خادم FIN08/FIN13/FIN15/FIN16/FIN17/FIN19/FIN20.
- خدمة Identity P0.
- PostgreSQL 16 مع ترحيلات 001–012.
- Caddy كحافة HTTPS مع قوائم سماح للمسارات.
- اختبارات آلية ووثائق تشغيل.

### 2.2 خارج النطاق / مؤجل

- الإطلاق الإنتاجي العام.
- تكامل متجر Google Play / App Store.
- إشعارات Push إنتاجية.
- QR لطلب الارتباط.
- تخزين كائنات (S3/Blob) للوسائط.
- WAF أو حماية DDoS إنتاجية.
- لوحة إدارة مركزية.
- تعدد المستأجرين أو تعدد الفروع.
- تقارير ضريبية أو محاسبية رسمية.

---

## 3. المعمارية

```text
[Flutter App]
     |
     | HTTPS + Bearer JWT
     v
[Caddy Edge :443/8443]
     |
     +--> [Identity Service :8090] --internal--> [FIN08 API :8080] --> [PostgreSQL 16]
     |          |
     |          +--> [FIN25 OTP :8083] --> [SMS Gateway Android]
     |
     +--> [FIN25 Enrollment :8082]
     |
     +--> [FIN25 OTP :8083]
```

### 3.1 المكونات

| المكون | التقنية | الدور |
|---|---|---|
| تطبيق العميل/التاجر | Flutter/Dart | واجهات، جلسات، عرض البيانات، الحجز، المتجر |
| خدمة الهوية | Node.js | OTP exchange، إصدار JWT، جلسات، وكيل مالي |
| FIN08 API | Node.js/Fastify-like HTTP | العلاقات، المطالبات، الدفتر، الحجوزات، المتجر |
| قاعدة البيانات | PostgreSQL 16 | البيانات المالية والعلاقات والجلسات والحجوزات |
| FIN25 OTP | Node.js | إصدار/التحقق من OTP وإدارة مهام SMS |
| بوابة SMS | Android Gateway | إرسال SMS فعلي من جهاز معتمد |
| Caddy | Caddy 2 | TLS، توجيه، قوائم سماح، حدود الحافة |
| Docker Compose | Docker | تشغيل الخدمات وقواعد البيانات |

### 3.2 تدفق الطلب

1. التطبيق يطلب OTP من `/v1/auth/otp/public-request`.
2. بوابة FIN25 تنشئ تحدي OTP ومهمة SMS.
3. تطبيق SMS Gateway يلتقط المهمة ويرسل الرسالة.
4. المستخدم يدخل الرمز، ويتم التحقق عبر `/v1/auth/otp/verify`.
5. خدمة Identity تستبدل الإثبات بجلسة عبر `/v1/identity/session`.
6. Identity تصدر Access Token وRefresh Token، وتُهيئ حساب التاجر/العميل في FIN08.
7. التطبيق يخزن الجلسة في `flutter_secure_storage`.
8. كل طلب مالي يمر عبر Caddy ثم Identity، التي تتحقق من JWT والدور والملكية.
9. Identity تمرر الطلب إلى FIN08 API عبر الشبكة الداخلية فقط.
10. FIN08 API تنفذ العملية داخل معاملة PostgreSQL وترجع النتيجة.

---

## 4. خريطة المستودع

```text
.
├── android/                     # مشروع Android المولّد
├── assets/
│   ├── banners/                 # بانرات المتجر
│   ├── fonts/                   # Cairo + Noto
│   └── images/                  # شعارات وشخصيات
├── deploy/
│   ├── fin25/                   # Caddy + Compose + OTP/Enrollment
│   └── p0-identity/             # Compose وملفات بيئة Identity
├── docs/                        # وثائق المشروع التفصيلية
├── lib/
│   ├── features/                # منطق الميزات
│   ├── models/                  # نماذج المجال
│   ├── screens/                 # شاشات Flutter
│   ├── services/                # بوابات API والجلسات
│   ├── theme/                   # الثيم والهوية
│   └── widgets/                 # مكونات قابلة لإعادة الاستخدام
├── scripts/                     # فحوص ونشر ومساعدات تشغيل
├── server/
│   ├── sql/                     # ترحيلات 001–012
│   ├── src/                     # FIN08/Identity/OTP/Bookings/Storefront
│   └── test/                    # اختبارات Node
├── test/                        # اختبارات Flutter
├── pubspec.yaml
├── README.md
└── HANDOVER_AR.md               # هذه الوثيقة
```

### 4.1 ملفات أساسية

| الملف | وظيفته |
|---|---|
| `lib/main.dart` | نقطة تشغيل التطبيق وتثبيت التخزين الآمن |
| `lib/screens/session_gate.dart` | استعادة الجلسة والتحقق منها |
| `lib/screens/login_screen.dart` | واجهة الدخول |
| `lib/screens/fin25_otp_screen.dart` | إدخال OTP والتحقق |
| `lib/screens/merchant_app_shell.dart` | هيكل تطبيق التاجر |
| `lib/screens/customer_app_shell.dart` | هيكل تطبيق العميل |
| `lib/screens/merchant_space_screen.dart` | مساحة التاجر والمتجر والحجوزات |
| `lib/services/fin08_api_client.dart` | بوابة FIN08/FIN13/Bookings/Storefront |
| `lib/services/fin08_merchant_projection.dart` | تحويل بيانات الخادم لواجهة التاجر |
| `lib/services/fin08_customer_projection.dart` | تحويل بيانات الخادم لواجهة العميل |
| `lib/services/session_store.dart` | تخزين الجلسة المشفر |
| `server/src/http.mjs` | موجّه API وقواعد الصلاحيات |
| `server/src/store.mjs` | منطق العلاقات والمطالبات |
| `server/src/ledger.mjs` | الدفتر المالي |
| `server/src/bookings.mjs` | الحجوزات التشغيلية |
| `server/src/storefront.mjs` | المتجر والوسائط |
| `server/src/identity_server.mjs` | خدمة الهوية |
| `server/src/identity_fin08_read_proxy.mjs` | وكيل القراءة المالية |
| `server/src/identity_fin08_write_proxy.mjs` | وكيل الكتابة المالية |
| `deploy/fin25/Caddyfile` | قوائم السماح والتوجيه |
| `deploy/fin25/docker-compose.yml` | حاويات FIN25 |
| `deploy/p0-identity/compose.yml` | حاويات Identity |

---

## 5. التقنيات والإصدارات

| التقنية | الإصدار/الملاحظة |
|---|---|
| Flutter | 3.44.6 stable (مثبت في CI) |
| Dart | متوافق مع Flutter 3.44.6 |
| Node.js | 22+ |
| PostgreSQL | 16 |
| Docker | Docker Desktop + Compose v2 |
| Caddy | 2-alpine |
| Android | Gradle Kotlin DSL، package `com.maqwati.qat_link` |
| التبعيات | `decimal`, `http`, `pdf`, `printing`, `image_picker`, `qr_flutter`, `url_launcher`, `flutter_secure_storage`, `clock` |

---

## 6. التشغيل المحلي

### 6.1 متطلبات الجهاز

- Flutter 3.44.6 stable.
- Node.js 22+ وnpm.
- PostgreSQL 16 أو Docker.
- Android SDK + ADB لاختبار الهاتف.
- Docker Desktop لتشغيل الحزم.

### 6.2 تشغيل Flutter

```bash
flutter pub get
flutter test
flutter analyze --no-fatal-infos
flutter build apk --debug \
  --dart-define=MAQWATI_API_BASE_URL=https://YOUR-TEST-HOST
```

> لا تبنِ نسخة اختبار بدون `MAQWATI_API_BASE_URL`؛ سيعرض التطبيق رسالة أن عنوان الخدمة غير مهيأ.
> العنوان يجب أن يكون HTTPS، وليس localhost أو نطاق trycloudflare.

### 6.3 تشغيل الخادم

```bash
cd server
npm install
npm run check
npm test
```

اختبارات التكامل تحتاج قاعدة PostgreSQL:

```bash
FIN08_TEST_DATABASE_URL="postgresql://USER:PASS@HOST:5432/DB" npm test
```

### 6.4 تشغيل الحزم

```bash
cd deploy/fin25
docker compose config
docker compose up -d --build
docker compose ps
docker compose logs --tail=100
```

```bash
cd deploy/p0-identity
docker compose config
docker compose up -d --build
docker compose ps
```

> لا تشغّل `docker compose up` على قاعدة إنتاج أو بملفات بيئة غير مراجعة.

---

## 7. الإعدادات والبيئة

### 7.1 FIN08 API

| المتغير | إلزامي | الوصف |
|---|---|---|
| `DATABASE_URL` | نعم | اتصال PostgreSQL |
| `AUTH_PUBLIC_KEY_PEM` | نعم | مفتاح التحقق العام RS256 |
| `AUTH_ISSUER` | نعم | مصدر التوكن |
| `AUTH_AUDIENCE` | نعم | جمهور التوكن |
| `CURSOR_SECRET` | نعم | سر توقيع مؤشرات الصفحات (32+ محرفاً) |
| `PORT` | لا | افتراضي 8080 |
| `PG_SSL` | لا | `true` لفرض TLS |

### 7.2 خدمة Identity

| المتغير | الوصف |
|---|---|
| `IDENTITY_DATABASE_URL` | اتصال قاعدة الهوية بدور `identity_app` |
| `IDENTITY_PRIVATE_KEY_PEM` | مفتاح التوقيع الخاص — سري |
| `IDENTITY_PUBLIC_KEY_PEM` | المفتاح العام |
| `IDENTITY_ISSUER` / `IDENTITY_AUDIENCE` | مطابقة FIN08 |
| `FIN25_SIGNING_PRIVATE_KEY_PEM` | مفتاح توقيع FIN25 — سري |
| `FIN25_SIGNING_PUBLIC_KEY_PEM` | المفتاح العام لـFIN25 |
| `FIN25_SIGNING_ISSUER` / `FIN25_SIGNING_AUDIENCE` | مطابقة FIN25 |
| `FIN25_INTERNAL_PROOF_URL` | `http://otp:8083/v1/internal/otp/proof` |
| `FIN25_INTERNAL_API_KEY` | مفتاح داخلي سري |
| `FIN08_INTERNAL_BASE_URL` | `http://api:8080/` |
| `IDENTITY_LOOPBACK_PORT` | افتراضي 8090 |
| `FIN25_DOCKER_NETWORK` / `FIN08_DOCKER_NETWORK` | أسماء شبكات موجودة |
| `IDENTITY_FINANCE_READ_PER_MINUTE` | افتراضي 120 |
| `IDENTITY_FINANCE_WRITE_PER_MINUTE` | افتراضي 20 |

### 7.3 FIN25 OTP / Enrollment

| المتغير | الوصف |
|---|---|
| `DATABASE_URL` | قاعدة FIN25 المعزولة |
| `FIN25_ADMIN_KEY` | مفتاح إدارة Enrollment — سري |
| `OTP_HMAC_SECRET` | سر HMAC — سري |
| `OTP_ENCRYPTION_KEY_HEX` | مفتاح تشفير 64 حرف hex — سري |
| `OTP_INTERNAL_API_KEY` | مفتاح داخلي — سري |
| `JWT_PUBLIC_KEY_PEM` / `JWT_ISSUER` / `JWT_AUDIENCE` | تحقق خدمة الهوية |
| `OTP_ENABLED` | افتراضي `false` |
| `FIN25_SMS_DISPATCH_ENABLED` | افتراضي `false` |
| `OTP_PUBLIC_REQUEST_ENABLED` | افتراضي `false` |
| `OTP_PUBLIC_MAX_PER_HOUR` | افتراضي 12 |
| `FIN25_DOCKER_NETWORK` | شبكة FIN25 الحالية |

### 7.4 Flutter

| المتغير | الوصف |
|---|---|
| `MAQWATI_API_BASE_URL` | عنوان HTTPS الوحيد المسموح للخدمة |

> **ممنوع** وضع أي مفتاح خاص أو كلمة مرور أو رمز OTP في `--dart-define` أو في الكود أو في GitHub.

---

## 8. قاعدة البيانات

### 8.1 ترتيب الترحيلات

| الترحيل | قاعدة البيانات المستهدفة | المحتوى |
|---|---|---|
| `001_fin08.sql` | المالية | الملفات التجارية، جهات الاتصال، المطالبات، العلاقات، الحركات، التدقيق |
| `002_fin13_unified_ledger.sql` | المالية | الدفتر الموحد، العمليات، الموافقة التلقائية، حماية القيود |
| `003_fin15_amendments.sql` | المالية | تعديل المبالغ قبل الاعتماد |
| `004_fin16_credit_limits.sql` | المالية | حدود الائتمان حسب العملة |
| `005_fin17_payment_allocations.sql` | المالية | تخصيص الدفعات |
| `006_fin19_approved_movement_integrity.sql` | المالية | حماية مصادر القيود المعتمدة |
| `007_fin20_relationship_binding.sql` | المالية | ربط هوية العلاقة |
| `008_p0_identity_accounts.sql` | الهوية | حسابات الهوية |
| `009_p0_identity_sessions.sql` | الهوية | جلسات الهوية |
| `010_p0_identity_session_devices.sql` | الهوية | ربط الجلسة بالجهاز |
| `009_fin25_gateway_isolated.sql` | FIN25 | أجهزة Gateway والتحديات |
| `010_fin25_otp_isolated.sql` | FIN25 | تحديات OTP ومهام SMS |
| `011_bookings.sql` | المالية | إعدادات الحجز والحجوزات |
| `012_storefront.sql` | المالية | بيانات المتجر والوسائط |

> **مهم:** `009` و`010` لهما نسختان مختلفتان. طبّق نسخة Identity على قاعدة الهوية، ونسخة FIN25 على قاعدة FIN25، ولا تخلط بينهما.

### 8.2 الجداول الرئيسية

| الجدول | الغرض |
|---|---|
| `merchant_profiles` | الملف التجاري الموثق |
| `merchant_contacts` | عملاء التاجر (حتى غير المنضمين) |
| `merchant_claims` | المطالبات والديون المعلقة |
| `customer_phone_evidence` | إثبات ملكية الهاتف |
| `verified_contact_links` | ربط جهة الاتصال بالعميل |
| `merchant_relationships` | العلاقة بين التاجر والعميل |
| `customer_claim_decisions` | قرارات العميل على المطالبات |
| `financial_movements` | القيود المالية المعتمدة |
| `relationship_operations` | عمليات الدفتر الموحد |
| `relationship_auto_approval_policies` | الموافقة التلقائية |
| `relationship_credit_limits` | حدود الائتمان |
| `financial_amendment_requests` | تعديلات المبالغ |
| `financial_payment_allocation_requests` | تخصيص الدفعات |
| `financial_payment_allocation_entries` | تفاصيل التخصيص |
| `fin08_audit_events` | سجل التدقيق |
| `identity_accounts` | حسابات الهوية |
| `identity_sessions` | جلسات JWT |
| `fin25_gateway_devices` | أجهزة SMS |
| `fin25_otp_challenges` | تحديات OTP |
| `fin25_sms_jobs` | مهام SMS |
| `merchant_booking_settings` | إعدادات الحجز |
| `bookings` | الحجوزات التشغيلية |
| `merchant_storefronts` | بيانات المتجر |

### 8.3 قواعد البيانات المنفصلة

- **قاعدة FIN08 المالية:** ترحيلات `001–007` و`011–012`.
- **قاعدة الهوية:** ترحيلات `008` و`009_p0_identity_sessions` و`010_p0_identity_session_devices`.
- **قاعدة FIN25:** ترحيلات `009_fin25_gateway_isolated` و`010_fin25_otp_isolated`.
- **ممنوع** استخدام قاعدة مالية إنتاجية لاختبار OTP أو Gateway.

### 8.4 القواعد المالية غير القابلة للتفاوض

- لا يوجد حقل «رصيد» مستقل؛ الرصيد يُحسب من القيود المعتمدة.
- كل عملة منفصلة: YER / SAR / USD.
- لا تُجمع العملات في مجموع واحد.
- المبالغ `numeric(20,4)` وDecimal، وليست `double`.
- اعتماد العلاقة مستقل عن اعتماد الدين أو الدفعة.
- لا تُنشئ علاقة معتمدة تلقائياً من مجرد إثبات الهاتف.
- القيود المعتمدة غير قابلة للتعديل أو الحذف؛ التصحيح عبر عكس موثق.
- الحجز التشغيلي لا ينشئ ديناً أو دفعة أو حركة مالية.
- المتجر لا يؤثر في أي حالة مالية.

---

## 9. واجهات API

### 9.1 الهوية والجلسات

| الطريقة | المسار | الوصف |
|---|---|---|
| GET | `/healthz` | صحة الخدمة |
| GET | `/v1/identity/me` | بيانات الجلسة الحالية |
| POST | `/v1/identity/session` | استبدال إثبات OTP بجلسة |
| POST | `/v1/identity/refresh` | تجديد الجلسة |
| POST | `/v1/identity/logout` | إبطال الجلسة |

### 9.2 OTP وGateway

| الطريقة | المسار | الوصف |
|---|---|---|
| POST | `/v1/auth/otp/public-request` | طلب OTP عام (معدل) |
| POST | `/v1/auth/otp/request` | طلب OTP محلي فقط |
| POST | `/v1/auth/otp/verify` | التحقق من OTP |
| POST | `/v1/gateway/enrollment/request` | طلب تسجيل جهاز |
| POST | `/v1/gateway/enroll` | تسجيل جهاز |
| POST | `/v1/gateway/challenge` | تحدي جهاز |
| POST | `/v1/gateway/prove` | إثبات ملكية الجهاز |
| POST | `/v1/gateway/approve` | اعتماد جهاز |
| POST | `/v1/gateway/revoke` | إبطال جهاز |
| POST | `/v1/gateway/heartbeat` | نبض الجهاز |
| POST | `/v1/gateway/poll` | سحب مهام SMS |
| POST | `/v1/gateway/result` | نتيجة الإرسال |
| POST | `/v1/internal/otp/proof` | داخلي فقط — غير مكشوف عاماً |

### 9.3 التاجر

| الطريقة | المسار | الوصف |
|---|---|---|
| POST/GET | `/v1/merchant/contacts` | إضافة/قراءة جهات الاتصال |
| GET | `/v1/merchant/contacts/:id/claims` | مطالبات جهة اتصال |
| POST | `/v1/merchant/claims` | إنشاء مطالبة |
| GET | `/v1/merchant/claims/summary` | ملخص المطالبات |
| POST | `/v1/merchant/relationship-requests` | طلب ارتباط |
| GET | `/v1/merchant/relationships` | علاقات التاجر |
| GET/POST | `/v1/merchant/amendments` | تعديلات المبالغ |
| POST | `/v1/merchant/amendments/:id/decision` | قرار التاجر |
| GET/POST | `/v1/merchant/booking-settings` | إعدادات الحجز |
| GET/POST | `/v1/merchant/bookings` | قائمة/إنشاء حجز |
| POST | `/v1/merchant/bookings/:id/status` | تحديث حالة الحجز |
| GET/POST | `/v1/merchant/storefront` | قراءة/حفظ المتجر |

### 9.4 العميل

| الطريقة | المسار | الوصف |
|---|---|---|
| GET | `/v1/customer/previous-claims` | المطالبات السابقة |
| POST | `/v1/customer/previous-claims/:id/decision` | قرار على مطالبة |
| POST | `/v1/customer/previous-claims/batch-decisions` | قرارات جماعية |
| POST | `/v1/customer/previous-claims/:id/amendments` | طلب تعديل مبلغ |
| GET | `/v1/customer/relationships` | علاقات العميل |
| POST | `/v1/customer/relationships/:id/decision` | قرار على علاقة |
| GET/POST | `/v1/customer/amendments` | تعديلات العميل |
| GET/POST | `/v1/customer/bookings` | قائمة/إنشاء حجز |
| POST | `/v1/customer/bookings/:id/cancel` | إلغاء حجز |
| GET | `/v1/customer/merchants/:merchantId/booking-settings` | إعدادات حجز التاجر |
| GET | `/v1/customer/merchants/:merchantId/storefront` | متجر التاجر للعميل المرتبط |

### 9.5 العلاقات والدفتر

| الطريقة | المسار | الوصف |
|---|---|---|
| GET | `/v1/relationships/:id/balances` | الأرصدة حسب العملة |
| GET/POST | `/v1/relationships/:id/operations` | عمليات الدفتر |
| POST | `/v1/relationships/:id/operations/:opId/decision` | قرار على عملية |
| POST | `/v1/relationships/:id/operations/batch-decisions` | قرارات جماعية |
| POST | `/v1/relationships/:id/operations/:opId/amendments` | تعديل عملية |
| POST | `/v1/relationships/:id/reversals` | طلب عكس |
| GET/POST | `/v1/relationships/:id/auto-approval` | الموافقة التلقائية |
| GET/POST | `/v1/relationships/:id/credit-limits` | حدود الائتمان |
| GET/POST | `/v1/relationships/:id/payment-allocations` | تخصيص الدفعات |
| POST | `/v1/relationships/:id/payment-allocations/:allocationId/decision` | قرار تخصيص |
| GET | `/v1/relationships/:id/pending-statement` | كشف معلق |
| GET | `/v1/relationships/:id/statement` | كشف الحساب |

### 9.6 مسارات داخلية

| الطريقة | المسار | الوصف |
|---|---|---|
| POST | `/v1/internal/merchant-profiles` | إنشاء ملف تاجر من الهوية |
| POST | `/v1/internal/verified-phones` | إثبات هاتف موثوق |
| POST | `/v1/internal/revoke-phone-proof` | إلغاء إثبات الهاتف |

> كل المسارات المالية محمية بـJWT. الهوية والدور يُشتقان من التوكن، وليس من جسم الطلب.

---

## 10. المصادقة والأمان

### 10.1 تدفق الجلسة

- OTP عبر FIN25، ثم إثبات لمرة واحدة.
- Identity تتحقق من الإثبات وتصدر JWT RS256.
- `Access Token` صالح 900 ثانية.
- `Refresh Token` يدور عند الاستخدام ويرتبط بمعرف جهاز.
- الجلسة تُخزن في `flutter_secure_storage`.
- `GET /v1/identity/me` يؤكد الجلسة عند الاستعادة.
- لا يتم قبول `merchant_id` أو `customer_id` من جسم الطلب.

### 10.2 نقاط قوة

- تحقق صارم من `iss/aud/exp/nbf/alg`.
- رفض HS256 وتصعيد الدور.
- تحقق ملكية الموارد في كل مسار.
- منع تعديل القيود المعتمدة عبر triggers.
- `Idempotency-Key` للعمليات الحساسة.
- قوائم سماح صريحة في Caddy وIdentity.
- عدم تمرير URLs أو رؤوس عشوائية إلى الخادم المالي.
- عدم تسجيل أسرار أو رموز في الأخطاء.

### 10.3 مخاطر مفتوحة

| الخطر | الحالة | التوصية |
|---|---|---|
| مسارات إدارة FIN25 محمية بمفتاح فقط | مفتوح | شبكة إدارية/VPN + mTLS + تدوير المفتاح |
| لا WAF/حد معدل موزع على الحافة | جزئي | Caddy rate limit أو WAF |
| `remote_ip` للـOTP المحلي غير موثوق داخل Docker | مفتوح | شبكة إدارية موثوقة |
| لا فحص أسرار آلي في CI | مفتوح | gitleaks/trufflehog على PR والتاريخ |
| `PG_SSL` غير مفروض افتراضياً | مفتوح | إلزام TLS في الإنتاج |
| أسرار OTP بلا حد طول/عشوائية صارم | مفتوح | 32+ بايت عشوائي ورفض الضعيف |
| لا اختبار اختراق حي | مفتوح | حزمة اختبارات سلبية على بيئة معزولة |
| لا نسخ احتياطي/استعادة مجرب إنتاجياً | مفتوح | تدريب استعادة مع RPO/RTO |

> راجع `docs/SECURITY_RELEASE_ASSESSMENT_AR.md` للتفاصيل الكاملة.

---

## 11. رحلة المستخدم

### 11.1 التاجر

1. تسجيل الدخول برقم الجوال وOTP.
2. استعادة/إنشاء ملف التاجر.
3. الرئيسية: ملخص FIN08، الإجراءات المطلوبة، الانتظار.
4. الحركة: كل العمليات حسب الحالة والعملة.
5. العملاء: العلاقات والمطالبات والتفاصيل.
6. مساحتي: المتجر، الحجوزات، المساعد المالي، مركز الموافقات.
7. المتجر: الاسم، الموقع، الفتح/الإغلاق، البانر، الوسائط، الإعلانات.
8. الحجوزات: إعدادات الحجز، إنشاء حجز، تحديث الحالة.
9. الموافقات: قبول/رفض العمليات وطلبات الارتباط.

### 11.2 العميل

1. تسجيل الدخول برقم الجوال وOTP.
2. الرئيسية: ملخص العلاقات والمطالبات.
3. التجار: العلاقات المعتمدة، دخول المتجر، طلب حجز.
4. الاستوديو: الحجوزات والصور.
5. الحركة: العمليات المالية.
6. اكتشف: استكشاف المتاجر (جزئي).
7. صفحة المتجر: بانر، وصف، حالة، وسائط، إعلانات، موقع، اعتماد الديون التلقائي.

---

## 12. المتجر (Storefront)

### 12.1 البيانات

| الحقل | النوع/الحد |
|---|---|
| `store_name` | نص ≤ 160 |
| `governorate` | نص ≤ 80 |
| `market` | نص ≤ 120 |
| `location_url` | HTTP/HTTPS ≤ 500 |
| `is_open` | boolean |
| `banner_mime` | JPEG/PNG/WebP |
| `banner_base64` | ≤ 4,000,000 حرف |
| `ads` | ≤ 20 إعلاناً |
| `media` | ≤ 12 وسيطاً |
| `updated_at` | timestamp |

### 12.2 حدود الوسائط

| النوع | الحد |
|---|---|
| بانر | 3MB |
| صورة | 2.5MB |
| فيديو | 8MB |
| إجمالي الوسائط | 10MB |
| إجمالي صور الإعلانات | 6MB |
| حد الطلب/الاستجابة | 28MB |

الصيغ المقبولة: JPG/PNG/WebP للصور، MP4/WebM/MOV للفيديو.

### 12.3 السلوك

- التاجر يحفظ تلقائياً عند تغيير الاسم/الموقع/الفتح/البانر/الوسائط/الإعلانات.
- الحفظ عبر `POST /v1/merchant/storefront`.
- العميل يقرأ عبر `GET /v1/customer/merchants/:merchantId/storefront`.
- لا يظهر المتجر إلا لعميل لديه علاقة `approved` مع التاجر.
- الوسائط Base64 داخل `jsonb`؛ لا يوجد object storage.
- إذا لم توجد بيانات خادم، تعرض الواجهة حالة فارغة واضحة.
- الإعلانات المنتهية تُخفى حسب `expires_at`.

### 12.4 حالة التحقق الحالية

- تم التحقق من حفظ `is_open=true` في قاعدة البيانات بعد الدخول بحساب التاجر.
- ظهرت رسالة «تم نشر واجهة المتجر للعملاء».
- تم التحقق من أن طلبات storefront غير الموثقة ترجع `401`.
- **التحقق البصري الكامل لدورة العميل بعد التحديث ما زال مطلوباً.**

---

## 13. الحجوزات

- الحجز تشغيلي فقط: لا دين، لا دفعة، لا حركة مالية، لا موافقة مالية.
- الحالة تبدأ `awaiting_confirmation`.
- الحالات: `awaiting_confirmation`, `confirmed`, `preparing`, `ready`, `collected`, `cancelled`.
- الحالة لا ترجع للخلف، والملغي/المستلم نهائي.
- هوية الحجز (التاجر/العميل/جهة الاتصال/المنشئ) غير قابلة للتعديل.
- `Idempotency-Key` إلزامي للإنشاء.
- `unit_price` و`currency` و`settlement` للعرض فقط، ولا تنشئ قيداً.
- تحويل الحجز إلى دين يتطلب مساراً مالياً منفصلاً وموافقة العميل.

---

## 14. الاختبارات

### 14.1 Flutter

```bash
flutter test
flutter analyze --no-fatal-infos
```

النتيجة الحالية:

| المؤشر | القيمة |
|---|---|
| ناجح | 281 |
| متخطى | 3 |
| فاشل | 0 |
| Analyze | بلا أخطاء/تحذيرات |

### 14.2 الخادم

```bash
cd server
npm run check
npm test
```

النتيجة الحالية:

| المؤشر | القيمة |
|---|---|
| ناجح | 62 |
| متخطى | 13 |
| فاشل | 0 |

> المتخطى يحتاج `FIN08_TEST_DATABASE_URL` وقاعدة PostgreSQL حية.

### 14.3 اختبارات التكامل

```bash
FIN08_TEST_DATABASE_URL="postgresql://USER:PASS@HOST:5432/DB" npm test
```

### 14.4 فجوات الاختبار

- لم تكتمل دورة تاجر–عميل كاملة على جهازين بعد كل تغييرات المتجر.
- لم يُختبر تجديد الجلسة تلقائياً عند `401` (غير منفذ).
- لم يُختبر استعادة النسخة الاحتياطية إنتاجياً.
- لم يُختبر اختراق حي أو وصول أفقي.
- لم تُختبر كل حالات الوسائط الكبيرة/الفيديو على أجهزة بطيئة.

---

## 15. البناء والإصدار

### 15.1 APK الاختباري

| البند | القيمة |
|---|---|
| المسار | `C:\Users\Zain\Downloads\maqwati-storefront-backend-20261204-debug.apk` |
| SHA256 | `a4a2f4b77edab34e72733f724f765bc8a7cd2adaedf09102c9042c41ea4455b9` |
| الحجم | `208,368,890` بايت |
| النوع | Debug متعدد المعماريات |
| الجهاز | `R3CMB083V1P` |
| الحالة | مثبت ويعمل |

> هذا APK **Debug** وليس إصدار متجر. لا يوجد توقيع إنتاجي أو `key.properties` في المستودع.

### 15.2 إعادة البناء

```bash
flutter clean
flutter pub get
flutter build apk --debug \
  --dart-define=MAQWATI_API_BASE_URL=https://YOUR-TEST-HOST
```

### 15.3 التحقق من APK

```bash
sha256sum app-debug.apk
adb install -r app-debug.apk
adb shell am start -n com.maqwati.qat_link/.MainActivity
```

---

## 16. البيئة الحية الحالية

| العنصر | القيمة |
|---|---|
| الرابط | `https://desktop-3jc03si.tail0e4691.ts.net` |
| الحاويات | `maqwatilink-api-1`, `maqwatilink-db-1`, `maqwati-identity-p0-identity-1`, `fin25-test-https-1` |
| قاعدة FIN08 | PostgreSQL 16 داخل `maqwatilink-db-1` |
| قاعدة الهوية | مستقلة داخل مشروع Identity |
| قاعدة FIN25 | مستقلة/معزولة |
| الخادم المالي | `F:\maqwatilink\server` |
| مصدر Identity | `F:\maqwati-identity-dev\server` |
| Caddy | `F:\maqwatilink-fin25\deploy\fin25\Caddyfile` |
| نسخة احتياطية | `server.backup-storefront-20261204-215835` |
| نسخة Caddy | `Caddyfile.bak.storefront-20261204-215835` |
| نسخة Identity | `server.backup-storefront-20261204-220958` |

> هذه مسارات جهاز المالك الحالي، وليست جزءاً من المستودع. استخدمها كمرجع تشغيلي فقط.

---

## 17. دليل النشر والتراجع

### 17.1 قبل النشر

1. تأكد من أنك على الفرع والـcommit الصحيح.
2. خذ نسخة احتياطية من قاعدة البيانات.
3. خذ نسخة احتياطية من `Caddyfile` و`.env` (بدون رفعها).
4. راجع الترحيلات الجديدة.
5. تأكد من أن `docker compose config` ينجح.

### 17.2 النشر

```bash
# 1) النسخ الاحتياطي
pg_dump "$DATABASE_URL" > backup-$(date +%Y%m%d-%H%M%S).dump

# 2) الترحيلات
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f server/sql/012_storefront.sql

# 3) إعادة بناء الخدمات
docker compose -f deploy/fin25/docker-compose.yml up -d --build
docker compose -f deploy/p0-identity/compose.yml up -d --build

# 4) Caddy
caddy validate --config deploy/fin25/Caddyfile
caddy reload --config deploy/fin25/Caddyfile

# 5) الفحص
curl -fsS https://YOUR-HOST/healthz
```

### 17.3 فحص ما بعد النشر

- `/healthz` = 200.
- طلبات storefront غير الموثقة = 401.
- تسجيل الدخول OTP يعمل.
- قراءة FIN08 تعمل.
- إنشاء/قراءة المتجر تعمل.
- الحجز التشغيلي يعمل ولا ينشئ ديناً.
- لا أخطاء 500 في السجلات.

### 17.4 التراجع

1. أوقف الكتابة المالية.
2. أعد الحاوية السابقة أو الصورة السابقة.
3. أعد `Caddyfile` من النسخة الاحتياطية.
4. لا تحذف الجداول الجديدة؛ الترحيلات additive.
5. أعد تشغيل الخدمات وتحقق من `/healthz`.
6. وثّق سبب التراجع والوقت.

---

## 18. النسخ الاحتياطي والاستعادة

### 18.1 النسخ

```bash
pg_dump --format=custom --file=qatlink-$(date +%Y%m%d-%H%M%S).dump "$DATABASE_URL"
pg_restore --list qatlink-*.dump | head
```

### 18.2 الاستعادة إلى قاعدة منفصلة

```bash
createdb qatlink_restore_test
pg_restore --dbname=qatlink_restore_test --clean --if-exists qatlink-*.dump
```

### 18.3 قواعد

- لا تختبر الاستعادة على قاعدة الإنتاج.
- تحقق من عدد الجداول والقيود بعد الاستعادة.
- احتفظ بالنسخ خارج جهاز التطبيق.
- سجّل RPO/RTO المستهدفين.
- لا ترفع النسخ إلى GitHub.

---

## 19. استكشاف الأخطاء

| المشكلة | السبب المحتمل | الحل |
|---|---|---|
| `Missing required configuration` | متغير بيئة ناقص | راجع `.env` الخاص بالخدمة |
| `401` على مسار مالي | توكن منتهٍ/دور خاطئ | أعد تسجيل الدخول، تحقق من JWT |
| `403` على OTP العام | `OTP_PUBLIC_REQUEST_ENABLED=false` | فعّله في بيئة الاختبار فقط |
| `503 Financial data unavailable` | API غير متاح أو صورة قديمة | أعد بناء/تشغيل `api` |
| المتجر لا يظهر للعميل | لا توجد علاقة `approved` | اعتمد العلاقة أولاً |
| `file too large` | تجاوز حد الوسائط | استخدم ملفاً أصغر |
| `Caddyfile input is not formatted` | تحذير تنسيق فقط | ليس خطأ، لكن يمكن `caddy fmt` |
| الجلسة تنتهي بعد 15 دقيقة | Access Token 900s بلا تجديد تلقائي | أعد الدخول أو نفّذ refresh |
| APK لا يتصل | `MAQWATI_API_BASE_URL` غير صحيح | أعد البناء بعنوان HTTPS صحيح |
| Norton/AVG يحذر | توقيع Debug | تحذير كاذب، استخدم «إلغاء» |

---

## 20. المخاطر والقيود

### 20.1 قيود حالية

1. **إطلاق إنتاجي:** غير جاهز.
2. **التحقق على جهازين:** لم يكتمل بعد كل تغييرات المتجر.
3. **تجديد الجلسة:** لا يوجد تجديد تلقائي عند `401`.
4. **QR:** مؤجل.
5. **المتجر في «اكتشف»:** شاشة تفاصيل المتجر العامة لم تُحدّث بالكامل.
6. **الوسائط:** Base64 في `jsonb`، وليس object storage.
7. **الأمان:** لا WAF، ولا rate limit موزع، ولا secret scanning في CI.
8. **النسخ الاحتياطي:** لا اختبار استعادة إنتاجي موثق.
9. **الإشعارات:** Push إنتاجي غير مكتمل.
10. **APK:** Debug فقط، بلا توقيع إنتاجي.

### 20.2 أولويات ما قبل الإنتاج

| الأولوية | المهمة |
|---|---|
| P0 | إكمال دورة تاجر–عميل على جهازين، بما فيها المتجر والحجز |
| P0 | إضافة تجديد تلقائي للجلسة عند 401 |
| P0 | اختبار استعادة النسخة الاحتياطية |
| P0 | تقييد مسارات FIN25 الإدارية + WAF/rate limit |
| P1 | فحص أسرار آلي في CI |
| P1 | إصلاح شاشة المتجر في «اكتشف» |
| P1 | نقل الوسائط إلى object storage |
| P1 | توقيع APK إنتاجي + متجر |
| P2 | QR وطلبات الارتباط |
| P2 | إشعارات Push إنتاجية |
| P2 | لوحة إدارة وتدقيق مركزي |

---

## 21. قائمة استلام المشروع

- [ ] استلام صلاحية الوصول إلى `github.com/overurdream-collab/Maqwati_link`.
- [ ] قراءة `README.md` وهذه الوثيقة.
- [ ] تثبيت Flutter 3.44.6 وNode 22 وPostgreSQL 16.
- [ ] تشغيل `flutter pub get` و`flutter test`.
- [ ] تشغيل `npm install` و`npm test` في `server/`.
- [ ] تجهيز ملفات `.env` محلياً من الأمثلة، دون رفعها.
- [ ] إنشاء قاعدة اختبار منفصلة.
- [ ] تطبيق الترحيلات بالترتيب.
- [ ] بناء APK بعنوان HTTPS تجريبي.
- [ ] اختبار OTP على جهاز حقيقي.
- [ ] اختبار تاجر + عميل + متجر + حجز.
- [ ] أخذ نسخة احتياطية والتحقق من الاستعادة.
- [ ] مراجعة المخاطر المفتوحة قبل أي إطلاق.

---

## 22. خريطة الوثائق

| الوثيقة | المحتوى |
|---|---|
| `README.md` | نظرة عامة وروابط |
| `docs/INDEX_AR.md` | فهرس الوثائق |
| `docs/END_TO_END_ACCEPTANCE_REPORT_AR.md` | تقرير القبول التفصيلي |
| `docs/SECURITY_RELEASE_ASSESSMENT_AR.md` | تقييم الأمن |
| `docs/FIN08_BACKEND_IMPLEMENTATION_AR.md` | خادم FIN08 |
| `docs/FIN13_UNIFIED_LEDGER_AR.md` | الدفتر الموحد |
| `docs/FIN15_AMOUNT_AMENDMENTS_AR.md` | تعديل المبالغ |
| `docs/FIN16_CREDIT_LIMITS_AR.md` | حدود الائتمان |
| `docs/FIN17_PAYMENT_ALLOCATIONS_AR.md` | تخصيص الدفعات |
| `docs/FIN19_PRODUCTION_ROLLOUT_AR.md` | النشر والحماية |
| `docs/APPROVED_BOOKING_ACCESS_DAILY_DEBT_RATINGS_AR.md` | الحجوزات |
| `docs/UNIFIED_MERCHANT_CUSTOMER_UX_SPEC_AR_2026-11-17.md` | مواصفة الواجهات |
| `server/README_AR.md` | تشغيل الخادم |
| `deploy/fin25/README.md` | نشر FIN25 |
| `deploy/p0-identity/README_AR.md` | نشر Identity |

---

## 23. جهة الاتصال والمسؤولية

| الدور | الجهة |
|---|---|
| المالك/المنظمة | `overurdream-collab` |
| المستودع | `Maqwati_link` |
| بيئة الاختبار | جهاز المالك + Tailscale |
| مسؤول النشر | المالك أو من يفوضه |

> قبل أي إطلاق عام: يجب اعتماد هذه الوثيقة، وتحديثها بعد كل تغيير كبير، وإرفاق دليل اختبار جديد.

---

**نهاية وثيقة التسليم.**


</details>
