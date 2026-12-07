// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:intl/intl.dart';

import 'accounting_repository.dart';

class AccountingScreen extends StatefulWidget {
  const AccountingScreen({
    required this.companyId,
    required this.repository,
    this.currencyCode = 'GBP',
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final AccountingRepository repository;

  @override
  State<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends State<AccountingScreen> {
  late Future<_AccountingData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_AccountingData> _load() async {
    final values = await Future.wait([
      widget.repository.accounts(widget.companyId),
      widget.repository.trialBalance(widget.companyId),
      widget.repository.journalEntries(widget.companyId),
    ]);
    return _AccountingData(
      accounts: values[0] as List<Map<String, dynamic>>,
      trial: values[1] as Map<String, dynamic>,
      entries: values[2] as List<Map<String, dynamic>>,
    );
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _closeCurrentPeriod() async {
    final today = DateTime.now();
    final startsOn = DateTime(today.year, today.month, 1);
    String dateText(DateTime value) {
      return '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
    }
    final reason = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إغلاق الفترة المحاسبية'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('سيتم إغلاق الفترة من ${dateText(startsOn)} حتى ${dateText(today)} ومنع ترحيل قيود جديدة خلالها.'),
              TextField(
                controller: reason,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'سبب الإغلاق'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, reason.text.trim().length >= 3),
              child: const Text('تأكيد الإغلاق'),
            ),
          ],
        ),
      ),
    );
    final closeReason = reason.text.trim();
    reason.dispose();
    if (accepted != true || closeReason.length < 3 || !mounted) return;
    try {
      await widget.repository.closeAccountingPeriod(
        widget.companyId,
        startsOn: dateText(startsOn),
        endsOn: dateText(today),
        reason: closeReason,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إغلاق الفترة المحاسبية حتى اليوم')),
        );
        _refresh();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إغلاق الفترة: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _showAccountingPeriods() async {
    try {
      final periods = await widget.repository.accountingPeriods(widget.companyId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('سجل الفترات المحاسبية'),
            content: SizedBox(
              width: 420,
              child: periods.isEmpty
                  ? const Text('لا توجد فترات مغلقة حتى الآن')
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: periods.length,
                      separatorBuilder: (_, __) => const Divider(),
                      itemBuilder: (context, index) {
                        final period = periods[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.lock_outline),
                          title: Text(
                            '${period['starts_on']} — ${period['ends_on']}',
                          ),
                          subtitle: Text(
                            'السبب: ${period['reason'] ?? 'غير محدد'}',
                          ),
                          trailing: const Chip(label: Text('مغلقة')),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل سجل الفترات: ' + error.toString())),
        );
      }
    }
  }

  String _money(dynamic minor) => NumberFormat.currency(name: widget.currencyCode)
      .format((minor as num? ?? 0).toDouble() / 100);

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('المحاسبة'),
            actions: [
              IconButton(
                tooltip: 'سجل الفترات المحاسبية',
                onPressed: _showAccountingPeriods,
                icon: const Icon(Icons.history),
              ),
              IconButton(
                tooltip: 'إغلاق الفترة حتى اليوم',
                onPressed: _closeCurrentPeriod,
                icon: const Icon(Icons.lock_clock_outlined),
              ),
              IconButton(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                tooltip: 'تحديث',
              ),
            ],
          ),
          floatingActionButton: FutureBuilder<_AccountingData>(
            future: _future,
            builder: (context, snapshot) {
              if (!snapshot.hasData || snapshot.data!.accounts.length < 2) {
                return const SizedBox.shrink();
              }
              return FloatingActionButton.extended(
                onPressed: () => _showPostDialog(snapshot.data!.accounts),
                icon: const Icon(Icons.add),
                label: const Text('قيد جديد'),
              );
            },
          ),
          body: FutureBuilder<_AccountingData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text('تعذر تحميل الحسابات: ' + snapshot.error.toString()),
                );
              }
              final data = snapshot.data!;
              final trial = data.trial;
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('ميزان المراجعة',
                              style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 12),
                          _totalRow('إجمالي المدين',
                              _money(trial['total_debit_minor'])),
                          _totalRow('إجمالي الدائن',
                              _money(trial['total_credit_minor'])),
                          const SizedBox(height: 8),
                          Chip(
                            label: Text(trial['is_balanced'] == true
                                ? 'الميزان متوازن'
                                : 'يوجد فرق'),
                            avatar: Icon(
                              trial['is_balanced'] == true
                                  ? Icons.check_circle
                                  : Icons.warning,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('دليل الحسابات',
                      style: Theme.of(context).textTheme.titleMedium),
                  for (final account in data.accounts)
                    ListTile(
                      dense: true,
                      title: Text(account['code'].toString() +
                          ' - ' +
                          account['name'].toString()),
                      subtitle: Text(account['account_type'].toString()),
                    ),
                  const Divider(),
                  Text('آخر القيود',
                      style: Theme.of(context).textTheme.titleMedium),
                  if (data.entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('لا توجد قيود مرحّلة بعد'),
                    ),
                  for (final entry in data.entries)
                    ListTile(
                      onTap: () => _showEntryDetails(entry),
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text(entry['entry_number'].toString() +
                          ' · ' +
                          entry['description'].toString()),
                      subtitle: Text(
                        _money(entry['total_debit_minor']) +
                            (entry['reversal_of_id'] != null
                                ? ' · قيد عكسي'
                                : entry['is_reversed'] == true
                                    ? ' · تم عكسه'
                                    : ' · مرحّل'),
                      ),
                      trailing: entry['reversal_of_id'] == null &&
                              entry['is_reversed'] != true
                          ? IconButton(
                              tooltip: 'عكس القيد',
                              icon: const Icon(Icons.undo),
                              onPressed: () => _showReverseDialog(entry),
                            )
                          : const Icon(Icons.verified_outlined),
                    ),
                ],
              );
            },
          ),
        ),
      );


  Future<void> _showEntryDetails(Map<String, dynamic> entry) async {
    try {
      final detail = await widget.repository.journalEntryDetails(
        widget.companyId,
        entry['id'].toString(),
      );
      if (!mounted) return;
      final lines = (detail['lines'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: Text('تفاصيل القيد ' + detail['entry_number'].toString()),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(detail['description'].toString()),
                    if ((detail['reference'] ?? '').toString().isNotEmpty)
                      Text('المرجع: ' + detail['reference'].toString()),
                    Text('التاريخ: ' + detail['posted_at'].toString()),
                    const Divider(),
                    for (final line in lines)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(line['account_code'].toString() + ' · ' +
                            line['account_name'].toString()),
                        subtitle: Text((line['description'] ?? '').toString()),
                        trailing: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('مدين: ' + _money(line['debit_minor'])),
                            Text('دائن: ' + _money(line['credit_minor'])),
                          ],
                        ),
                      ),
                    const Divider(),
                    _totalRow('إجمالي المدين', _money(detail['total_debit_minor'])),
                    _totalRow('إجمالي الدائن', _money(detail['total_credit_minor'])),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل تفاصيل القيد: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _showPostDialog(List<Map<String, dynamic>> accounts) async {
    if (accounts.length < 2) return;
    final number = TextEditingController(
      text: 'JE-' + DateTime.now().millisecondsSinceEpoch.toString(),
    );
    final description = TextEditingController();
    final amount = TextEditingController();
    var debitId = accounts.first['id'].toString();
    var creditId = accounts[1]['id'].toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('ترحيل قيد يومية'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: number,
                    decoration: const InputDecoration(labelText: 'رقم القيد'),
                  ),
                  TextField(
                    controller: description,
                    decoration: const InputDecoration(labelText: 'البيان'),
                  ),
                  DropdownButtonFormField<String>(
                    value: debitId,
                    decoration: const InputDecoration(labelText: 'الحساب المدين'),
                    items: accounts.map((row) => DropdownMenuItem(
                      value: row['id'].toString(),
                      child: Text(row['code'].toString() + ' - ' + row['name'].toString()),
                    )).toList(),
                    onChanged: (value) => setDialogState(() => debitId = value ?? debitId),
                  ),
                  DropdownButtonFormField<String>(
                    value: creditId,
                    decoration: const InputDecoration(labelText: 'الحساب الدائن'),
                    items: accounts.map((row) => DropdownMenuItem(
                      value: row['id'].toString(),
                      child: Text(row['code'].toString() + ' - ' + row['name'].toString()),
                    )).toList(),
                    onChanged: (value) => setDialogState(() => creditId = value ?? creditId),
                  ),
                  TextField(
                    controller: amount,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'المبلغ بأصغر وحدة نقدية',
                      helperText: 'مثال: 1250 = 12.50',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  final value = int.tryParse(amount.text.trim());
                  if (number.text.trim().isNotEmpty &&
                      description.text.trim().length >= 2 &&
                      value != null && value > 0 && debitId != creditId) {
                    Navigator.pop(dialogContext, true);
                  }
                },
                child: const Text('ترحيل القيد'),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true && mounted) {
      try {
        final value = int.parse(amount.text.trim());
        await widget.repository.postJournalEntry(
          widget.companyId,
          entryNumber: number.text,
          description: description.text,
          lines: [
            {'account_id': debitId, 'debit_minor': value, 'credit_minor': 0},
            {'account_id': creditId, 'debit_minor': 0, 'credit_minor': value},
          ],
        );
        if (mounted) {
          _refresh();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم ترحيل القيد المتوازن')),
          );
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر ترحيل القيد: ' + error.toString())),
          );
        }
      }
    }
    number.dispose();
    description.dispose();
    amount.dispose();
  }


  Future<void> _showReverseDialog(Map<String, dynamic> entry) async {
    final reason = TextEditingController();
    final reversalNumber = 'REV-' + DateTime.now().millisecondsSinceEpoch.toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: AlertDialog(
          title: const Text('عكس القيد المحاسبي'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('سيُنشأ قيد عكسي مستقل للقيد ${entry['entry_number']}، ولن يتم حذف القيد الأصلي.'),
              const SizedBox(height: 12),
              TextField(
                controller: reason,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'سبب العكس',
                  hintText: 'اكتب سبباً واضحاً لا يقل عن 3 أحرف',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                if (reason.text.trim().length >= 3) {
                  Navigator.pop(dialogContext, true);
                }
              },
              child: const Text('إنشاء القيد العكسي'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      try {
        await widget.repository.reverseJournalEntry(
          widget.companyId,
          entryId: entry['id'].toString(),
          reversalEntryNumber: reversalNumber,
          reason: reason.text,
        );
        if (mounted) {
          _refresh();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم إنشاء القيد العكسي مع الحفاظ على القيد الأصلي')),
          );
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر عكس القيد: ' + error.toString())),
          );
        }
      }
    }
    reason.dispose();
  }

  Widget _totalRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _AccountingData {
  const _AccountingData({
    required this.accounts,
    required this.trial,
    required this.entries,
  });

  final List<Map<String, dynamic>> accounts;
  final Map<String, dynamic> trial;
  final List<Map<String, dynamic>> entries;
}
