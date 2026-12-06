// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:intl/intl.dart';

import 'finance_repository.dart';

class RemoteCashScreen extends StatefulWidget {
  const RemoteCashScreen({
    required this.companyId,
    required this.currencyCode,
    required this.repository,
    required this.loadBranches,
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final FinanceRepository repository;
  final Future<List<Map<String, dynamic>>> Function() loadBranches;

  @override
  State<RemoteCashScreen> createState() => _RemoteCashScreenState();
}

class _RemoteCashScreenState extends State<RemoteCashScreen> {
  late Future<_CashData> _future;
  String _directionFilter = 'all';
  String _accountFilter = 'all';
  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_CashData> _load() async {
    final values = await Future.wait([
      widget.repository.accounts(widget.companyId),
      widget.repository.transactions(
        widget.companyId,
        accountId: _accountFilter == 'all' ? null : _accountFilter,
        direction: _directionFilter == 'all' ? null : _directionFilter,
      ),
      widget.loadBranches(),
      widget.repository.ledgerAccounts(widget.companyId),
    ]);
    return _CashData(
      accounts: values[0],
      transactions: values[1],
      branches: values[2],
      ledgerAccounts: values[3],
    );
  }

  void _refresh() => setState(() => _future = _load());

  String _money(dynamic minor) => NumberFormat.currency(name: widget.currencyCode)
      .format((minor as num? ?? 0).toDouble() / 100);

  Future<void> _addAccount(_CashData data) async {
    if (data.branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف فرعاً قبل إنشاء صندوق أو حساب بنكي')),
      );
      return;
    }
    final name = TextEditingController();
    final opening = TextEditingController(text: '0');
    var branchId = data.branches.first['id'].toString();
    var type = 'cash';
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة صندوق أو حساب بنكي'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'اسم الحساب'),
                ),
                DropdownButtonFormField<String>(
                  value: type,
                  decoration: const InputDecoration(labelText: 'النوع'),
                  items: const [
                    DropdownMenuItem(value: 'cash', child: Text('صندوق نقدي')),
                    DropdownMenuItem(value: 'bank', child: Text('حساب بنكي')),
                  ],
                  onChanged: (value) => setDialogState(() => type = value ?? type),
                ),
                DropdownButtonFormField<String>(
                  value: branchId,
                  decoration: const InputDecoration(labelText: 'الفرع'),
                  items: data.branches.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['name'].toString()),
                  )).toList(),
                  onChanged: (value) => setDialogState(() => branchId = value ?? branchId),
                ),
                TextField(
                  controller: opening,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي (أصغر وحدة)'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final amount = int.tryParse(opening.text.trim());
                  if (name.text.trim().length >= 2 && amount != null && amount >= 0) {
                    Navigator.pop(dialogContext, {
                      'name': name.text.trim(),
                      'type': type,
                      'branch': branchId,
                      'opening': amount.toString(),
                    });
                  }
                },
                child: const Text('حفظ الحساب'),
              ),
            ],
          ),
        ),
      ),
    );
    name.dispose();
    opening.dispose();
    if (result == null || !mounted) return;
    try {
      await widget.repository.createAccount(
        widget.companyId,
        branchId: result['branch']!,
        name: result['name']!,
        accountType: result['type']!,
        currencyCode: widget.currencyCode,
        openingBalanceMinor: int.parse(result['opening']!),
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إنشاء الحساب: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _record(_CashData data, String direction) async {
    if (data.accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أنشئ صندوقاً أو حساباً بنكياً أولاً')),
      );
      return;
    }
    final category = TextEditingController();
    final amount = TextEditingController();
    final reference = TextEditingController();
    var accountId = data.accounts.first['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: Text(direction == 'in' ? 'تسجيل مقبوضات' : 'تسجيل مدفوعات'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: accountId,
                  decoration: const InputDecoration(labelText: 'الحساب'),
                  items: data.accounts.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['name'].toString()),
                  )).toList(),
                  onChanged: (value) => setDialogState(() => accountId = value ?? accountId),
                ),
                TextField(
                  controller: category,
                  decoration: const InputDecoration(labelText: 'التصنيف'),
                ),
                TextField(
                  controller: amount,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'المبلغ (أصغر وحدة)'),
                ),
                TextField(
                  controller: reference,
                  decoration: const InputDecoration(labelText: 'المرجع (اختياري)'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final value = int.tryParse(amount.text.trim());
                  if (category.text.trim().length >= 2 && value != null && value > 0) {
                    Navigator.pop(dialogContext, {
                      'account': accountId,
                      'category': category.text.trim(),
                      'amount': value.toString(),
                      'reference': reference.text.trim(),
                    });
                  }
                },
                child: const Text('تسجيل'),
              ),
            ],
          ),
        ),
      ),
    );
    category.dispose();
    amount.dispose();
    reference.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.recordTransaction(
        widget.companyId,
        accountId: values['account']!,
        direction: direction,
        category: values['category']!,
        amountMinor: int.parse(values['amount']!),
        currencyCode: widget.currencyCode,
        reference: values['reference']!.isEmpty ? null : values['reference'],
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تسجيل الحركة: ' + error.toString())),
        );
      }
    }
  }


  Future<void> _reconcile(_CashData data, Map<String, dynamic> transaction) async {
    final targets = data.ledgerAccounts.where((row) =>
      !{'SYS-CASH', 'SYS-BANK', 'SYS-CASH-CLEARING'}.contains(row['code']),
    ).toList(growable: false);
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد حسابات دفتر أستاذ متاحة للتصنيف')),
      );
      return;
    }
    final reason = TextEditingController();
    var targetId = targets.first['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسوية الحركة البنكية'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: targetId,
                  decoration: const InputDecoration(labelText: 'حساب التصنيف'),
                  items: targets.map((row) => DropdownMenuItem(
                    value: row['id'].toString(),
                    child: Text(row['code'].toString() + ' · ' + row['name'].toString()),
                  )).toList(),
                  onChanged: (value) => setDialogState(() => targetId = value ?? targetId),
                ),
                TextField(
                  controller: reason,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'سبب التسوية'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  if (reason.text.trim().length >= 3) {
                    Navigator.pop(dialogContext, {
                      'target': targetId,
                      'reason': reason.text.trim(),
                    });
                  }
                },
                child: const Text('تأكيد التسوية'),
              ),
            ],
          ),
        ),
      ),
    );
    reason.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.reconcileTransaction(
        widget.companyId,
        transactionId: transaction['id'].toString(),
        targetAccountId: values['target']!,
        reason: values['reason']!,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تمت تسوية الحركة وإنشاء القيد المحاسبي')),
        );
        _refresh();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت تسوية الحركة: ' + error.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('الصناديق والبنوك'),
            actions: [
              IconButton(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: FutureBuilder<_CashData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('تعذر تحميل الحسابات: ' + snapshot.error.toString()));
              }
              final data = snapshot.data!;
              final bankAccountIds = data.accounts
                  .where((row) => row['account_type'] == 'bank')
                  .map((row) => row['id'].toString())
                  .toSet();
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _addAccount(data),
                        icon: const Icon(Icons.add),
                        label: const Text('حساب جديد'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _record(data, 'in'),
                        icon: const Icon(Icons.south_west),
                        label: const Text('مقبوضات'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _record(data, 'out'),
                        icon: const Icon(Icons.north_east),
                        label: const Text('مدفوعات'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text('الحسابات والأرصدة', style: Theme.of(context).textTheme.titleLarge),
                  if (data.accounts.isEmpty) const ListTile(title: Text('لا توجد حسابات نقدية بعد')),
                  for (final row in data.accounts)
                    Card(
                      child: ListTile(
                        leading: Icon(row['account_type'] == 'bank'
                            ? Icons.account_balance
                            : Icons.payments_outlined),
                        title: Text(row['name'].toString()),
                        subtitle: Text(row['account_type'].toString() + ' · ' + row['currency_code'].toString()),
                        trailing: Text(_money(row['balance_minor'])),
                      ),
                    ),
                  const Divider(height: 28),
                  Row(
                    children: [
                      Expanded(
                        child: Text('آخر الحركات', style: Theme.of(context).textTheme.titleLarge),
                      ),
                      DropdownButton<String>(
                        value: _directionFilter,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 'all', child: Text('الكل')),
                          DropdownMenuItem(value: 'in', child: Text('مقبوضات')),
                          DropdownMenuItem(value: 'out', child: Text('مدفوعات')),
                        ],
                        onChanged: (value) {
                          if (value == null || value == _directionFilter) return;
                          setState(() {
                            _directionFilter = value;
                            _future = _load();
                          });
                        },
                      ),
                    ],
                  ),
                  DropdownButtonFormField<String>(
                    value: data.accounts.any((row) => row['id'].toString() == _accountFilter)
                        ? _accountFilter
                        : 'all',
                    decoration: const InputDecoration(
                      labelText: 'تصفية حسب الصندوق أو الحساب البنكي',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem(value: 'all', child: Text('جميع الحسابات')),
                      ...data.accounts.map((row) => DropdownMenuItem(
                        value: row['id'].toString(),
                        child: Text(row['name'].toString()),
                      )),
                    ],
                    onChanged: (value) {
                      if (value == null || value == _accountFilter) return;
                      setState(() {
                        _accountFilter = value;
                        _future = _load();
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  if (data.transactions.isEmpty) const ListTile(title: Text('لا توجد حركات مسجلة')),
                  for (final row in data.transactions)
                    ListTile(
                      leading: Icon(
                        row['direction'] == 'in' ? Icons.call_received : Icons.call_made,
                        color: row['direction'] == 'in' ? Colors.green : Colors.orange,
                      ),
                      title: Text(row['category'].toString()),
                      subtitle: Text([
                        if ((row['reference'] ?? '').toString().isNotEmpty) row['reference'].toString(),
                        if (row['reconciled_at'] != null) 'تمت التسوية',
                      ].join(' · ')),
                      trailing: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 2,
                        children: [
                          Text((row['direction'] == 'in' ? '+' : '-') + _money(row['amount_minor'])),
                          if (bankAccountIds.contains(row['account_id']?.toString()) && row['reconciled_at'] == null)
                            IconButton(
                              tooltip: 'تسوية الحركة البنكية',
                              onPressed: () => _reconcile(data, row),
                              icon: const Icon(Icons.fact_check_outlined),
                            ),
                          if (row['reconciled_at'] != null)
                            const Icon(Icons.verified_outlined, color: Colors.green),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );
}

class _CashData {
  const _CashData({
    required this.accounts,
    required this.transactions,
    required this.branches,
    required this.ledgerAccounts,
  });

  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> branches;
  final List<Map<String, dynamic>> ledgerAccounts;
}
