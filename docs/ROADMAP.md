# خارطة الطريق وحالة التنفيذ

## المرحلة 0 — تأسيس المستودع
- [x] اعتماد اسم المستودع العام.
- [x] توثيق الرؤية والمعمارية الأولية.
- [x] وضع مخطط نطاق البيانات وخارطة الطريق.
- [x] إنشاء هيكل تطبيق Flutter وواجهة عربية RTL قابلة للتنقل (التحقق الآلي ما زال جارياً).
- [x] إعداد CI لتحليل Dart والاختبارات وبناء APK تجريبي.
- [x] تشغيل CI مكتمل بنجاح للالتزام b22f157 (تحليل واختبارات وبناء APK ورفع Artifact).

## المرحلة 1 — الأساس
- [x] إعداد Flutter والاعتماديات الأولية.
- [x] التنقل والثيم ودعم RTL والتعريب.
- [x] مخطط SQLite المحلي الأولي.
- [x] عمليات أولية لتسجيل الشركة والفرع والمنتج.
- [x] تسجيل الدخول الأولي وإدارة رمز جلسة JWT عبر API (تحتاج دورة الجلسة الإنتاجية إلى استكمال).
- [ ] الشركات والفروع والأدوار والصلاحيات.
- [x] ترحيل SQLite إلى الإصدار 3 لإضافة سجلات العملاء والموردين مع عزل company_id.
- [x] مستودع محلي لإنشاء العملاء والموردين واستعراضهم وأرشفتهم مع أحداث outbox.

## المرحلة 2 — التشغيل التجاري
- [x] مخطط المنتجات والمستودعات وحركات المخزون.
- [x] تسجيل استلام مخزون واحتساب الرصيد من دفتر الحركات.
- [x] نقطة بيع محلية أولية تنشئ فاتورة وتخصم المخزون ضمن معاملة ذرية.
- [x] إنشاء المستودعات وإدارة المخازن والاستعلام عن أرصدة المخزون من دفتر الحركات.
- [ ] واجهة تشغيل كاملة للمنتجات والباركود والجرد.
- [ ] شاشة فواتير ومدفوعات مكتملة مع المرتجعات والخصومات المعتمدة.
- [x] دليل الموردين المحلي (إنشاء/عرض/أرشفة).
- [x] مخطط أوامر الشراء وبنودها وسجل أحداثها مع ترحيل SQLite إلى الإصدار 4.
- [x] إنشاء أوامر الشراء والتحقق من المورد والفرع والمستودع والمنتجات ضمن الشركة.
- [x] استلام جزئي/كامل وربط الكميات المستلمة بحركات المخزون وطابور المزامنة.
- [x] اختبارات سياسة دورة الاستلام والتحقق من الكميات.
- [ ] واجهة أوامر الشراء والاستلام وربطها بواجهة الموردين.
- [x] قواعد انتقال حالات تحويل المخزون بين الفروع.
- [x] مخطط SQLite لتحويلات الفروع مع ترحيل قاعدة البيانات من الإصدار 1 إلى 2.
- [x] مستودع عمليات لتحويل المخزون: طلب واعتماد وصرف واستلام جزئي/كامل وسجل أحداث وطابور مزامنة محلي.
- [ ] تنفيذ شاشة التحويلات واعتمادها ومزامنتها واختبار تدفقها على SQLite فعلي.

## المرحلة 3 — الصيانة والمحاسبة
- [x] إنشاء أمر صيانة محلي وتسجيل سجل انتقالات الحالة.
- [x] فرض موافقة العميل قبل الانتقال من انتظار الموافقة إلى الإصلاح.
- [ ] واجهة استقبال الجهاز والصور والملحقات وعروض الأسعار وإسناد الفني.
- [ ] قطع الغيار والتكاليف والضمان والتسليم.
- [ ] الصناديق والمصروفات والديون والتقارير المالية.

## المرحلة 4 — التكامل والإصدار
- [x] تأسيس FastAPI وPostgreSQL وAlembic مع تسجيل الدخول وعضوية الشركة ونقاط API أولية.
- [x] سياسات PostgreSQL RLS أولية لعزل الفروع والمنتجات.
- [ ] نشر الخادم على بيئة مستضافة مع أسرار آمنة واختبارات RLS فعلية.
- [x] SQLite ومخطط طابور تغييرات محلي قابل لإعادة المحاولة.
- [ ] محرك المزامنة الفعلي وحل تعارضات الأجهزة وربط الوحدات المحلية بالخادم.
- [ ] Google Drive للمرفقات والنسخ الاحتياطية.
- [ ] الطباعة والتصدير PDF/Excel.
- [x] اختبارات أولية للخادم (تسجيل/دخول/عزل العضوية/المنتجات) وCI مستقل.
- [ ] اختبارات شاملة بين Flutter وPostgreSQL وبناء Android Release مهيأ بعنوان الخادم.
- [ ] توثيق التثبيت والنشر والاستعادة.

## معيار إعلان الإنجاز
لا توضع علامة مكتمل إلا بعد وجود تنفيذ في المستودع ودليل اختبار أو تحقق مناسب. لا يعتبر وجود الوثائق وحده إنجازاً وظيفياً.


## Backend domain APIs (in progress)

- [x] Tenant-scoped customers and suppliers API with archive support
- [x] Flutter customer and supplier screens backed by the API
- [x] Sales invoice draft/list/post API with integer minor-unit money and fractional quantity representation
- [x] Flutter sales invoice screen connected to the API
- [x] PostgreSQL RLS and composite tenant references for sales invoices and lines
- [x] Cloud warehouse registry and tenant-scoped append-only stock movement ledger with derived balances, idempotency keys, and negative-stock guard
- [x] Link invoice posting to a selected warehouse in one atomic transaction, with stock checks, row locks, and idempotent issue references
- [ ] Payment allocation, receipts, refunds, and customer balances
- [ ] Purchase orders, receiving, and supplier balances
- [ ] Repair workflow and parts usage
- [ ] Offline outbox, idempotency, retry, and conflict resolution
- [ ] Production PostgreSQL RLS integration tests and hosted deployment


- [x] Backend warehouse and stock ledger endpoints with tenant-isolation, idempotency, balance, and insufficient-stock tests (pending CI validation)

- [x] Flutter inventory screen connected to warehouse, balance, and movement APIs
- [x] Flutter sales flow selects a warehouse for invoice posting
- [ ] Payment receipts, cash accounts, customer balances, and returns workflow

- [x] Cash accounts, incoming/outgoing transaction ledger, customer receipts, and derived account/customer balances
- [ ] Supplier balances and purchase-order settlement
- [ ] Returns, refunds, and cash reversal workflow

- [x] Supplier purchase orders with partial/full receiving and atomic stock ledger integration
- [ ] Supplier balances and purchase invoice settlement

- [x] Repair tickets with lifecycle transitions and atomic spare-part stock consumption
- [ ] Repair labor billing, warranty claims, and service history attachments

- [x] Sales returns with stock restoration, return credit, and optional atomic cash refunds

- [x] Manual one-way outbox push for local branches, warehouses, products, stock receipts, sales, and repair tickets with retry-safe client IDs
- [ ] Bidirectional sync, contact/purchase event coverage, and field-level conflict resolution
