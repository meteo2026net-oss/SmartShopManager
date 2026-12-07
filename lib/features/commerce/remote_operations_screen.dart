// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:intl/intl.dart';

import 'remote_operations_repository.dart';

class RemoteOperationsScreen extends StatefulWidget {
  const RemoteOperationsScreen({
    required this.companyId,
    required this.currencyCode,
    required this.repository,
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final RemoteOperationsRepository repository;

  @override
  State<RemoteOperationsScreen> createState() => _RemoteOperationsScreenState();
}

class _RemoteOperationsScreenState extends State<RemoteOperationsScreen>
    with SingleTickerProviderStateMixin {
  late Future<_OperationsData> _future;
  late final TabController _tabs;
  static const int _movementPageSize = 50;
  static const int _historyPageSize = 50;
  final List<Map<String, dynamic>> _salesRows = [];
  final List<Map<String, dynamic>> _purchaseRows = [];
  int _salesOffset = 0;
  int _purchaseOffset = 0;
  bool _hasMoreSales = true;
  bool _hasMorePurchases = true;
  bool _loadingMoreSales = false;
  bool _loadingMorePurchases = false;
  final List<Map<String, dynamic>> _movementRows = [];
  int _movementOffset = 0;
  bool _hasMoreMovements = true;
  bool _loadingMoreMovements = false;
  String? _movementWarehouseId;
  String? _movementProductId;
  int _movementRequestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _future = _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<_OperationsData> _load() async {
    final requestGeneration = ++_movementRequestGeneration;
    final values = await Future.wait<dynamic>([
      widget.repository.branches(widget.companyId),
      widget.repository.products(widget.companyId),
      widget.repository.sales(
        widget.companyId,
        limit: _historyPageSize,
        offset: 0,
      ),
      widget.repository.purchases(
        widget.companyId,
        limit: _historyPageSize,
        offset: 0,
      ),
      widget.repository.stock(widget.companyId),
      widget.repository.allWarehouses(widget.companyId),
      widget.repository.stockMovements(
        widget.companyId,
        limit: _movementPageSize,
        offset: 0,
        warehouseId: _movementWarehouseId,
        productId: _movementProductId,
      ),
      widget.repository.pendingPaymentTotals(widget.companyId),
    ]);
    final sales = (values[2] as List).cast<Map<String, dynamic>>();
    final purchases = (values[3] as List).cast<Map<String, dynamic>>();
    final movements = (values[6] as List).cast<Map<String, dynamic>>();
    if (requestGeneration == _movementRequestGeneration) {
      _salesRows
        ..clear()
        ..addAll(sales);
      _purchaseRows
        ..clear()
        ..addAll(purchases);
      _salesOffset = sales.length;
      _purchaseOffset = purchases.length;
      _hasMoreSales = sales.length == _historyPageSize;
      _hasMorePurchases = purchases.length == _historyPageSize;
      _movementRows
        ..clear()
        ..addAll(movements);
      _movementOffset = movements.length;
      _hasMoreMovements = movements.length == _movementPageSize;
    }
    return _OperationsData(
      branches: (values[0] as List).cast<Map<String, dynamic>>(),
      products: (values[1] as List).cast<Map<String, dynamic>>(),
      sales: (values[2] as List).cast<Map<String, dynamic>>(),
      purchases: (values[3] as List).cast<Map<String, dynamic>>(),
      stock: (values[4] as List).cast<Map<String, dynamic>>(),
      warehouses: (values[5] as List).cast<Map<String, dynamic>>(),
      pendingPaymentTotals: (values[7] as Map).cast<String, int>(),
    );
  }

  void _refresh() {
    setState(() {
      _salesOffset = 0;
      _purchaseOffset = 0;
      _hasMoreSales = true;
      _hasMorePurchases = true;
      _loadingMoreSales = false;
      _loadingMorePurchases = false;
      _salesRows.clear();
      _purchaseRows.clear();
      _movementOffset = 0;
      _hasMoreMovements = true;
      _loadingMoreMovements = false;
      _movementRows.clear();
      _future = _load();
    });
  }

  Future<void> _loadMoreSales() async {
    if (_loadingMoreSales || !_hasMoreSales) return;
    final requestGeneration = _movementRequestGeneration;
    setState(() => _loadingMoreSales = true);
    try {
      final next = await widget.repository.sales(
        widget.companyId,
        limit: _historyPageSize,
        offset: _salesOffset,
      );
      if (!mounted || requestGeneration != _movementRequestGeneration) return;
      final knownIds = _salesRows.map((row) => row['id'].toString()).toSet();
      setState(() {
        for (final row in next) {
          if (knownIds.add(row['id'].toString())) _salesRows.add(row);
        }
        _salesOffset += next.length;
        _hasMoreSales = next.length == _historyPageSize;
        _loadingMoreSales = false;
      });
    } catch (error) {
      if (mounted && requestGeneration == _movementRequestGeneration) {
        setState(() => _loadingMoreSales = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل المزيد من المبيعات: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _loadMorePurchases() async {
    if (_loadingMorePurchases || !_hasMorePurchases) return;
    final requestGeneration = _movementRequestGeneration;
    setState(() => _loadingMorePurchases = true);
    try {
      final next = await widget.repository.purchases(
        widget.companyId,
        limit: _historyPageSize,
        offset: _purchaseOffset,
      );
      if (!mounted || requestGeneration != _movementRequestGeneration) return;
      final knownIds = _purchaseRows.map((row) => row['id'].toString()).toSet();
      setState(() {
        for (final row in next) {
          if (knownIds.add(row['id'].toString())) _purchaseRows.add(row);
        }
        _purchaseOffset += next.length;
        _hasMorePurchases = next.length == _historyPageSize;
        _loadingMorePurchases = false;
      });
    } catch (error) {
      if (mounted && requestGeneration == _movementRequestGeneration) {
        setState(() => _loadingMorePurchases = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل المزيد من المشتريات: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _loadMoreMovements() async {
    if (_loadingMoreMovements || !_hasMoreMovements) return;
    final requestGeneration = _movementRequestGeneration;
    setState(() => _loadingMoreMovements = true);
    try {
      final next = await widget.repository.stockMovements(
        widget.companyId,
        limit: _movementPageSize,
        offset: _movementOffset,
        warehouseId: _movementWarehouseId,
        productId: _movementProductId,
      );
      if (!mounted || requestGeneration != _movementRequestGeneration) return;
      setState(() {
        final knownIds = _movementRows
            .map((movement) => movement['id']?.toString())
            .whereType<String>()
            .toSet();
        for (final movement in next) {
          final id = movement['id']?.toString();
          if (id == null || knownIds.add(id)) {
            _movementRows.add(movement);
          }
        }
        _movementOffset += next.length;
        _hasMoreMovements = next.length == _movementPageSize;
        _loadingMoreMovements = false;
      });
    } catch (error) {
      if (!mounted || requestGeneration != _movementRequestGeneration) return;
      setState(() => _loadingMoreMovements = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تحميل المزيد من الحركات: ' + error.toString())),
      );
    }
  }

  String _money(dynamic minor) => NumberFormat.currency(name: widget.currencyCode)
      .format((minor as num? ?? 0).toDouble() / 100);

  Future<void> _create(bool sale, _OperationsData data) async {
    if (data.branches.isEmpty || data.products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف فرعاً ومنتجاً قبل تنفيذ العملية')),
      );
      return;
    }
    final number = TextEditingController(
      text: (sale ? 'INV-' : 'PO-') + DateTime.now().millisecondsSinceEpoch.toString(),
    );
    final party = TextEditingController();
    final quantity = TextEditingController(text: '1');
    final firstProduct = data.products.first;
    final amount = TextEditingController(
      text: (sale ? firstProduct['unit_price_minor'] : firstProduct['cost_price_minor']).toString(),
    );
    final paid = TextEditingController(text: '0');
    var branchId = data.branches.first['id'].toString();
    var productId = data.products.first['id'].toString();
    var warehouses = await widget.repository.warehouses(widget.companyId, branchId);
    var warehouseId = warehouses.isEmpty ? null : warehouses.first['id'].toString();
    if (!mounted) return;
    final draft = await showDialog<_OperationDraft>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: Text(sale ? 'إنشاء فاتورة بيع' : 'إنشاء أمر شراء'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: number,
                      decoration: InputDecoration(labelText: sale ? 'رقم الفاتورة' : 'رقم أمر الشراء'),
                    ),
                    if (!sale)
                      TextField(
                        controller: party,
                        decoration: const InputDecoration(labelText: 'اسم المورد'),
                      ),
                    DropdownButtonFormField<String>(
                      value: branchId,
                      decoration: const InputDecoration(labelText: 'الفرع'),
                      items: data.branches.map((item) => DropdownMenuItem(
                        value: item['id'].toString(),
                        child: Text(item['name'].toString()),
                      )).toList(),
                      onChanged: (value) async {
                        if (value == null) return;
                        final next = await widget.repository.warehouses(widget.companyId, value);
                        setDialogState(() {
                          branchId = value;
                          warehouses = next;
                          warehouseId = next.isEmpty ? null : next.first['id'].toString();
                        });
                      },
                    ),
                    DropdownButtonFormField<String>(
                      value: warehouseId,
                      decoration: const InputDecoration(labelText: 'المستودع'),
                      items: warehouses.map((item) => DropdownMenuItem(
                        value: item['id'].toString(),
                        child: Text(item['name'].toString()),
                      )).toList(),
                      onChanged: (value) => setDialogState(() => warehouseId = value),
                    ),
                    DropdownButtonFormField<String>(
                      value: productId,
                      decoration: const InputDecoration(labelText: 'المنتج'),
                      items: data.products.map((item) => DropdownMenuItem(
                        value: item['id'].toString(),
                        child: Text(item['name'].toString()),
                      )).toList(),
                      onChanged: (value) => setDialogState(() {
                        if (value != null) {
                          productId = value;
                          final product = data.products.firstWhere(
                            (item) => item['id'].toString() == value,
                          );
                          amount.text = (sale
                              ? product['unit_price_minor']
                              : product['cost_price_minor']).toString();
                        }
                      }),
                    ),
                    TextField(
                      controller: quantity,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الكمية'),
                    ),
                    TextField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: sale ? 'سعر الوحدة (أصغر وحدة)' : 'تكلفة الوحدة (أصغر وحدة)',
                      ),
                    ),
                    if (sale)
                      TextField(
                        controller: paid,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'الدفعة الأولى (أصغر وحدة)'),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final count = int.tryParse(quantity.text.trim());
                  final unit = int.tryParse(amount.text.trim());
                  final initial = int.tryParse(paid.text.trim()) ?? 0;
                  if (number.text.trim().isEmpty ||
                      warehouseId == null ||
                      (!sale && party.text.trim().length < 2) ||
                      count == null || count <= 0 ||
                      unit == null || unit < 0 ||
                      initial < 0 || (sale && initial > count * unit)) {
                    return;
                  }
                  Navigator.pop(dialogContext, _OperationDraft(
                    number: number.text.trim(),
                    party: party.text.trim(),
                    branchId: branchId,
                    warehouseId: warehouseId!,
                    productId: productId,
                    quantity: count,
                    unitMinor: unit,
                    initialPaymentMinor: initial,
                  ));
                },
                child: Text(sale ? 'حفظ الفاتورة' : 'إنشاء الأمر'),
              ),
            ],
          ),
        ),
      ),
    );
    number.dispose();
    party.dispose();
    quantity.dispose();
    amount.dispose();
    paid.dispose();
    if (draft == null || !mounted) return;
    try {
      if (sale) {
        await widget.repository.queueSale(
          widget.companyId,
          branchId: draft.branchId,
          warehouseId: draft.warehouseId,
          invoiceNumber: draft.number,
          productId: draft.productId,
          quantity: draft.quantity,
          unitPriceMinor: draft.unitMinor,
          initialPaymentMinor: draft.initialPaymentMinor,
          paymentMethod: 'cash',
        );
      } else {
        await widget.repository.queuePurchaseOrder(
          widget.companyId,
          branchId: draft.branchId,
          warehouseId: draft.warehouseId,
          orderNumber: draft.number,
          supplierName: draft.party,
          productId: draft.productId,
          quantity: draft.quantity,
          unitCostMinor: draft.unitMinor,
        );
      }
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(sale ? 'تم حفظ فاتورة البيع محلياً وستُزامن عند توفر الاتصال' : 'تم حفظ أمر الشراء محلياً وسيُزامن عند توفر الاتصال')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تنفيذ العملية: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _collectPayment(
    Map<String, dynamic> invoice, {
    required int pendingAmount,
  }) async {
    final total = (invoice['total_minor'] as num? ?? 0).toInt();
    final paid = (invoice['paid_minor'] as num? ?? 0).toInt();
    final outstanding = total - paid - pendingAmount;
    if (outstanding <= 0) return;
    final amount = TextEditingController(text: outstanding.toString());
    final reference = TextEditingController();
    var paymentMethod = 'cash';
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: Text('تحصيل دفعة للفاتورة ' + invoice['invoice_number'].toString()),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('المتبقي بعد احتساب الدفعات المعلقة: ' + _money(outstanding)),
                TextField(
                  controller: amount,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'المبلغ بأصغر وحدة نقدية'),
                ),
                DropdownButtonFormField<String>(
                  value: paymentMethod,
                  decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                    DropdownMenuItem(value: 'card', child: Text('بطاقة')),
                    DropdownMenuItem(value: 'bank_transfer', child: Text('تحويل بنكي')),
                    DropdownMenuItem(value: 'other', child: Text('أخرى')),
                  ],
                  onChanged: (value) => setDialogState(() => paymentMethod = value ?? paymentMethod),
                ),
                TextField(
                  controller: reference,
                  decoration: const InputDecoration(labelText: 'المرجع (اختياري)'),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  final parsed = int.tryParse(amount.text.trim());
                  if (parsed != null && parsed > 0 && parsed <= outstanding) {
                    Navigator.pop(dialogContext, {
                      'amount': parsed.toString(),
                      'method': paymentMethod,
                      'reference': reference.text.trim(),
                    });
                  }
                },
                child: const Text('تأكيد التحصيل'),
              ),
            ],
          ),
        ),
      ),
    );
    amount.dispose();
    reference.dispose();
    if (result == null || !mounted) return;
    try {
      await widget.repository.queuePayment(
        widget.companyId,
        invoice['id'].toString(),
        amountMinor: int.parse(result['amount']!),
        method: result['method']!,
        reference: result['reference']!.isEmpty ? null : result['reference'],
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم حفظ الدفعة محلياً وستتم مزامنتها تلقائياً عند توفر الاتصال'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحصيل الدفعة: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _receive(Map<String, dynamic> order) async {
    try {
      final detail = await widget.repository.purchaseDetail(
        widget.companyId,
        order['id'].toString(),
      );
      final lines = (detail['lines'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final line = lines.firstWhere(
        (item) => (item['quantity_ordered'] as num) > (item['quantity_received'] as num),
        orElse: () => <String, dynamic>{},
      );
      if (line.isEmpty || !mounted) return;
      final remaining = (line['quantity_ordered'] as num).toInt() -
          (line['quantity_received'] as num).toInt();
      final controller = TextEditingController(text: remaining.toString());
      final count = await showDialog<int>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: Text('استلام ' + order['order_number'].toString()),
            content: TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'الكمية المتبقية: ' + remaining.toString()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final value = int.tryParse(controller.text.trim());
                  if (value != null && value > 0 && value <= remaining) {
                    Navigator.pop(dialogContext, value);
                  }
                },
                child: const Text('تأكيد الاستلام'),
              ),
            ],
          ),
        ),
      );
      controller.dispose();
      if (count == null || !mounted) return;
      await widget.repository.queuePurchaseReceipt(
        widget.companyId,
        order['id'].toString(),
        orderLineId: line['id'].toString(),
        quantity: count,
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم حفظ الاستلام محلياً وستتم مزامنته تلقائياً عند توفر الاتصال'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر استلام المشتريات: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _returnSale(Map<String, dynamic> invoice) async {
    try {
      final detail = await widget.repository.salesDetail(
        widget.companyId,
        invoice['id'].toString(),
      );
      final lines = (detail['lines'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .where((line) => (line['returnable_quantity'] as num? ?? 0) > 0)
          .toList();
      if (lines.isEmpty || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('لا توجد كميات متبقية قابلة للإرجاع')),
          );
        }
        return;
      }
      final reason = TextEditingController();
      final quantity = TextEditingController(
        text: (lines.first['returnable_quantity'] as num).toInt().toString(),
      );
      var selectedLineId = lines.first['id'].toString();
      var refundMethod = 'cash';
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => Directionality(
            textDirection: widgets.TextDirection.rtl,
            child: AlertDialog(
              title: Text('مرتجع الفاتورة ' + invoice['invoice_number'].toString()),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: selectedLineId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'الصنف المرتجع'),
                      items: [
                        for (final line in lines)
                          DropdownMenuItem(
                            value: line['id'].toString(),
                            child: Text(
                              line['product_name'].toString() +
                              ' · متاح ' + line['returnable_quantity'].toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() {
                          selectedLineId = value;
                          final selected = lines.firstWhere(
                            (line) => line['id'].toString() == value,
                          );
                          quantity.text = selected['returnable_quantity'].toString();
                        });
                      },
                    ),
                    TextField(
                      controller: quantity,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الكمية المراد إرجاعها'),
                    ),
                    TextField(
                      controller: reason,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'سبب الإرجاع'),
                    ),
                    DropdownButtonFormField<String>(
                      value: refundMethod,
                      decoration: const InputDecoration(labelText: 'طريقة رد المبلغ'),
                      items: const [
                        DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                        DropdownMenuItem(value: 'card', child: Text('بطاقة')),
                        DropdownMenuItem(value: 'bank_transfer', child: Text('تحويل بنكي')),
                        DropdownMenuItem(value: 'other', child: Text('أخرى')),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => refundMethod = value ?? refundMethod),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: () {
                    final selected = lines.firstWhere(
                      (line) => line['id'].toString() == selectedLineId,
                    );
                    final count = int.tryParse(quantity.text.trim());
                    final remaining = (selected['returnable_quantity'] as num).toInt();
                    if (count != null && count > 0 && count <= remaining &&
                        reason.text.trim().length >= 3) {
                      Navigator.pop(dialogContext, {
                        'lineId': selectedLineId,
                        'quantity': count.toString(),
                        'reason': reason.text.trim(),
                        'method': refundMethod,
                      });
                    }
                  },
                  child: const Text('تأكيد المرتجع'),
                ),
              ],
            ),
          ),
        ),
      );
      reason.dispose();
      quantity.dispose();
      if (result == null || !mounted) return;
      final returnNumber = 'RET-' + DateTime.now().microsecondsSinceEpoch.toString();
      await widget.repository.queueSalesReturn(
        widget.companyId,
        invoice['id'].toString(),
        returnNumber: returnNumber,
        reason: result['reason']!,
        refundMethod: result['method']!,
        invoiceLineId: result['lineId']!,
        quantity: int.parse(result['quantity']!),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'حُفظ المرتجع ' + returnNumber +
              ' في طابور المزامنة. ستتم معالجته عند توفر الاتصال.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تسجيل المرتجع: ' + error.toString())),
        );
      }
    }
  }

  Widget _salesList(_OperationsData data) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          FilledButton.icon(
            onPressed: () => _create(true, data),
            icon: const Icon(Icons.add_shopping_cart),
            label: const Text('فاتورة بيع جديدة'),
          ),
          const SizedBox(height: 8),
          if (_salesRows.isEmpty) const ListTile(title: Text('لا توجد فواتير بيع بعد')),
          for (final row in _salesRows)
            Card(
              child: ListTile(
                leading: const Icon(Icons.receipt_long),
                title: Text(row['invoice_number'].toString()),
                subtitle: Text(
                  (row['customer_name'] ?? 'عميل نقدي').toString() +
                  ' · ' + row['status'].toString() +
                  ' · مدفوع ' + _money(row['paid_minor']) +
                  ' من ' + _money(row['total_minor']) +
                  ((data.pendingPaymentTotals[row['id'].toString()] ?? 0) > 0
                      ? ' · بانتظار المزامنة ' +
                          _money(data.pendingPaymentTotals[row['id'].toString()])
                      : ''),
                ),
                isThreeLine: true,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'إرجاع أصناف من الفاتورة',
                      onPressed: () => _returnSale(row),
                      icon: const Icon(Icons.assignment_return_outlined),
                    ),
                    if (row['status'] == 'paid')
                      Text(_money(row['total_minor']))
                    else
                      IconButton(
                        tooltip: 'تحصيل دفعة',
                        onPressed: (row['total_minor'] as num).toInt() -
                                    (row['paid_minor'] as num).toInt() -
                                    (data.pendingPaymentTotals[row['id'].toString()] ?? 0) <= 0
                            ? null
                            : () => _collectPayment(
                                  row,
                                  pendingAmount: data.pendingPaymentTotals[row['id'].toString()] ?? 0,
                                ),
                        icon: const Icon(Icons.payments_outlined),
                      ),
                  ],
                ),
              ),
            ),
          if (_hasMoreSales || _loadingMoreSales)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: OutlinedButton.icon(
                  onPressed: _loadingMoreSales ? null : _loadMoreSales,
                  icon: _loadingMoreSales
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.expand_more),
                  label: Text(_loadingMoreSales ? 'جارٍ تحميل المبيعات...' : 'تحميل المزيد من المبيعات'),
                ),
              ),
            ),
        ],
      );

  Widget _purchasesList(_OperationsData data) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          FilledButton.icon(
            onPressed: () => _create(false, data),
            icon: const Icon(Icons.add_business),
            label: const Text('أمر شراء جديد'),
          ),
          const SizedBox(height: 8),
          if (_purchaseRows.isEmpty) const ListTile(title: Text('لا توجد أوامر شراء بعد')),
          for (final row in _purchaseRows)
            Card(
              child: ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text(row['order_number'].toString()),
                subtitle: Text(
                  row['supplier_name'].toString() + ' · ' + row['status'].toString(),
                ),
                trailing: row['status'] == 'received' || row['status'] == 'cancelled'
                    ? const Icon(Icons.check_circle_outline)
                    : IconButton(
                        tooltip: 'استلام بضاعة',
                        onPressed: () => _receive(row),
                        icon: const Icon(Icons.move_to_inbox_outlined),
                      ),
              ),
            ),
          if (_hasMorePurchases || _loadingMorePurchases)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: OutlinedButton.icon(
                  onPressed: _loadingMorePurchases ? null : _loadMorePurchases,
                  icon: _loadingMorePurchases
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.expand_more),
                  label: Text(_loadingMorePurchases ? 'جارٍ تحميل المشتريات...' : 'تحميل المزيد من المشتريات'),
                ),
              ),
            ),
        ],
      );

  Future<void> _addBranch() async {
    final name = TextEditingController();
    final code = TextEditingController();
    final address = TextEditingController();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة فرع جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم الفرع')),
              TextField(controller: code, decoration: const InputDecoration(labelText: 'رمز الفرع')),
              TextField(controller: address, decoration: const InputDecoration(labelText: 'العنوان (اختياري)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().length >= 2 && code.text.trim().length >= 2) {
                  Navigator.pop(dialogContext, {
                    'name': name.text.trim(),
                    'code': code.text.trim(),
                    'address': address.text.trim(),
                  });
                }
              },
              child: const Text('حفظ الفرع'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    code.dispose();
    address.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.createBranch(
        widget.companyId,
        name: values['name']!,
        code: values['code']!,
        address: values['address']!.isEmpty ? null : values['address'],
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إنشاء الفرع، ويمكنك إضافة مستودع له')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إنشاء الفرع: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _addWarehouse(_OperationsData data) async {
    if (data.branches.isEmpty) return;
    final name = TextEditingController();
    final code = TextEditingController();
    var branchId = data.branches.first['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة مستودع'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المستودع')),
                TextField(controller: code, decoration: const InputDecoration(labelText: 'رمز المستودع')),
                DropdownButtonFormField<String>(
                  value: branchId,
                  decoration: const InputDecoration(labelText: 'الفرع'),
                  items: data.branches.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['name'].toString()),
                  )).toList(),
                  onChanged: (value) => setDialogState(() => branchId = value ?? branchId),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  if (name.text.trim().length >= 2 && code.text.trim().length >= 2) {
                    Navigator.pop(dialogContext, {
                      'name': name.text.trim(),
                      'code': code.text.trim(),
                      'branch': branchId,
                    });
                  }
                },
                child: const Text('حفظ المستودع'),
              ),
            ],
          ),
        ),
      ),
    );
    name.dispose();
    code.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.createWarehouse(
        widget.companyId,
        branchId: values['branch']!,
        name: values['name']!,
        code: values['code']!,
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إنشاء المستودع')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إنشاء المستودع: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _adjustStock(_OperationsData data) async {
    if (data.products.isEmpty || data.warehouses.isEmpty) return;
    final quantity = TextEditingController();
    final reason = TextEditingController();
    var productId = data.products.first['id'].toString();
    var warehouseId = data.warehouses.first['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسوية رصيد المخزون'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: productId,
                  decoration: const InputDecoration(labelText: 'المنتج'),
                  items: data.products.map((p) => DropdownMenuItem(
                    value: p['id'].toString(), child: Text(p['name'].toString()),
                  )).toList(),
                  onChanged: (v) => setDialogState(() => productId = v ?? productId),
                ),
                DropdownButtonFormField<String>(
                  value: warehouseId,
                  decoration: const InputDecoration(labelText: 'المستودع'),
                  items: data.warehouses.map((w) => DropdownMenuItem(
                    value: w['id'].toString(), child: Text(w['name'].toString()),
                  )).toList(),
                  onChanged: (v) => setDialogState(() => warehouseId = v ?? warehouseId),
                ),
                TextField(controller: quantity, keyboardType: const TextInputType.numberWithOptions(signed: true), decoration: const InputDecoration(labelText: 'فرق الكمية (+ أو -)')),
                TextField(controller: reason, decoration: const InputDecoration(labelText: 'سبب التسوية')),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  final delta = int.tryParse(quantity.text.trim());
                  if (delta != null && delta != 0 && reason.text.trim().length >= 3) {
                    Navigator.pop(dialogContext, {
                      'product': productId, 'warehouse': warehouseId,
                      'delta': delta.toString(), 'reason': reason.text.trim(),
                    });
                  }
                },
                child: const Text('اعتماد التسوية'),
              ),
            ],
          ),
        ),
      ),
    );
    quantity.dispose();
    reason.dispose();
    if (values == null || !mounted) return;
    final warehouse = data.warehouses.firstWhere((w) => w['id'].toString() == values['warehouse']);
    try {
      await widget.repository.queueStockAdjustment(
        widget.companyId,
        branchId: warehouse['branch_id'].toString(),
        warehouseId: values['warehouse']!,
        productId: values['product']!,
        quantityDelta: int.parse(values['delta']!),
        reason: values['reason']!,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('حُفظت تسوية المخزون في طابور المزامنة وستُرسل عند توفر الاتصال'),
          ),
        );
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت التسوية: ' + error.toString())));
    }
  }

  Future<void> _transferStock(_OperationsData data) async {
    if (data.products.isEmpty || data.warehouses.length < 2) return;
    final quantity = TextEditingController(text: '1');
    var productId = data.products.first['id'].toString();
    var sourceId = data.warehouses.first['id'].toString();
    var destinationId = data.warehouses.last['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تحويل مخزون بين المستودعات'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: productId,
                  decoration: const InputDecoration(labelText: 'المنتج'),
                  items: data.products.map((p) => DropdownMenuItem(
                    value: p['id'].toString(), child: Text(p['name'].toString()),
                  )).toList(),
                  onChanged: (v) => setDialogState(() => productId = v ?? productId),
                ),
                DropdownButtonFormField<String>(
                  value: sourceId,
                  decoration: const InputDecoration(labelText: 'من مستودع'),
                  items: data.warehouses.map((w) => DropdownMenuItem(
                    value: w['id'].toString(), child: Text(w['name'].toString()),
                  )).toList(),
                  onChanged: (v) => setDialogState(() => sourceId = v ?? sourceId),
                ),
                DropdownButtonFormField<String>(
                  value: destinationId,
                  decoration: const InputDecoration(labelText: 'إلى مستودع'),
                  items: data.warehouses.map((w) => DropdownMenuItem(
                    value: w['id'].toString(), child: Text(w['name'].toString()),
                  )).toList(),
                  onChanged: (v) => setDialogState(() => destinationId = v ?? destinationId),
                ),
                TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية')),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  final count = int.tryParse(quantity.text.trim());
                  final source = data.warehouses.firstWhere((w) => w['id'].toString() == sourceId);
                  final destination = data.warehouses.firstWhere((w) => w['id'].toString() == destinationId);
                  if (count != null && count > 0 && sourceId != destinationId &&
                      source['branch_id'].toString() == destination['branch_id'].toString()) {
                    Navigator.pop(dialogContext, {
                      'product': productId, 'source': sourceId, 'destination': destinationId,
                      'branch': source['branch_id'].toString(), 'quantity': count.toString(),
                    });
                  }
                },
                child: const Text('تنفيذ التحويل'),
              ),
            ],
          ),
        ),
      ),
    );
    quantity.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.transferStock(
        widget.companyId,
        branchId: values['branch']!,
        sourceWarehouseId: values['source']!,
        destinationWarehouseId: values['destination']!,
        productId: values['product']!,
        quantity: int.parse(values['quantity']!),
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحويل المخزون بنجاح')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر التحويل: ' + error.toString())));
    }
  }

  Widget _inventoryList(_OperationsData data) {
    final productNames = {
      for (final product in data.products) product['id'].toString(): product['name'].toString(),
    };
    final warehouseNames = {
      for (final warehouse in data.warehouses) warehouse['id'].toString(): warehouse['name'].toString(),
    };
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('أرصدة المخزون حسب المستودع', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _adjustStock(data),
                  icon: const Icon(Icons.tune),
                  label: const Text('تسوية'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _transferStock(data),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('تحويل'),
                ),
                OutlinedButton.icon(
                  onPressed: _addBranch,
                  icon: const Icon(Icons.store_mall_directory_outlined),
                  label: const Text('فرع جديد'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _addWarehouse(data),
                  icon: const Icon(Icons.add_business),
                  label: const Text('مستودع جديد'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (data.stock.isEmpty) const ListTile(title: Text('لا توجد حركات مخزون مسجلة')),
        for (final row in data.stock)
          Card(
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(productNames[row['product_id'].toString()] ?? 'منتج غير معروف'),
              subtitle: Text(warehouseNames[row['warehouse_id'].toString()] ?? 'مستودع'),
              trailing: Text((row['quantity'] ?? 0).toString()),
            ),
          ),

        const SizedBox(height: 20),
        Text('سجل حركات المخزون', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String?>(
                value: _movementWarehouseId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'تصفية حسب المستودع',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('كل المستودعات'),
                  ),
                  for (final warehouse in data.warehouses)
                    DropdownMenuItem<String?>(
                      value: warehouse['id'].toString(),
                      child: Text(warehouse['name'].toString()),
                    ),
                ],
                onChanged: (value) {
                  setState(() {
                    _movementWarehouseId = value;
                    _movementOffset = 0;
                    _movementRows.clear();
                    _hasMoreMovements = true;
                    _loadingMoreMovements = false;
                    _future = _load();
                  });
                },
              ),
            ),
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String?>(
                value: _movementProductId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'تصفية حسب المنتج',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('كل المنتجات'),
                  ),
                  for (final product in data.products)
                    DropdownMenuItem<String?>(
                      value: product['id'].toString(),
                      child: Text(product['name'].toString()),
                    ),
                ],
                onChanged: (value) {
                  setState(() {
                    _movementProductId = value;
                    _movementOffset = 0;
                    _movementRows.clear();
                    _hasMoreMovements = true;
                    _future = _load();
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_movementRows.isEmpty && !_hasMoreMovements) const ListTile(title: Text('لا توجد حركات مسجلة بعد')),
        for (final movement in _movementRows)
          Card(
            child: ListTile(
              leading: Icon(
                movement['quantity_delta'] is num && (movement['quantity_delta'] as num) < 0
                    ? Icons.north_east
                    : Icons.south_west,
              ),
              title: Text(
                (movement['product_name'] ?? 'منتج').toString() +
                ' · ' + (movement['sku'] ?? '').toString(),
              ),
              subtitle: Text(
                (movement['warehouse_name'] ?? '').toString() +
                ' · ' + (movement['movement_type'] ?? '').toString() +
                (movement['reference'] == null ? '' : ' · ' + movement['reference'].toString()) +
                ' · ' + (movement['created_at'] ?? '').toString(),
              ),
              isThreeLine: true,
              trailing: Text(
                ((movement['quantity_delta'] as num?)?.toInt() ?? 0) > 0
                    ? '+' + movement['quantity_delta'].toString()
                    : movement['quantity_delta'].toString(),
              ),
            ),
          ),
        if (_hasMoreMovements || _loadingMoreMovements)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: OutlinedButton.icon(
                onPressed: _loadingMoreMovements ? null : _loadMoreMovements,
                icon: _loadingMoreMovements
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.expand_more),
                label: Text(_loadingMoreMovements ? 'جارٍ تحميل الحركات...' : 'تحميل المزيد من الحركات'),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('المبيعات والمشتريات'),
            actions: [
              IconButton(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                tooltip: 'تحديث',
              ),
            ],
            bottom: TabBar(
              controller: _tabs,
              tabs: const [
                Tab(text: 'المبيعات', icon: Icon(Icons.point_of_sale)),
                Tab(text: 'المشتريات', icon: Icon(Icons.shopping_bag_outlined)),
                Tab(text: 'المخزون', icon: Icon(Icons.inventory_2_outlined)),
              ],
            ),
          ),
          body: FutureBuilder<_OperationsData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('تعذر تحميل العمليات: ' + snapshot.error.toString()));
              }
              final data = snapshot.data!;
              return TabBarView(
                controller: _tabs,
                children: [_salesList(data), _purchasesList(data), _inventoryList(data)],
              );
            },
          ),
        ),
      );
}

class _OperationsData {
  const _OperationsData({
    required this.branches,
    required this.products,
    required this.sales,
    required this.purchases,
    required this.stock,
    required this.warehouses,
    required this.pendingPaymentTotals,
  });

  final List<Map<String, dynamic>> branches;
  final List<Map<String, dynamic>> products;
  final List<Map<String, dynamic>> sales;
  final List<Map<String, dynamic>> purchases;
  final List<Map<String, dynamic>> stock;
  final List<Map<String, dynamic>> warehouses;
  final Map<String, int> pendingPaymentTotals;
}

class _OperationDraft {
  const _OperationDraft({
    required this.number,
    required this.party,
    required this.branchId,
    required this.warehouseId,
    required this.productId,
    required this.quantity,
    required this.unitMinor,
    required this.initialPaymentMinor,
  });

  final String number;
  final String party;
  final String branchId;
  final String warehouseId;
  final String productId;
  final int quantity;
  final int unitMinor;
  final int initialPaymentMinor;
}
