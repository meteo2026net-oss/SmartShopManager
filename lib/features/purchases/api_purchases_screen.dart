// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiPurchasesScreen extends StatefulWidget {
  const ApiPurchasesScreen({required this.api, required this.companyId, super.key});

  final ApiClient api;
  final String companyId;

  @override
  State<ApiPurchasesScreen> createState() => _ApiPurchasesScreenState();
}

class _ApiPurchasesScreenState extends State<ApiPurchasesScreen> {
  late Future<_PurchaseData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_PurchaseData> _load() async {
    final values = await Future.wait([
      widget.api.get('/api/v1/purchases', companyId: widget.companyId),
      widget.api.get('/api/v1/contacts?contact_type=supplier', companyId: widget.companyId),
      widget.api.get('/api/v1/warehouses', companyId: widget.companyId),
      widget.api.get('/api/v1/products', companyId: widget.companyId),
    ]);
    return _PurchaseData(
      orders: (values[0] as List).cast<Map>(),
      suppliers: (values[1] as List).cast<Map>(),
      warehouses: (values[2] as List).cast<Map>(),
      products: (values[3] as List).cast<Map>(),
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _data = next);
    await next;
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _createOrder(_PurchaseData data) async {
    if (data.suppliers.isEmpty || data.warehouses.isEmpty || data.products.isEmpty) {
      _message('أضف مورداً ومستودعاً ومنتجاً أولاً');
      return;
    }
    final form = GlobalKey<FormState>();
    final number = TextEditingController(text: 'PO-${DateTime.now().millisecondsSinceEpoch}');
    final quantity = TextEditingController(text: '1');
    String supplierId = data.suppliers.first['id'].toString();
    String warehouseId = data.warehouses.first['id'].toString();
    String productId = data.products.first['id'].toString();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إنشاء أمر شراء'),
            content: SizedBox(
              width: 440,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextFormField(controller: number, decoration: const InputDecoration(labelText: 'رقم أمر الشراء'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
                    DropdownButtonFormField<String>(
                      value: supplierId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'المورد'),
                      items: data.suppliers.map((item) => DropdownMenuItem<String>(value: item['id'].toString(), child: Text(item['name'].toString()))).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => supplierId = v); },
                    ),
                    DropdownButtonFormField<String>(
                      value: warehouseId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'مستودع الاستلام'),
                      items: data.warehouses.map((item) => DropdownMenuItem<String>(value: item['id'].toString(), child: Text(item['name'].toString()))).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => warehouseId = v); },
                    ),
                    DropdownButtonFormField<String>(
                      value: productId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'المنتج'),
                      items: data.products.map((item) => DropdownMenuItem<String>(value: item['id'].toString(), child: Text('${item['name']} • ${item['sku']}'))).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => productId = v); },
                    ),
                    TextFormField(
                      controller: quantity,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'الكمية المطلوبة'),
                      validator: (v) { final n = double.tryParse((v ?? '').replaceAll(',', '.')); return n == null || n <= 0 ? 'أدخل كمية أكبر من صفر' : null; },
                    ),
                  ]),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(dialogContext, true); }, child: const Text('إنشاء')),
            ],
          ),
        ),
      ),
    );
    if (accepted == true) {
      try {
        final qty = double.parse(quantity.text.replaceAll(',', '.'));
        await widget.api.post('/api/v1/purchases', companyId: widget.companyId, body: {
          'order_number': number.text.trim(),
          'supplier_id': supplierId,
          'warehouse_id': warehouseId,
          'lines': [{'product_id': productId, 'quantity_ordered_milli': (qty * 1000).round()}],
        });
        await _refresh();
      } catch (error) {
        _message('تعذر إنشاء أمر الشراء: $error');
      }
    }
    number.dispose();
    quantity.dispose();
  }

  Future<void> _receive(Map order) async {
    final lines = (order['lines'] as List? ?? const []).cast<Map>();
    final remaining = lines.where((line) =>
      (line['quantity_ordered_milli'] as num).toInt() > (line['quantity_received_milli'] as num).toInt()
    ).map((line) => {
      'purchase_line_id': line['id'].toString(),
      'quantity_milli': (line['quantity_ordered_milli'] as num).toInt() - (line['quantity_received_milli'] as num).toInt(),
    }).toList();
    if (remaining.isEmpty) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد استلام المتبقي'),
          content: Text('سيتم استلام الكميات المتبقية من أمر الشراء ${order['order_number']} وإضافتها إلى رصيد المستودع.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('تأكيد الاستلام')),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/purchases/${order['id']}/receive', companyId: widget.companyId, body: {
          'idempotency_key': 'purchase-ui-${DateTime.now().microsecondsSinceEpoch}',
          'lines': remaining,
        });
        await _refresh();
      } catch (error) {
        _message('تعذر استلام المشتريات: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('المشتريات والاستلام'), actions: [
        IconButton(onPressed: _refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
      ]),
      body: FutureBuilder<_PurchaseData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('تعذر تحميل أوامر الشراء'),
              TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
            ]));
          }
          final data = snapshot.data!;
          final suppliers = {for (final s in data.suppliers) s['id'].toString(): s['name'].toString()};
          final warehouses = {for (final w in data.warehouses) w['id'].toString(): w['name'].toString()};
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  Expanded(child: Text('أوامر الشراء', style: Theme.of(context).textTheme.titleLarge)),
                  TextButton.icon(onPressed: () => _createOrder(data), icon: const Icon(Icons.add), label: const Text('أمر جديد')),
                ]),
                if (data.orders.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('لا توجد أوامر شراء بعد')))
                else
                  ...data.orders.map((order) {
                    final orderLines = (order['lines'] as List? ?? const []).cast<Map>();
                    final status = switch (order['status']) {
                      'received' => 'مستلم بالكامل',
                      'partial' => 'استلام جزئي',
                      'cancelled' => 'ملغى',
                      _ => 'بانتظار الاستلام',
                    };
                    final canReceive = order['status'] == 'ordered' || order['status'] == 'partial';
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(children: [
                          ListTile(
                            leading: const Icon(Icons.local_shipping_outlined),
                            title: Text(order['order_number'].toString()),
                            subtitle: Text('${suppliers[order['supplier_id'].toString()] ?? 'مورد'} • ${warehouses[order['warehouse_id'].toString()] ?? 'مستودع'} • $status'),
                            trailing: canReceive ? IconButton(onPressed: () => _receive(order), tooltip: 'استلام المتبقي', icon: const Icon(Icons.move_to_inbox_outlined)) : const Icon(Icons.verified_outlined, color: Colors.green),
                          ),
                          ...orderLines.map((line) {
                            final ordered = (line['quantity_ordered_milli'] as num).toInt();
                            final received = (line['quantity_received_milli'] as num).toInt();
                            return Padding(
                              padding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 8),
                              child: Row(children: [
                                Expanded(child: Text(line['description'].toString())),
                                Text('${_qty(received)} / ${_qty(ordered)}'),
                              ]),
                            );
                          }),
                        ]),
                      ),
                    );
                  }),
                const SizedBox(height: 90),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FutureBuilder<_PurchaseData>(
        future: _data,
        builder: (context, snapshot) => FloatingActionButton.extended(
          onPressed: snapshot.hasData ? () => _createOrder(snapshot.data!) : null,
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('أمر شراء'),
        ),
      ),
    ),
  );

  String _qty(int milli) {
    final value = milli / 1000;
    return value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(3);
  }
}

class _PurchaseData {
  const _PurchaseData({required this.orders, required this.suppliers, required this.warehouses, required this.products});
  final List<Map> orders;
  final List<Map> suppliers;
  final List<Map> warehouses;
  final List<Map> products;
}
