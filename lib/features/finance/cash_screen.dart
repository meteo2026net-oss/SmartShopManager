// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/cash_repository.dart';
import '../../core/database/products_repository.dart';

class CashScreen extends StatefulWidget {
  const CashScreen({required this.companyId, required this.currencyCode, super.key});
  final String companyId;
  final String currencyCode;
  @override
  State<CashScreen> createState() => _CashScreenState();
}

class _CashScreenState extends State<CashScreen> {
  final _cash = CashRepository();
  final _catalog = ProductsRepository();
  late Future<List<Map<String, Object?>>> _accounts;
  late Future<List<Map<String, Object?>>> _transactions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _accounts = _cash.listAccounts(companyId: widget.companyId);
    _transactions = _cash.listTransactions(companyId: widget.companyId);
    if (mounted) setState(() {});
  }

  Future<void> _addAccount() async {
    final branches = await _catalog.listBranches(widget.companyId);
    if (!mounted) return;
    if (branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أضف فرعاً قبل إنشاء صندوق أو حساب بنكي')));
      return;
    }
    final name = TextEditingController();
    final opening = TextEditingController(text: '0');
    String branchId = branches.first['id']! as String;
    String type = 'cash';
    final draft = await showDialog<_AccountDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة صندوق / حساب'),
          content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم الحساب')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: branchId, decoration: const InputDecoration(labelText: 'الفرع'),
              items: branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(),
              onChanged: (v) { if (v != null) setDialogState(() => branchId = v); },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: type, decoration: const InputDecoration(labelText: 'النوع'),
              items: const [DropdownMenuItem(value: 'cash', child: Text('صندوق نقدي')), DropdownMenuItem(value: 'bank', child: Text('حساب بنكي'))],
              onChanged: (v) { if (v != null) setDialogState(() => type = v); },
            ),
            const SizedBox(height: 10),
            TextField(controller: opening, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي (أصغر وحدة نقدية)')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              final value = int.tryParse(opening.text.trim());
              if (name.text.trim().isEmpty || value == null || value < 0) return;
              Navigator.pop(ctx, _AccountDraft(name.text.trim(), branchId, type, value));
            }, child: const Text('حفظ الحساب')),
          ],
        ),
      )),
    );
    name.dispose(); opening.dispose();
    if (draft == null || !mounted) return;
    try {
      await _cash.createAccount(
        id: const Uuid().v4(), companyId: widget.companyId, branchId: draft.branchId,
        name: draft.name, accountType: draft.type, currencyCode: widget.currencyCode,
        openingBalanceMinor: draft.opening,
      );
      if (mounted) { _load(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إنشاء الحساب'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء الحساب: $error')));
    }
  }

  Future<void> _addTransaction(List<Map<String, Object?>> accounts) async {
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أنشئ صندوقاً أو حساباً بنكياً أولاً')));
      return;
    }
    final amount = TextEditingController();
    final category = TextEditingController();
    final reference = TextEditingController();
    final notes = TextEditingController();
    String accountId = accounts.first['id']! as String;
    String direction = 'in';
    final draft = await showDialog<_TransactionDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تسجيل حركة مالية'),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: accountId, decoration: const InputDecoration(labelText: 'الصندوق / الحساب'),
              items: accounts.map((a) => DropdownMenuItem(value: a['id']! as String, child: Text('${a['name']} — ${a['branch_name']}'))).toList(),
              onChanged: (v) { if (v != null) setDialogState(() => accountId = v); },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: direction, decoration: const InputDecoration(labelText: 'نوع الحركة'),
              items: const [DropdownMenuItem(value: 'in', child: Text('قبض / إيراد')), DropdownMenuItem(value: 'out', child: Text('دفع / مصروف'))],
              onChanged: (v) { if (v != null) setDialogState(() => direction = v); },
            ),
            const SizedBox(height: 10),
            TextField(controller: category, decoration: const InputDecoration(labelText: 'التصنيف (مثلاً: مبيعات، إيجار، رواتب)')),
            const SizedBox(height: 10),
            TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ (أصغر وحدة نقدية)')),
            const SizedBox(height: 10),
            TextField(controller: reference, decoration: const InputDecoration(labelText: 'رقم مرجعي (اختياري)')),
            const SizedBox(height: 10),
            TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)')),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              final value = int.tryParse(amount.text.trim());
              if (category.text.trim().isEmpty || value == null || value <= 0) return;
              Navigator.pop(ctx, _TransactionDraft(accountId, direction, category.text.trim(), value, reference.text.trim(), notes.text.trim()));
            }, child: const Text('تسجيل الحركة')),
          ],
        ),
      )),
    );
    amount.dispose(); category.dispose(); reference.dispose(); notes.dispose();
    if (draft == null || !mounted) return;
    final account = accounts.firstWhere((a) => a['id'] == draft.accountId);
    try {
      await _cash.recordTransaction(
        id: const Uuid().v4(), companyId: widget.companyId, branchId: account['branch_id']! as String,
        accountId: draft.accountId, direction: draft.direction, category: draft.category,
        amountMinor: draft.amount, currencyCode: widget.currencyCode,
        reference: draft.reference, notes: draft.notes,
      );
      if (mounted) { _load(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل الحركة المالية'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تسجيل الحركة: $error')));
    }
  }

  Widget _accountCard(Map<String, Object?> account) {
    final balance = (account['balance_minor'] as num?)?.toInt() ?? 0;
    final isCash = account['account_type'] == 'cash';
    return Card(child: ListTile(
      leading: CircleAvatar(child: Icon(isCash ? Icons.point_of_sale : Icons.account_balance)),
      title: Text(account['name'].toString()),
      subtitle: Text(isCash ? 'صندوق نقدي' : 'حساب بنكي'),
      trailing: Text('$balance ${widget.currencyCode}', style: const TextStyle(fontWeight: FontWeight.bold)),
    ));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('الصناديق والمصروفات'), actions: [
        IconButton(tooltip: 'تحديث', onPressed: _load, icon: const Icon(Icons.refresh)),
      ]),
      floatingActionButton: FutureBuilder<List<Map<String, Object?>>>(future: _accounts, builder: (context, snapshot) {
        final accounts = snapshot.data ?? [];
        return FloatingActionButton.extended(
          onPressed: () => _addTransaction(accounts),
          icon: const Icon(Icons.add),
          label: const Text('حركة مالية'),
        );
      }),
      body: FutureBuilder<List<Map<String, Object?>>>(future: _accounts, builder: (context, accountSnapshot) {
        if (accountSnapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (accountSnapshot.hasError) return Center(child: Text('تعذر تحميل الحسابات: ${accountSnapshot.error}'));
        final accounts = accountSnapshot.data ?? [];
        return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), children: [
          Row(children: [
            Expanded(child: Text('الصناديق والحسابات', style: Theme.of(context).textTheme.titleLarge)),
            OutlinedButton.icon(onPressed: _addAccount, icon: const Icon(Icons.add), label: const Text('حساب جديد')),
          ]),
          if (accounts.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد صناديق أو حسابات بعد.')),
          ...accounts.map(_accountCard),
          const Divider(height: 28),
          Text('آخر الحركات المالية', style: Theme.of(context).textTheme.titleLarge),
          FutureBuilder<List<Map<String, Object?>>>(future: _transactions, builder: (context, txSnapshot) {
            if (txSnapshot.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
            if (txSnapshot.hasError) return Text('تعذر تحميل الحركات: ${txSnapshot.error}');
            final rows = txSnapshot.data ?? [];
            if (rows.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد حركات مالية مسجلة.'));
            return Column(children: rows.map((tx) {
              final incoming = tx['direction'] == 'in';
              return Card(child: ListTile(
                leading: Icon(incoming ? Icons.south_west : Icons.north_east, color: incoming ? Colors.green : Colors.red),
                title: Text(tx['category'].toString()),
                subtitle: Text('${tx['account_name']} • ${tx['reference'] ?? 'بدون مرجع'}'),
                trailing: Text('${incoming ? '+' : '-'}${tx['amount_minor']} ${widget.currencyCode}'),
              ));
            }).toList());
          }),
          const Padding(padding: EdgeInsets.only(top: 12), child: Text('المبالغ تُسجل بأصغر وحدة نقدية. هذه شاشة سجل نقدي محلي وليست نظام محاسبة مزدوج القيد أو مزامنة مصرفية.', style: TextStyle(fontSize: 12, color: Colors.black54))),
        ]);
      }),
    ),
  );
}

class _AccountDraft {
  const _AccountDraft(this.name, this.branchId, this.type, this.opening);
  final String name, branchId, type;
  final int opening;
}

class _TransactionDraft {
  const _TransactionDraft(this.accountId, this.direction, this.category, this.amount, this.reference, this.notes);
  final String accountId, direction, category, reference, notes;
  final int amount;
}
