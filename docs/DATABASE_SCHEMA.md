# مخطط البيانات الأولي

هذا مخطط نطاق مبدئي؛ يجب تحويله إلى migrations واختبار القيود قبل اعتباره مخططاً إنتاجياً.

## الهوية والهيكل
- companies(id, name, base_currency, timezone, status)
- branches(id, company_id, name, code, address, status)
- users(id, auth_subject, display_name, email, status)
- company_memberships(id, company_id, user_id, role_id, status)
- roles(id, company_id, name)
- permissions(id, code, description)
- role_permissions(role_id, permission_id)

## المنتجات والمخزون
- categories(id, company_id, name, parent_id)
- products(id, company_id, sku, barcode, name, category_id, track_serial, warranty_days)
- warehouses(id, company_id, branch_id, name)
- stock_balances(id, company_id, warehouse_id, product_id, quantity)
- stock_movements(id, company_id, branch_id, warehouse_id, product_id, quantity_delta, movement_type, reference_id, created_by, created_at)
- product_serials(id, company_id, product_id, serial_number, status, warehouse_id)

## المبيعات والمشتريات
- customers(id, company_id, name, phone)
- suppliers(id, company_id, name, phone)
- sales(id, company_id, branch_id, invoice_number, customer_id, status, subtotal, discount, total, created_by, created_at)
- sale_items(id, sale_id, product_id, quantity, unit_price, discount)
- sale_payments(id, sale_id, method, amount, reference)
- purchases(id, company_id, branch_id, supplier_id, reference_number, status, total)
- purchase_items(id, purchase_id, product_id, quantity, unit_cost)

## تحويلات الفروع
- stock_transfers(id, company_id, source_branch_id, destination_branch_id, status, created_by, approved_by, shipped_at, received_at)
- stock_transfer_items(id, transfer_id, product_id, quantity_sent, quantity_received)

## الصيانة
- repair_orders(id, company_id, intake_branch_id, service_branch_id, customer_id, ticket_number, device_type, brand, model, serial_number, reported_issue, condition_notes, status, assigned_technician_id, estimate_total, final_total, received_at, delivered_at)
- repair_order_parts(id, repair_order_id, product_id, quantity, unit_cost, sale_price)
- repair_status_history(id, repair_order_id, old_status, new_status, changed_by, note, created_at)
- repair_attachments(id, repair_order_id, drive_file_id, mime_type, created_at)

## الحسابات والرقابة
- cash_registers(id, company_id, branch_id, name, currency)
- financial_transactions(id, company_id, branch_id, cash_register_id, transaction_type, amount, currency, reference_type, reference_id, created_by, created_at)
- expenses(id, company_id, branch_id, category, amount, currency, note, created_by)
- audit_logs(id, company_id, actor_id, action, entity_type, entity_id, metadata, created_at)
- file_objects(id, company_id, drive_file_id, storage_type, mime_type, size_bytes, checksum, created_by)

## قيود أساسية
- فريد: (company_id, branch_id, invoice_number) للفواتير.
- فريد: (company_id, sku) للرمز الداخلي، و(serial_number) ضمن سياسة الشركة.
- لا تقبل كميات سالبة إلا إذا سمحت سياسة مخزون محددة بذلك.
- لا تحذف الحركات المالية أو حركات المخزون؛ تصحح بقيود عكسية موثقة.
- يجب أن يتحقق الخادم من انتماء كل مرجع إلى الشركة نفسها.


## الإصدار 3 — جهات الاتصال

- `customers`: سجل العملاء مرتبط بالشركة، مع الاسم والهاتف والبريد والعنوان والرقم الضريبي والملاحظات وحالة الأرشفة.
- `suppliers`: سجل الموردين بالحقول نفسها.
- فهارس بحث حسب الشركة والاسم.
- ترحيل `onUpgrade` من الإصدار 2 إلى 3، مع إنشاء الجداول نفسها عند تثبيت جديد.
- عمليات الإنشاء والأرشفة تكتب أحداثاً في `sync_outbox` ضمن المعاملة نفسها.


## الإصدار 4 — أوامر الشراء

- `purchase_orders`: رأس أمر الشراء مرتبط بالشركة والفرع والمستودع والمورد، مع رقم فريد داخل الشركة وحالة الطلب والعملة والإجمالي.
- `purchase_order_lines`: منتج واحد لكل بند في الأمر، الكمية المطلوبة والمستلمة وتكلفة الوحدة، مع قيود تمنع الكميات غير الصالحة أو الاستلام فوق المطلوب.
- `purchase_order_events`: سجل انتقالات الحالة.
- الاستلام لا يضيف مخزوناً عند إنشاء الأمر؛ تضاف حركة مخزون موجبة فقط عند تسجيل الاستلام الفعلي، داخل المعاملة نفسها التي تحدث كميات البنود وتسجل outbox.
- ترحيل `onUpgrade` من الإصدارات السابقة إلى 4، وإضافة الجداول نفسها عند إنشاء قاعدة جديدة.
