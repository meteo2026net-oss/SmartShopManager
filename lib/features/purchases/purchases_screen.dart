// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/contacts_repository.dart';
import '../../core/database/products_repository.dart';
import '../../core/database/purchase_orders_repository.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({required this.companyId, required this.currencyCode, super.key});
  final String companyId;
  final String currencyCode;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  final _ordersRepository = PurchaseOrdersRepository();
  final _contactsRepository = ContactsRepository();
  final _productsRepository = ProductsRepository();
  late Future<List<Map<String, Object?>>> _orders;

  @override
  void initState() {
    super.initState();
    _orders = _ordersRepository.listPurchaseOrders(companyId: widget.companyId);
  }

  void _refresh() => setState(() => _orders = _ordersRepository.listPurchaseOrders(companyId: widget.companyId));

  Future<void> _createOrder() async {
    final data = await Future.wait([
      _contactsRepository.listSuppliers(companyId: widget.companyId),
      _productsRepository.list(widget.companyId),
      _productsRepository.listBranches(widget.companyId),
    ]);
    if (!mounted) return;
    final suppliers = data[0];
    final products = data[1];
    final branches = data[2];
    if (suppliers.isEmpty || products.isEmpty || branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يلزم وجود مورد ومنتج وفرع نشط قبل إنشاء أمر شراء')));
      return;
    }
    String supplierId = suppliers.first['id']! as String;
    String productId = products.first['id']! as String;
    String branchId = branches.first['id']! as String;
    var warehouses = await _productsRepository.listWarehouses(companyId: widget.companyId, branchId: branchId);
    if (!mounted) return;
    String? warehouseId = warehouses.isEmpty ? null : warehouses.first['id']! as String;
    final number = TextEditingController(text: 'PO-${DateTime.now().millisecondsSinceEpoch}');
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController(text: '0');
    final notes = TextEditingController();
    final draft = await showDialog<_PurchaseDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إنشاء أمر شراء'),
          content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: number, decoration: const InputDecoration(labelText: 'رقم أمر الشراء')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: supplierId, decoration: const InputDecoration(labelText: 'المورد'),
              items: suppliers.map((s) => DropdownMenuItem(value: s['id']! as String, child: Text(s['name'].toString()))).toList(),
              onChanged: (v) => setDialogState(() => supplierId = v ?? supplierId),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: branchId, decoration: const InputDecoration(labelText: 'فرع الاستلام'),
              items: branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(),
              onChanged: (v) async {
                if (v == null) return;
                final next = await _productsRepository.listWarehouses(companyId: widget.companyId, branchId: v);
                setDialogState(() { branchId = v; warehouses = next; warehouseId = next.isEmpty ? null : next.first['id']! as String; });
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: warehouseId, decoration: const InputDecoration(labelText: 'المستودع'),
              items: warehouses.map((w) => DropdownMenuItem(value: w['id']! as String, child: Text(w['name'].toString()))).toList(),
              onChanged: (v) => setDialogState(() => warehouseId = v),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: productId, decoration: const InputDecoration(labelText: 'المنتج'),
              items: products.map((p) => DropdownMenuItem(value: p['id']! as String, child: Text(p['name'].toString()))).toList(),
              onChanged: (v) => setDialogState(() => productId = v ?? productId),
            ),
            const SizedBox(height: 10),
            TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية المطلوبة')),
            const SizedBox(height: 10),
            TextField(controller: unitCost, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'تكلفة الوحدة (أصغر وحدة نقدية)')),
            const SizedBox(height: 10),
            TextField(controller: notes, decoration: const InputDecoration(labelText: 'ملاحظات')),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              final count = int.tryParse(quantity.text.trim());
              final cost = int.tryParse(unitCost.text.trim());
              if (number.text.trim().isEmpty || warehouseId == null || count == null || count <= 0 || cost == null || cost < 0) return;
              Navigator.pop(ctx, _PurchaseDraft(number.text.trim(), supplierId, productId, branchId, warehouseId!, count, cost, notes.text.trim()));
            }, child: const Text('إنشاء الأمر')),
          ],
        ),
      )),
    );
    number.dispose(); quantity.dispose(); unitCost.dispose(); notes.dispose();
    if (draft == null || !mounted) return;
    try {
      await _ordersRepository.createPurchaseOrder(
        id: const Uuid().v4(),
        companyId: widget.companyId,
        branchId: draft.branchId,
        warehouseId: draft.warehouseId,
        supplierId: draft.supplierId,
        orderNumber: draft.number,
        currencyCode: widget.currencyCode,
        lines: [PurchaseOrderLineDraft(productId: draft.productId, quantity: draft.quantity, unitCostMinor: draft.unitCostMinor)],
        notes: draft.notes,
      );
      if (mounted) { _refresh(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إنشاء أمر الشراء'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء الأمر: $error')));
    }
  }

  Future<void> _receive(Map<String, Object?> order) async {
    final lines = await _ordersRepository.getPurchaseOrderLines(companyId: widget.companyId, purchaseOrderId: order['id']! as String);
    if (!mounted || lines.isEmpty) return;
    final line = lines.first;
    final remaining = (line['quantity_ordered'] as int) - (line['quantity_received'] as int);
    if (remaining <= 0) return;
    final quantity = TextEditingController(text: remaining.toString());
    final count = await showDialog<int>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('استلام أمر ${order['order_number']}'),
          content: TextField(controller: quantity, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'الكمية المتبقية: $remaining')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              final value = int.tryParse(quantity.text.trim());
              if (value == null || value <= 0 || value > remaining) return;
              Navigator.pop(ctx, value);
            }, child: const Text('تأكيد الاستلام')),
          ],
        ),
      ),
    );
    quantity.dispose();
    if (count == null || !mounted) return;
    try {
      final status = await _ordersRepository.receivePurchaseOrder(
        companyId: widget.companyId,
        purchaseOrderId: order['id']! as String,
        receivedNowByProduct: {line['product_id']! as String: count},
      );
      if (mounted) { _refresh(); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم تسجيل الاستلام — الحالة: $status'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الاستلام: $error')));
    }
  }

  String _status(String value) => switch (value) {
    'ordered' => 'بانتظار الاستلام',
    'partially_received' => 'استلام جزئي',
    'received' => 'مكتمل الاستلام',
    'cancelled' => 'ملغى',
    _ => value,
  };

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('المشتريات وأوامر التوريد')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _createOrder, icon: const Icon(Icons.add), label: const Text('أمر شراء')),
      body: FutureBuilder<List<Map<String, Object?>>>(future: _orders, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text('تعذر تحميل أوامر الشراء: ${snapshot.error}'));
        final orders = snapshot.data ?? [];
        if (orders.isEmpty) return const Center(child: Text('لا توجد أوامر شراء بعد.'));
        return RefreshIndicator(
          onRefresh: () async { final future = _ordersRepository.listPurchaseOrders(companyId: widget.companyId); setState(() => _orders = future); await future; },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), itemCount: orders.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final order = orders[index];
              final status = order['status'].toString();
              return Card(child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.local_shipping_outlined)),
                title: Text(order['order_number'].toString()),
                subtitle: Text('${_status(status)} • الإجمالي: ${order['subtotal_minor']} ${order['currency_code']}'),
                trailing: status == 'ordered' || status == 'partially_received'
                    ? IconButton(tooltip: 'استلام البضاعة', onPressed: () => _receive(order), icon: const Icon(Icons.inventory_rounded))
                    : const Icon(Icons.check_circle_outline),
              ));
            },
          ),
        );
      }),
    ),
  );
}

class _PurchaseDraft {
  const _PurchaseDraft(this.number, this.supplierId, this.productId, this.branchId, this.warehouseId, this.quantity, this.unitCostMinor, this.notes);
  final String number, supplierId, productId, branchId, warehouseId, notes;
  final int quantity, unitCostMinor;
}
