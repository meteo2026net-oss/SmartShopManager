// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/products_repository.dart';
import '../../core/database/store_repository.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({required this.companyId, super.key});
  final String companyId;
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _repository = ProductsRepository();
  final _store = StoreRepository();
  final _search = TextEditingController();
  late Future<List<Map<String, Object?>>> _products;

  @override
  void initState() {
    super.initState();
    _products = _repository.list(widget.companyId);
    _search.addListener(() => setState(() {}));
  }
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  void _refresh() => setState(() => _products = _repository.list(widget.companyId));

  Future<void> _addProduct() async {
    final form = GlobalKey<FormState>();
    final sku = TextEditingController();
    final name = TextEditingController();
    final barcode = TextEditingController();
    final price = TextEditingController(text: '0');
    final cost = TextEditingController(text: '0');
    bool trackSerial = false;
    final saved = await showDialog<ProductDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة منتج'),
          content: SizedBox(width: 440, child: Form(key: form, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            _field(sku, 'رمز المنتج SKU', required: true),
            _field(name, 'اسم المنتج', required: true),
            _field(barcode, 'الباركود'),
            _field(price, 'سعر البيع (أصغر وحدة نقدية)', required: true, numeric: true),
            _field(cost, 'سعر التكلفة (أصغر وحدة نقدية)', required: true, numeric: true),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: trackSerial, onChanged: (v) => setDialogState(() => trackSerial = v ?? false), title: const Text('تتبع الرقم التسلسلي / IMEI')),
          ])))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if (!form.currentState!.validate()) return;
              final unit = int.tryParse(price.text.trim()), buy = int.tryParse(cost.text.trim());
              if (unit == null || buy == null || unit < 0 || buy < 0) return;
              Navigator.pop(ctx, ProductDraft(id: const Uuid().v4(), companyId: widget.companyId, sku: sku.text.trim(), name: name.text.trim(), barcode: barcode.text.trim(), unitPriceMinor: unit, costPriceMinor: buy, trackSerial: trackSerial));
            }, child: const Text('حفظ المنتج')),
          ],
        ),
      )),
    );
    for (final controller in [sku, name, barcode, price, cost]) { controller.dispose(); }
    if (saved == null || !mounted) return;
    try {
      await _repository.create(saved);
      if (mounted) { _refresh(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إضافة المنتج'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر حفظ المنتج: $error')));
    }
  }

  Widget _field(TextEditingController controller, String label, {bool required = false, bool numeric = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: controller,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      validator: (value) {
        if (required && (value == null || value.trim().isEmpty)) return 'هذا الحقل مطلوب';
        if (numeric && value != null && int.tryParse(value.trim()) == null) return 'أدخل رقماً صحيحاً';
        return null;
      },
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
    ),
  );

  Future<void> _archive(Map<String, Object?> product) async {
    try {
      await _repository.archive(companyId: widget.companyId, productId: product['id']! as String);
      _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت أرشفة المنتج: $error')));
    }
  }

  Future<void> _receiveStock(Map<String, Object?> product) async {
    final branches = await _repository.listBranches(widget.companyId);
    if (!mounted) return;
    if (branches.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف فرعاً قبل تسجيل المخزون'))); return; }
    String branchId = branches.first['id']! as String;
    var warehouses = await _repository.listWarehouses(companyId: widget.companyId, branchId: branchId);
    if (!mounted) return;
    String? warehouseId = warehouses.isEmpty ? null : warehouses.first['id']! as String;
    final quantity = TextEditingController();
    final reference = TextEditingController(text: 'OPEN-${DateTime.now().millisecondsSinceEpoch}');
    final result = await showDialog<_StockDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('إضافة رصيد: ${product['name']}'),
          content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: branchId, decoration: const InputDecoration(labelText: 'الفرع'),
              items: branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(),
              onChanged: (value) async {
                if (value == null) return;
                final next = await _repository.listWarehouses(companyId: widget.companyId, branchId: value);
                setDialogState(() { branchId = value; warehouses = next; warehouseId = next.isEmpty ? null : next.first['id']! as String; });
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: warehouseId, decoration: const InputDecoration(labelText: 'المستودع'),
              items: warehouses.map((w) => DropdownMenuItem(value: w['id']! as String, child: Text(w['name'].toString()))).toList(),
              onChanged: (value) => setDialogState(() => warehouseId = value),
            ),
            const SizedBox(height: 10),
            TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية المستلمة')),
            const SizedBox(height: 10),
            TextField(controller: reference, decoration: const InputDecoration(labelText: 'مرجع الحركة')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              final count = int.tryParse(quantity.text.trim());
              if (warehouseId == null || count == null || count <= 0 || reference.text.trim().isEmpty) return;
              Navigator.pop(ctx, _StockDraft(branchId, warehouseId!, count, reference.text.trim()));
            }, child: const Text('تأكيد الاستلام')),
          ],
        ),
      )),
    );
    quantity.dispose(); reference.dispose();
    if (result == null || !mounted) return;
    try {
      await _store.recordStockReceipt(companyId: widget.companyId, branchId: result.branchId, warehouseId: result.warehouseId, productId: product['id']! as String, quantity: result.quantity, referenceId: result.reference);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل حركة المخزون')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تسجيل المخزون: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('المنتجات والمخزون')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addProduct, icon: const Icon(Icons.add), label: const Text('إضافة منتج')),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: TextField(controller: _search, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ابحث بالاسم أو SKU أو الباركود', border: OutlineInputBorder()))),
        Expanded(child: FutureBuilder<List<Map<String, Object?>>>(future: _products, builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return Center(child: Text('تعذر تحميل المنتجات: ${snapshot.error}'));
          final q = _search.text.trim().toLowerCase();
          final rows = (snapshot.data ?? []).where((row) => row['name'].toString().toLowerCase().contains(q) || row['sku'].toString().toLowerCase().contains(q) || (row['barcode'] ?? '').toString().toLowerCase().contains(q)).toList();
          if (rows.isEmpty) return const Center(child: Text('لا توجد منتجات مطابقة. أضف أول منتج.'));
          return RefreshIndicator(
            onRefresh: () async { final future = _repository.list(widget.companyId); setState(() => _products = future); await future; },
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 88), itemCount: rows.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final product = rows[index], price = (product['unit_price_minor'] as int?) ?? 0;
                return Card(child: ListTile(
                  leading: CircleAvatar(child: Icon((product['track_serial'] as int? ?? 0) == 1 ? Icons.qr_code_2 : Icons.inventory_2_outlined)),
                  title: Text(product['name'].toString()),
                  subtitle: Text('SKU: ${product['sku']} • ${product['barcode'] ?? '—'}\nسعر البيع: $price • الرصيد: ${product['stock_quantity'] ?? 0}'),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) { if (value == 'stock') _receiveStock(product); if (value == 'archive') _archive(product); },
                    itemBuilder: (_) => const [PopupMenuItem(value: 'stock', child: Text('تسجيل استلام مخزون')), PopupMenuItem(value: 'archive', child: Text('أرشفة المنتج'))],
                  ),
                ));
              },
            ),
          );
        })),
      ]),
    ),
  );
}

class _StockDraft {
  const _StockDraft(this.branchId, this.warehouseId, this.quantity, this.reference);
  final String branchId, warehouseId, reference;
  final int quantity;
}
