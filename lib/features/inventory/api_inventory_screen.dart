// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiInventoryScreen extends StatefulWidget {
  const ApiInventoryScreen({required this.api, required this.companyId, super.key});

  final ApiClient api;
  final String companyId;

  @override
  State<ApiInventoryScreen> createState() => _ApiInventoryScreenState();
}

class _ApiInventoryScreenState extends State<ApiInventoryScreen> {
  late Future<_InventoryData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_InventoryData> _load() async {
    final results = await Future.wait([
      widget.api.get('/api/v1/warehouses', companyId: widget.companyId),
      widget.api.get('/api/v1/products', companyId: widget.companyId),
      widget.api.get('/api/v1/inventory/balances', companyId: widget.companyId),
      widget.api.get('/api/v1/inventory/movements?limit=50', companyId: widget.companyId),
    ]);
    return _InventoryData(
      warehouses: (results[0] as List).cast<Map>(),
      products: (results[1] as List).cast<Map>(),
      balances: (results[2] as List).cast<Map>(),
      movements: (results[3] as List).cast<Map>(),
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _data = next);
    await next;
  }

  Future<void> _createWarehouse() async {
    final form = GlobalKey<FormState>();
    final code = TextEditingController();
    final name = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة مستودع'),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: code,
                  decoration: const InputDecoration(labelText: 'رمز المستودع'),
                  validator: (value) => value == null || value.trim().length < 2 ? 'أدخل رمزاً من حرفين على الأقل' : null,
                ),
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'اسم المستودع'),
                  validator: (value) => value == null || value.trim().length < 2 ? 'أدخل اسم المستودع' : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(dialogContext, true);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/warehouses', companyId: widget.companyId, body: {
          'code': code.text.trim(),
          'name': name.text.trim(),
        });
        await _refresh();
      } catch (error) {
        _message('تعذر إنشاء المستودع: $error');
      }
    }
    code.dispose();
    name.dispose();
  }

  Future<void> _recordMovement(_InventoryData data) async {
    if (data.warehouses.isEmpty || data.products.isEmpty) {
      _message('أضف مستودعاً ومنتجاً أولاً');
      return;
    }
    final form = GlobalKey<FormState>();
    String warehouseId = data.warehouses.first['id'].toString();
    String productId = data.products.first['id'].toString();
    String movementType = 'receipt';
    final quantity = TextEditingController(text: '1');
    final reference = TextEditingController();
    final notes = TextEditingController();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل حركة مخزون'),
            content: SizedBox(
              width: 440,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        value: warehouseId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'المستودع'),
                        items: data.warehouses.map((item) => DropdownMenuItem<String>(
                          value: item['id'].toString(),
                          child: Text(item['name'].toString()),
                        )).toList(),
                        onChanged: (value) { if (value != null) setDialogState(() => warehouseId = value); },
                      ),
                      DropdownButtonFormField<String>(
                        value: productId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'المنتج'),
                        items: data.products.map((item) => DropdownMenuItem<String>(
                          value: item['id'].toString(),
                          child: Text('${item['name']} • ${item['sku']}'),
                        )).toList(),
                        onChanged: (value) { if (value != null) setDialogState(() => productId = value); },
                      ),
                      DropdownButtonFormField<String>(
                        value: movementType,
                        decoration: const InputDecoration(labelText: 'نوع الحركة'),
                        items: const [
                          DropdownMenuItem(value: 'receipt', child: Text('استلام وارد')),
                          DropdownMenuItem(value: 'issue', child: Text('صرف')),
                          DropdownMenuItem(value: 'return', child: Text('مرتجع وارد')),
                          DropdownMenuItem(value: 'adjustment', child: Text('تسوية')),
                        ],
                        onChanged: (value) { if (value != null) setDialogState(() => movementType = value); },
                      ),
                      TextFormField(
                        controller: quantity,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'الكمية بالوحدات'),
                        validator: (value) {
                          final parsed = double.tryParse((value ?? '').replaceAll(',', '.'));
                          return parsed == null || parsed <= 0 ? 'أدخل كمية أكبر من صفر' : null;
                        },
                      ),
                      TextFormField(controller: reference, decoration: const InputDecoration(labelText: 'المرجع (اختياري)')),
                      TextFormField(controller: notes, decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)')),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  if (form.currentState!.validate()) Navigator.pop(dialogContext, true);
                },
                child: const Text('تسجيل الحركة'),
              ),
            ],
          ),
        ),
      ),
    );

    if (accepted == true) {
      try {
        final parsed = double.parse(quantity.text.replaceAll(',', '.'));
        final milli = (parsed * 1000).round();
        final signed = movementType == 'issue' ? -milli : milli;
        await widget.api.post('/api/v1/inventory/movements', companyId: widget.companyId, body: {
          'warehouse_id': warehouseId,
          'product_id': productId,
          'quantity_delta_milli': signed,
          'movement_type': movementType,
          'reference': reference.text.trim().isEmpty ? null : reference.text.trim(),
          'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
          'idempotency_key': 'ui-${DateTime.now().microsecondsSinceEpoch}',
        });
        await _refresh();
      } catch (error) {
        _message('تعذر تسجيل الحركة: $error');
      }
    }
    quantity.dispose();
    reference.dispose();
    notes.dispose();
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('المخزون والمستودعات'),
        actions: [IconButton(onPressed: _refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<_InventoryData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('تعذر تحميل بيانات المخزون'),
              TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
            ]));
          }
          final data = snapshot.data!;
          final warehouses = {for (final item in data.warehouses) item['id'].toString(): item['name'].toString()};
          final products = {for (final item in data.products) item['id'].toString(): item['name'].toString()};
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  Expanded(child: _MetricCard(label: 'المستودعات', value: data.warehouses.length.toString(), icon: Icons.warehouse_outlined)),
                  const SizedBox(width: 8),
                  Expanded(child: _MetricCard(label: 'الأصناف', value: data.products.length.toString(), icon: Icons.inventory_2_outlined)),
                ]),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: Text('أرصدة المخزون', style: Theme.of(context).textTheme.titleLarge)),
                  TextButton.icon(onPressed: _createWarehouse, icon: const Icon(Icons.add), label: const Text('مستودع')),
                ]),
                if (data.balances.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('لا توجد حركات مخزون بعد. أضف مستودعاً ثم سجّل حركة استلام لبدء الأرصدة.')))
                else
                  ...data.balances.map((row) {
                    final warehouseName = warehouses[row['warehouse_id'].toString()] ?? 'مستودع غير معروف';
                    final productName = products[row['product_id'].toString()] ?? 'منتج غير معروف';
                    final milli = (row['quantity_milli'] as num?)?.toInt() ?? 0;
                    return Card(child: ListTile(
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: Text(productName),
                      subtitle: Text(warehouseName),
                      trailing: Text(_quantity(milli), style: Theme.of(context).textTheme.titleMedium),
                    ));
                  }),
                const SizedBox(height: 20),
                Text('آخر حركات المخزون', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                if (data.movements.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد حركات مسجلة')))
                else
                  ...data.movements.map((movement) {
                    final productName = products[movement['product_id'].toString()] ?? 'منتج غير معروف';
                    final warehouseName = warehouses[movement['warehouse_id'].toString()] ?? 'مستودع غير معروف';
                    final milli = (movement['quantity_delta_milli'] as num?)?.toInt() ?? 0;
                    final type = switch (movement['movement_type']) {
                      'receipt' => 'استلام',
                      'issue' => 'صرف',
                      'return' => 'مرتجع',
                      _ => 'تسوية',
                    };
                    return Card(child: ListTile(
                      leading: Icon(milli < 0 ? Icons.south_west : Icons.north_east),
                      title: Text('$type • $productName'),
                      subtitle: Text('$warehouseName • ${movement['reference'] ?? 'بدون مرجع'}'),
                      trailing: Text(_quantity(milli), style: Theme.of(context).textTheme.titleSmall),
                    ));
                  }),
                const SizedBox(height: 90),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FutureBuilder<_InventoryData>(
        future: _data,
        builder: (context, snapshot) => FloatingActionButton.extended(
          onPressed: snapshot.hasData ? () => _recordMovement(snapshot.data!) : null,
          icon: const Icon(Icons.swap_vert),
          label: const Text('حركة مخزون'),
        ),
      ),
    ),
  );

  String _quantity(int milli) {
    final value = milli / 1000;
    return value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(3);
  }
}

class _InventoryData {
  const _InventoryData({required this.warehouses, required this.products, required this.balances, required this.movements});
  final List<Map> warehouses;
  final List<Map> products;
  final List<Map> balances;
  final List<Map> movements;
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(children: [
        Icon(icon, size: 28),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: Theme.of(context).textTheme.titleLarge),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ]),
    ),
  );
}
