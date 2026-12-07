// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:intl/intl.dart';

import 'expenses_repository.dart';

class RemoteExpensesScreen extends StatefulWidget {
  const RemoteExpensesScreen({
    required this.companyId,
    required this.currencyCode,
    required this.repository,
    required this.loadBranches,
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final ExpensesRepository repository;
  final Future<List<Map<String, dynamic>>> Function() loadBranches;

  @override
  State<RemoteExpensesScreen> createState() => _RemoteExpensesScreenState();
}

class _RemoteExpensesScreenState extends State<RemoteExpensesScreen> {
  late Future<_ExpenseData> _future;
  static const int _expensePageSize = 50;
  final List<Map<String, dynamic>> _additionalExpenses = [];
  final Set<String> _knownExpenseIds = {};
  int _expenseOffset = 0;
  bool _hasMoreExpenses = false;
  bool _loadingMoreExpenses = false;
  int _expenseRequestGeneration = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ExpenseData> _load() async {
    final generation = _expenseRequestGeneration;
    final values = await Future.wait([
      widget.repository.list(widget.companyId, limit: _expensePageSize, offset: 0),
      widget.loadBranches(),
    ]);
    if (generation == _expenseRequestGeneration) {
      _expenseOffset = values[0].length;
      _hasMoreExpenses = values[0].length == _expensePageSize;
      _additionalExpenses.clear();
      _knownExpenseIds
        ..clear()
        ..addAll(values[0].map((row) => row['id'].toString()));
      _loadingMoreExpenses = false;
    }
    return _ExpenseData(expenses: values[0], branches: values[1]);
  }

  void _refresh() {
    _expenseRequestGeneration++;
    setState(() {
      _expenseOffset = 0;
      _hasMoreExpenses = false;
      _loadingMoreExpenses = false;
      _additionalExpenses.clear();
      _knownExpenseIds.clear();
      _future = _load();
    });
  }

  Future<void> _loadMoreExpenses() async {
    if (_loadingMoreExpenses || !_hasMoreExpenses) return;
    final generation = _expenseRequestGeneration;
    setState(() => _loadingMoreExpenses = true);
    try {
      final page = await widget.repository.list(
        widget.companyId,
        limit: _expensePageSize,
        offset: _expenseOffset,
      );
      if (!mounted || generation != _expenseRequestGeneration) return;
      final newRows = page.where((row) => _knownExpenseIds.add(row['id'].toString()));
      setState(() {
        _additionalExpenses.addAll(newRows);
        _expenseOffset += page.length;
        _hasMoreExpenses = page.length == _expensePageSize;
        _loadingMoreExpenses = false;
      });
    } catch (error) {
      if (!mounted || generation != _expenseRequestGeneration) return;
      setState(() => _loadingMoreExpenses = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تحميل المزيد من المصروفات: ' + error.toString())),
      );
    }
  }

  String _money(dynamic minor) => NumberFormat.currency(name: widget.currencyCode)
      .format((minor as num? ?? 0).toDouble() / 100);

  Future<void> _add(_ExpenseData data) async {
    final category = TextEditingController();
    final description = TextEditingController();
    final amount = TextEditingController();
    String? branchId;
    var method = 'cash';
    final values = await showDialog<Map<String, String?>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل مصروف تشغيلي'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: category, decoration: const InputDecoration(labelText: 'التصنيف')),
                    TextField(controller: description, maxLines: 3, decoration: const InputDecoration(labelText: 'وصف المصروف')),
                    TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ بأصغر وحدة نقدية')),
                    DropdownButtonFormField<String>(
                      value: method,
                      decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                      items: const [
                        DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                        DropdownMenuItem(value: 'card', child: Text('بطاقة')),
                        DropdownMenuItem(value: 'bank_transfer', child: Text('تحويل بنكي')),
                        DropdownMenuItem(value: 'other', child: Text('أخرى')),
                      ],
                      onChanged: (value) => setDialogState(() => method = value ?? method),
                    ),
                    DropdownButtonFormField<String?>(
                      value: branchId,
                      decoration: const InputDecoration(labelText: 'الفرع (اختياري)'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('كل الشركة')),
                        ...data.branches.map((row) => DropdownMenuItem<String?>(
                          value: row['id'].toString(),
                          child: Text(row['name'].toString()),
                        )),
                      ],
                      onChanged: (value) => setDialogState(() => branchId = value),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  final parsed = int.tryParse(amount.text.trim());
                  if (category.text.trim().length >= 2 &&
                      description.text.trim().length >= 2 &&
                      parsed != null && parsed > 0) {
                    Navigator.pop(dialogContext, {
                      'category': category.text.trim(),
                      'description': description.text.trim(),
                      'amount': parsed.toString(),
                      'method': method,
                      'branch': branchId,
                    });
                  }
                },
                child: const Text('حفظ المصروف'),
              ),
            ],
          ),
        ),
      ),
    );
    category.dispose();
    description.dispose();
    amount.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.create(
        widget.companyId,
        category: values['category']!,
        description: values['description']!,
        amountMinor: int.parse(values['amount']!),
        paymentMethod: values['method']!,
        branchId: values['branch'],
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ المصروف محلياً؛ ستتم مزامنته وترحيله محاسبياً عند الاتصال')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تسجيل المصروف: ' + error.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('المصروفات التشغيلية'),
            actions: [IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh))],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _future.then(_add),
            icon: const Icon(Icons.add),
            label: const Text('مصروف جديد'),
          ),
          body: FutureBuilder<_ExpenseData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('تعذر تحميل المصروفات: ' + snapshot.error.toString()));
              }
              final rows = [...snapshot.data!.expenses, ..._additionalExpenses];
              final total = rows.fold<int>(0, (sum, row) => sum + ((row['amount_minor'] as num?)?.toInt() ?? 0));
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: const Text('إجمالي المصروفات المعروضة'),
                      trailing: Text(_money(total), style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ),
                  if (rows.isEmpty) const ListTile(title: Text('لا توجد مصروفات مسجلة')),
                  for (final row in rows)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.payments_outlined),
                        title: Text(row['category'].toString()),
                        subtitle: Text(row['description'].toString() + ' · ' + row['payment_method'].toString() +
                            ' · ' + (row['sync_state'] == 'synced' ? 'متزامن' : 'بانتظار المزامنة')),
                        isThreeLine: true,
                        trailing: Text(_money(row['amount_minor'])),
                      ),
                    ),
                  if (_hasMoreExpenses)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: OutlinedButton.icon(
                        onPressed: _loadingMoreExpenses ? null : _loadMoreExpenses,
                        icon: _loadingMoreExpenses
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.expand_more),
                        label: Text(
                          _loadingMoreExpenses
                              ? 'جارٍ تحميل المزيد...'
                              : 'تحميل المزيد من المصروفات',
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
}

class _ExpenseData {
  const _ExpenseData({required this.expenses, required this.branches});

  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> branches;
}
