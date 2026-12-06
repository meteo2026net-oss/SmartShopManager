# قاعدة البيانات المحلية والعمل دون اتصال

يستخدم التطبيق SQLite عبر sqflite لتخزين البيانات التشغيلية محلياً. هذه قاعدة محلية لكل جهاز وليست قاعدة الشركة المركزية.

## الجداول الأساسية
- companies / branches / app_users: نطاق الشركة والفروع والمستخدمون.
- products / warehouses / stock_movements: كتالوج المنتجات ودفتر حركات المخزون.
- sales / sale_lines: الفواتير وبنودها.
- repair_orders / repair_events: أوامر الصيانة وسجل انتقالات الحالة.
- sync_outbox: طابور تغييرات ينتظر المزامنة.
- file_attachments: بيانات وصفية للمرفقات ومعرّف Drive بعد الرفع.

## مبادئ البيانات
- تخزن المبالغ بوحدات العملة الصغرى كأعداد صحيحة لتجنب أخطاء الكسور العشرية.
- لا يحفظ الرصيد كحقل قابل للتعديل؛ يستنتج من حركات المخزون.
- لكل فاتورة رقم فريد داخل الشركة.
- يجب تنفيذ العمليات المالية وحركات المخزون ضمن معاملات ذرية.
- لا تعد بيانات الجهاز موثوقة للخادم؛ يعيد الخادم التحقق من الصلاحيات والأرصدة والأسعار.
- لا تُرفع ملفات SQLite الخام إلى Drive باعتبارها مزامنة معاملات؛ Drive مخصص للمرفقات والنسخ الاحتياطية المشفرة.
- يحتاج تعدد الأجهزة إلى API مركزي، وسياسة تعارضات، ومفاتيح idempotency، ومصادقة وعزل tenant على الخادم.

## حدود الإصدار الحالي
تم إعداد مخطط SQLite المحلي فقط. لم تنفذ بعد خدمات CRUD، أو المزامنة، أو الخادم المركزي، أو استعادة النسخ الاحتياطية.


## One-way outbox push

The app exposes a manual sync screen from the API dashboard. It asks the user to select the local SQLite company that corresponds to the currently authenticated remote company. It pushes pending branch, warehouse, product, stock receipt, sale, and repair-ticket events in insertion order. Client-generated entity IDs and idempotency keys make retries safe for supported creates and stock/payment events.

For offline sales with a recorded paid amount, choose a remote cash account so the receipt can be posted after the invoice. If that account is not selected, the invoice may sync and post while its payment event remains pending for retry.

Current limitations: no remote-to-local pull, no field-level conflict resolution, no local customer/supplier identity mapping, and no purchase-order outbox support. Treat the feature as one-way synchronization for the listed event types, not full offline-first replication.
