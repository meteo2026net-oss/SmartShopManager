// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/products_repository.dart';
import '../../core/database/store_repository.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({required this.companyId, required this.currencyCode, super.key});
  final String companyId;
  final String currencyCode;
  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _productsRepository = ProductsRepository();
  final _store = StoreRepository();
  final _invoice = TextEditingController(text: 'INV-${DateTime.now().millisecondsSinceEpoch}');
  final _discount = TextEditingController(text: '0');
  final _paid = TextEditingController(text: '0');
  final _search = TextEditingController();
  List<Map<String, Object?>> _products = [];
  List<Map<String, Object?>> _branches = [];
  List<Map<String, Object?>> _warehouses = [];
  final Map<String, int> _cart = {};
  String? _branchId, _warehouseId;
  bool _loading = true, _saving = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _init();
  }

  @override
  void dispose() {
    _invoice.dispose(); _discount.dispose(); _paid.dispose(); _search.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final values = await Future.wait([
        _productsRepository.list(widget.companyId),
        _productsRepository.listBranches(widget.companyId),
      ]);
      final products = values[0];
      final branches = values[1];
      List<Map<String, Object?>> warehouses = [];
      String? branchId, warehouseId;
      if (branches.isNotEmpty) {
        branchId = branches.first['id']! as String;
        warehouses = await _productsRepository.listWarehouses(companyId: widget.companyId, branchId: branchId);
        if (warehouses.isNotEmpty) warehouseId = warehouses.first['id']! as String;
      }
      if (!mounted) return;
      setState(() {
        _products = products; _branches = branches; _warehouses = warehouses;
        _branchId = branchId; _warehouseId = warehouseId; _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() => _loading = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تحميل نقطة البيع: $error')));
    }
  }

  Future<void> _selectBranch(String? value) async {
    if (value == null) return;
    final warehouses = await _productsRepository.listWarehouses(companyId: widget.companyId, branchId: value);
    if (!mounted) return;
    setState(() { _branchId = value; _warehouses = warehouses; _warehouseId = warehouses.isEmpty ? null : warehouses.first['id']! as String; });
  }

  Map<String, Object?>? _product(String id) {
    for (final product in _products) { if (product['id'] == id) return product; }
    return null;
  }

  void _add(String id) => setState(() => _cart.update(id, (value) => value + 1, ifAbsent: () => 1));
  void _change(String id, int delta) => setState(() {
    final next = (_cart[id] ?? 0) + delta;
    if (next <= 0) { _cart.remove(id); } else { _cart[id] = next; }
  });

  int get _subtotal => _cart.entries.fold<int>(0, (sum, entry) {
    final product = _product(entry.key);
    return sum + entry.value * ((product?['unit_price_minor'] as int?) ?? 0);
  });

  Future<void> _checkout() async {
    if (_cart.isEmpty || _branchId == null || _warehouseId == null || _invoice.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اختر المنتجات والفرع والمستودع وأدخل رقم الفاتورة')));
      return;
    }
    final discount = int.tryParse(_discount.text.trim()), paid = int.tryParse(_paid.text.trim());
    if (discount == null || paid == null || discount < 0 || paid < 0 || discount > _subtotal || paid > _subtotal - discount) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تحقق من الخصم والمبلغ المدفوع')));
      return;
    }
    setState(() => _saving = true);
    try {
      final saleId = await _store.createSale(
        companyId: widget.companyId,
        branchId: _branchId!,
        warehouseId: _warehouseId!,
        invoiceNumber: _invoice.text.trim(),
        currencyCode: widget.currencyCode,
        discountMinor: discount,
        paidMinor: paid,
        lines: _cart.entries.map((entry) {
          final product = _product(entry.key)!;
          return SaleLineDraft(productId: entry.key, quantity: entry.value, unitPriceMinor: product['unit_price_minor'] as int);
        }).toList(),
      );
      if (!mounted) return;
      setState(() { _cart.clear(); _invoice.text = 'INV-${DateTime.now().millisecondsSinceEpoch}'; _discount.text = '0'; _paid.text = '0'; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم حفظ الفاتورة بنجاح: $saleId')));
      await _init();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إتمام البيع: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _numberField(TextEditingController controller, String label) => SizedBox(
    width: 150,
    child: TextField(controller: controller, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true)),
  );

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final products = _products.where((p) => p['name'].toString().toLowerCase().contains(query) || p['sku'].toString().toLowerCase().contains(query) || (p['barcode'] ?? '').toString().toLowerCase().contains(query)).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('نقطة البيع')),
        body: _loading ? const Center(child: CircularProgressIndicator()) : ListView(padding: const EdgeInsets.all(14), children: [
          if (_branches.isEmpty) const Card(child: ListTile(leading: Icon(Icons.warning_amber), title: Text('لا توجد فروع'), subtitle: Text('أنشئ فرعاً قبل البيع.'))),
          Row(children: [
            Expanded(child: DropdownButtonFormField<String>(value: _branchId, decoration: const InputDecoration(labelText: 'الفرع'), items: _branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(), onChanged: _selectBranch)),
            const SizedBox(width: 8),
            Expanded(child: DropdownButtonFormField<String>(value: _warehouseId, decoration: const InputDecoration(labelText: 'المستودع'), items: _warehouses.map((w) => DropdownMenuItem(value: w['id']! as String, child: Text(w['name'].toString()))).toList(), onChanged: (v) => setState(() => _warehouseId = v))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _search, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ابحث عن منتج أو SKU أو باركود', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Text('المنتجات', style: Theme.of(context).textTheme.titleMedium),
          if (products.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد منتجات مطابقة.')),
          ...products.map((p) => Card(child: ListTile(
            title: Text(p['name'].toString()),
            subtitle: Text('SKU: ${p['sku']} • السعر: ${p['unit_price_minor']} ${widget.currencyCode}'),
            trailing: IconButton(onPressed: () => _add(p['id']! as String), icon: const Icon(Icons.add_circle_outline)),
          ))),
          const Divider(height: 28),
          Text('سلة البيع (${_cart.length})', style: Theme.of(context).textTheme.titleLarge),
          if (_cart.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('السلة فارغة. أضف منتجاً للمتابعة.')),
          ..._cart.entries.map((entry) {
            final product = _product(entry.key)!;
            return ListTile(
              title: Text(product['name'].toString()),
              subtitle: Text('المجموع: ${entry.value * (product['unit_price_minor'] as int)}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(onPressed: () => _change(entry.key, -1), icon: const Icon(Icons.remove_circle_outline)),
                Text(entry.value.toString()),
                IconButton(onPressed: () => _change(entry.key, 1), icon: const Icon(Icons.add_circle_outline)),
              ]),
            );
          }),
          Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الإجمالي قبل الخصم: $_subtotal ${widget.currencyCode}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [_numberField(_discount, 'الخصم'), _numberField(_paid, 'المبلغ المدفوع')]),
            const SizedBox(height: 10),
            TextField(controller: _invoice, decoration: const InputDecoration(labelText: 'رقم الفاتورة', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _saving ? null : _checkout, icon: const Icon(Icons.receipt_long), label: Text(_saving ? 'جارٍ حفظ الفاتورة...' : 'إتمام البيع')),
          ]))),
        ]),
      ),
    );
  }
}
