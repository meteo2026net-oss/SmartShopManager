// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiSalesScreen extends StatefulWidget {
  const ApiSalesScreen({required this.api, required this.companyId, super.key});
  final ApiClient api;
  final String companyId;

  @override
  State<ApiSalesScreen> createState() => _ApiSalesScreenState();
}

class _ApiSalesScreenState extends State<ApiSalesScreen> {
  late Future<List<dynamic>> _sales;
  late Future<List<dynamic>> _products;
  late Future<List<dynamic>> _warehouses;

  @override
  void initState() {
    super.initState();
    _sales = _loadSales();
    _products = _loadProducts();
    _warehouses = _loadWarehouses();
  }

  Future<List<dynamic>> _loadSales() async =>
      (await widget.api.get('/api/v1/sales', companyId: widget.companyId) as List).cast<dynamic>();

  Future<List<dynamic>> _loadProducts() async =>
      (await widget.api.get('/api/v1/products', companyId: widget.companyId) as List).cast<dynamic>();

  Future<List<dynamic>> _loadWarehouses() async =>
      (await widget.api.get('/api/v1/warehouses', companyId: widget.companyId) as List).cast<dynamic>();

  void _refresh() => setState(() {
        _sales = _loadSales();
        _products = _loadProducts();
        _warehouses = _loadWarehouses();
      });

  Future<void> _createDraft(List<dynamic> products, List<dynamic> warehouses) async {
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف المنتجات أولاً قبل إنشاء فاتورة')));
      return;
    }
    if (warehouses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أنشئ مستودعاً وأدخل رصيده قبل إنشاء فاتورة قابلة للاعتماد')));
      return;
    }
    final form = GlobalKey<FormState>();
    final invoice = TextEditingController(text: 'INV-${DateTime.now().millisecondsSinceEpoch}');
    final quantity = TextEditingController(text: '1');
    String? productId = (products.first as Map)['id'].toString();
    String? warehouseId = (warehouses.first as Map)['id'].toString();
    final discount = TextEditingController(text: '0');
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إنشاء فاتورة مسودة'),
          content: SizedBox(
            width: 440,
            child: Form(
              key: form,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextFormField(controller: invoice, decoration: const InputDecoration(labelText: 'رقم الفاتورة'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: warehouseId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'مستودع الخصم'),
                    items: warehouses.map((raw) {
                      final item = Map<String, dynamic>.from(raw as Map);
                      return DropdownMenuItem<String>(value: item['id'].toString(), child: Text(item['name'].toString()));
                    }).toList(),
                    onChanged: (value) => setDialogState(() => warehouseId = value),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: productId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'المنتج'),
                    items: products.map((raw) {
                      final item = Map<String, dynamic>.from(raw as Map);
                      return DropdownMenuItem<String>(value: item['id'].toString(), child: Text('${item['name']} • ${item['unit_price_minor']}'));
                    }).toList(),
                    onChanged: (value) => setDialogState(() => productId = value),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(controller: quantity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'الكمية'), validator: (v) {
                    final parsed = double.tryParse((v ?? '').replaceAll(',', '.'));
                    return parsed == null || parsed <= 0 ? 'أدخل كمية أكبر من صفر' : null;
                  }),
                  const SizedBox(height: 10),
                  TextFormField(controller: discount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الخصم بأصغر وحدة نقدية'), validator: (v) {
                    final parsed = int.tryParse(v ?? '');
                    return parsed == null || parsed < 0 ? 'أدخل خصماً صحيحاً' : null;
                  }),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if (form.currentState!.validate() && productId != null && warehouseId != null) {
                Navigator.pop(context, true);
              }
            }, child: const Text('حفظ المسودة')),
          ],
        ),
      )),
    );
    if (accepted == true && productId != null && warehouseId != null) {
      try {
        final qty = double.parse(quantity.text.replaceAll(',', '.'));
        await widget.api.post('/api/v1/sales', companyId: widget.companyId, body: {
          'invoice_number': invoice.text.trim(),
          'warehouse_id': warehouseId,
          'discount_minor': int.parse(discount.text),
          'lines': [{'product_id': productId, 'quantity_milli': (qty * 1000).round()}],
        });
        _refresh();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء الفاتورة: $error')));
      }
    }
    invoice.dispose();
    quantity.dispose();
    discount.dispose();
  }

  Future<void> _createReturn(Map<String, dynamic> sale) async {
    final warehouses = await _loadWarehouses();
    final accounts = (await widget.api.get('/api/v1/cash-accounts', companyId: widget.companyId) as List).cast<Map>();
    final existingReturns = (await widget.api.get('/api/v1/sales/${sale['id']}/returns', companyId: widget.companyId) as List).cast<Map>();
    if (!mounted) return;
    final returnedByLine = <String, int>{};
    for (final item in existingReturns) {
      for (final line in (item['lines'] as List? ?? const []).cast<Map>()) {
        final id = line['sale_line_id'].toString();
        returnedByLine.update(id, (value) => value + (line['quantity_milli'] as num).toInt(), ifAbsent: () => (line['quantity_milli'] as num).toInt());
      }
    }
    final eligibleLines = (sale['lines'] as List? ?? const []).cast<Map>().where((line) {
      final id = line['id'].toString();
      final sold = (line['quantity_milli'] as num).toInt();
      return sold > (returnedByLine[id] ?? 0);
    }).toList();
    if (eligibleLines.isEmpty || warehouses.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد كميات قابلة للإرجاع أو لا يوجد مستودع نشط')));
      return;
    }
    final form = GlobalKey<FormState>();
    final number = TextEditingController(text: 'RET-${DateTime.now().millisecondsSinceEpoch}');
    final reason = TextEditingController(text: 'مرتجع عميل');
    final quantity = TextEditingController(text: '1');
    final refund = TextEditingController(text: '0');
    String saleLineId = eligibleLines.first['id'].toString();
    String warehouseId = warehouses.first['id'].toString();
    String? cashAccountId = accounts.isEmpty ? null : accounts.first['id'].toString();
    String paymentMethod = 'cash';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('مرتجع الفاتورة ${sale['invoice_number']}'),
            content: SizedBox(
              width: 440,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextFormField(controller: number, decoration: const InputDecoration(labelText: 'رقم المرتجع'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
                    TextFormField(controller: reason, decoration: const InputDecoration(labelText: 'سبب الإرجاع'), validator: (v) => v == null || v.trim().length < 3 ? 'اكتب سبب الإرجاع' : null),
                    DropdownButtonFormField<String>(
                      value: saleLineId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'بند الفاتورة'),
                      items: eligibleLines.map((line) => DropdownMenuItem<String>(
                        value: line['id'].toString(),
                        child: Text('${line['description']} • ${line['quantity_milli']}'),
                      )).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => saleLineId = v); },
                    ),
                    TextFormField(
                      controller: quantity,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'الكمية المرتجعة'),
                      validator: (v) {
                        final parsed = double.tryParse((v ?? '').replaceAll(',', '.'));
                        final selected = eligibleLines.firstWhere((line) => line['id'].toString() == saleLineId);
                        final max = ((selected['quantity_milli'] as num).toInt() - (returnedByLine[saleLineId] ?? 0)) / 1000;
                        return parsed == null || parsed <= 0 || parsed > max ? 'الكمية المتاحة للإرجاع: $max' : null;
                      },
                    ),
                    DropdownButtonFormField<String>(
                      value: warehouseId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'مستودع إعادة الإدخال'),
                      items: warehouses.map((w) => DropdownMenuItem<String>(value: w['id'].toString(), child: Text(w['name'].toString()))).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => warehouseId = v); },
                    ),
                    TextFormField(
                      controller: refund,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'المبلغ النقدي المسترد (اختياري، بأصغر وحدة)'),
                      validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) < 0 ? 'أدخل مبلغاً صحيحاً' : null,
                    ),
                    if (accounts.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: cashAccountId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'حساب رد المبلغ'),
                        items: accounts.map((a) => DropdownMenuItem<String>(value: a['id'].toString(), child: Text(a['name'].toString()))).toList(),
                        onChanged: (v) => setDialogState(() => cashAccountId = v),
                      ),
                    DropdownButtonFormField<String>(
                      value: paymentMethod,
                      decoration: const InputDecoration(labelText: 'طريقة رد المبلغ'),
                      items: const [
                        DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                        DropdownMenuItem(value: 'card', child: Text('بطاقة')),
                        DropdownMenuItem(value: 'bank', child: Text('تحويل مصرفي')),
                        DropdownMenuItem(value: 'other', child: Text('أخرى')),
                      ],
                      onChanged: (v) { if (v != null) setDialogState(() => paymentMethod = v); },
                    ),
                  ]),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(dialogContext, true); }, child: const Text('تسجيل المرتجع')),
            ],
          ),
        ),
      ),
    );
    if (accepted == true) {
      try {
        final qty = (double.parse(quantity.text.replaceAll(',', '.')) * 1000).round();
        final refundMinor = int.parse(refund.text);
        if (refundMinor > 0 && cashAccountId == null) {
          throw StateError('أنشئ حساباً نقدياً قبل تسجيل رد المبلغ');
        }
        await widget.api.post('/api/v1/sales/${sale['id']}/returns', companyId: widget.companyId, body: {
          'return_number': number.text.trim(),
          'warehouse_id': warehouseId,
          'reason': reason.text.trim(),
          'idempotency_key': 'sales-return-ui-${DateTime.now().microsecondsSinceEpoch}',
          'lines': [{'sale_line_id': saleLineId, 'quantity_milli': qty}],
          'refund_minor': refundMinor,
          'cash_account_id': refundMinor > 0 ? cashAccountId : null,
          'payment_method': paymentMethod,
        });
        _refresh();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تسجيل المرتجع: $error')));
      }
    }
    number.dispose();
    reason.dispose();
    quantity.dispose();
    refund.dispose();
  }

  Future<void> _post(String id) async {
    try {
      await widget.api.post('/api/v1/sales/$id/post', companyId: widget.companyId);
      _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر اعتماد الفاتورة: $error')));
    }
  }

  String _money(dynamic value) => ((value as num?) ?? 0).toString();

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('المبيعات والفواتير')),
          floatingActionButton: FutureBuilder<List<List<dynamic>>>(
            future: Future.wait([_products, _warehouses]),
            builder: (context, snapshot) => FloatingActionButton.extended(
              onPressed: snapshot.hasData ? () => _createDraft(snapshot.data![0], snapshot.data![1]) : null,
              icon: const Icon(Icons.add),
              label: const Text('فاتورة جديدة'),
            ),
          ),
          body: FutureBuilder<List<dynamic>>(
            future: _sales,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('تعذر تحميل الفواتير'),
                      TextButton(
                        onPressed: _refresh,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                );
              }
              final rows = snapshot.data ?? const [];
              if (rows.isEmpty) {
                return const Center(child: Text('لا توجد فواتير بعد'));
              }
              return RefreshIndicator(
                onRefresh: () async { final next = _loadSales(); setState(() => _sales = next); await next; },
                child: ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final sale = Map<String, dynamic>.from(rows[index] as Map);
                    final lines = (sale['lines'] as List? ?? const []).length;
                    final posted = sale['status'] == 'posted';
                    return Card(child: ListTile(
                      title: Text(sale['invoice_number'].toString()),
                      subtitle: Text('الإجمالي: ${_money(sale['total_minor'])} • البنود: $lines • الحالة: ${posted ? 'معتمدة' : 'مسودة'}'),
                      trailing: posted
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(onPressed: () => _createReturn(sale), tooltip: 'مرتجع', icon: const Icon(Icons.assignment_return_outlined)),
                              const Icon(Icons.verified_outlined, color: Colors.green),
                            ])
                          : TextButton(onPressed: () => _post(sale['id'].toString()), child: const Text('اعتماد')),
                    ));
                  },
                ),
              );
            },
          ),
        ),
      );
}
