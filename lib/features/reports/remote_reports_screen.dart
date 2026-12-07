// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as widgets;

import 'remote_reports_repository.dart';

class RemoteReportsScreen extends StatefulWidget {
  const RemoteReportsScreen({
    required this.companyId,
    required this.currencyCode,
    required this.repository,
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final RemoteReportsRepository repository;

  @override
  State<RemoteReportsScreen> createState() => _RemoteReportsScreenState();
}

class _RemoteReportsScreenState extends State<RemoteReportsScreen> {
  late Future<Map<String, dynamic>> _summary;
  DateTime? _dateFrom;
  DateTime? _dateTo;

  @override
  void initState() {
    super.initState();
    _summary = widget.repository.summary(widget.companyId);
  }

  Future<void> _refresh() async {
    final future = widget.repository.summary(
      widget.companyId,
      dateFrom: _dateFrom,
      dateTo: _dateTo,
    );
    setState(() => _summary = future);
    await future;
  }

  Future<void> _copyCsv() async {
    try {
      final csv = await widget.repository.exportSummaryCsv(
        widget.companyId,
        dateFrom: _dateFrom,
        dateTo: _dateTo,
      );
      await Clipboard.setData(ClipboardData(text: csv));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم نسخ تقرير CSV؛ يمكنك لصقه في Excel أو أي جدول بيانات')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تصدير التقرير: $error')),
      );
    }
  }

  Future<void> _chooseDate({required bool isStart}) async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: (isStart ? _dateFrom : _dateTo) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (isStart) {
        _dateFrom = selected;
        if (_dateTo != null && _dateTo!.isBefore(selected)) _dateTo = selected;
      } else {
        _dateTo = selected;
        if (_dateFrom != null && _dateFrom!.isAfter(selected)) _dateFrom = selected;
      }
    });
    await _refresh();
  }

  String _dateLabel(DateTime? value) => value == null
      ? 'غير محدد'
      : '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _money(dynamic value) =>
      '${((value as num?)?.toInt() ?? 0) / 100} ${widget.currencyCode}';

  Widget _metric(String title, String value, IconData icon) => Card(
        child: ListTile(
          leading: CircleAvatar(child: Icon(icon)),
          title: Text(title),
          trailing: Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('التقارير المركزية'),
            actions: [
              IconButton(
                tooltip: 'نسخ التقرير CSV',
                onPressed: _copyCsv,
                icon: const Icon(Icons.file_download_outlined),
              ),
              IconButton(
                tooltip: 'تحديث',
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: FutureBuilder<Map<String, dynamic>>(
            future: _summary,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('تعذر تحميل التقارير: ${snapshot.error}'),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
                      ],
                    ),
                  ),
                );
              }
              final data = snapshot.data!;
              return RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Text('ملخص الشركة من الخادم', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _chooseDate(isStart: true),
                          icon: const Icon(Icons.calendar_today),
                          label: Text('من: ${_dateLabel(_dateFrom)}'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _chooseDate(isStart: false),
                          icon: const Icon(Icons.event),
                          label: Text('إلى: ${_dateLabel(_dateTo)}'),
                        ),
                        if (_dateFrom != null || _dateTo != null)
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _dateFrom = null;
                                _dateTo = null;
                              });
                              _refresh();
                            },
                            icon: const Icon(Icons.clear),
                            label: const Text('مسح الفترة'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _metric('عدد فواتير البيع', '${data['sales_count'] ?? 0}', Icons.receipt_long),
                    _metric('إجمالي المبيعات', _money(data['sales_total_minor']), Icons.point_of_sale),
                    _metric('المبالغ المحصلة', _money(data['sales_paid_minor']), Icons.payments_outlined),
                    _metric('المبالغ المستحقة', _money(data['sales_due_minor']), Icons.account_balance_wallet_outlined),
                    const Divider(height: 24),
                    _metric('عدد المصروفات', '${data['expenses_count'] ?? 0}', Icons.receipt_outlined),
                    _metric('إجمالي المصروفات', _money(data['expenses_total_minor']), Icons.money_off_csred_outlined),
                    _metric('أوامر الشراء', '${data['purchase_orders_count'] ?? 0}', Icons.shopping_cart_outlined),
                    _metric('صافي وحدات المخزون', '${data['stock_units_net'] ?? 0}', Icons.warehouse_outlined),
                    _metric('طلبات الصيانة النشطة', '${data['active_repairs_count'] ?? 0}', Icons.build_circle_outlined),
                    const SizedBox(height: 12),
                    const Text(
                      'هذه المؤشرات مباشرة من قاعدة بيانات الشركة على الخادم، وليست مقتصرة على بيانات هذا الجهاز.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
}
