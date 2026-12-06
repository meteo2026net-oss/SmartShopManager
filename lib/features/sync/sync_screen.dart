// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_const_constructors

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/database/store_repository.dart';
import '../../core/sync/sync_repository.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({
    required this.api,
    required this.remoteCompanyId,
    super.key,
  });

  final ApiClient api;
  final String remoteCompanyId;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final StoreRepository _store = StoreRepository();
  late Future<_SyncData> _data;
  bool _running = false;
  String? _localCompanyId;
  String? _cashAccountId;
  SyncReport? _report;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_SyncData> _load() async {
    final values = await Future.wait([
      _store.listCompanies(),
      widget.api.get('/api/v1/cash-accounts', companyId: widget.remoteCompanyId),
    ]);
    return _SyncData(
      localCompanies: values[0] as List<Map<String, Object?>>,
      cashAccounts: (values[1] as List).cast<Map>(),
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _data = next);
    await next;
  }

  Future<void> _startSync(_SyncData data) async {
    final localId = _localCompanyId ?? (data.localCompanies.isEmpty ? null : data.localCompanies.first['id']?.toString());
    if (localId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد شركة محلية لمزامنتها')));
      return;
    }
    setState(() {
      _running = true;
      _report = null;
    });
    try {
      final report = await SyncRepository(api: widget.api, store: _store).pushPending(
        localCompanyId: localId,
        remoteCompanyId: widget.remoteCompanyId,
        cashAccountId: _cashAccountId,
      );
      if (!mounted) return;
      setState(() => _report = report);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المزامنة: $error')));
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('مزامنة البيانات المحلية'),
        actions: [IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh), tooltip: 'تحديث')],
      ),
      body: FutureBuilder<_SyncData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('تعذر تحميل بيانات المزامنة: ${snapshot.error}'));
          }
          final data = snapshot.data!;
          if (data.localCompanies.isEmpty) {
            return const Center(child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('لا توجد شركة محلية في قاعدة SQLite. أنشئ مساحة عمل محلية أولاً.'),
            ));
          }
          final localId = _localCompanyId ?? data.localCompanies.first['id'].toString();
          final cashId = _cashAccountId ?? (data.cashAccounts.isEmpty ? null : data.cashAccounts.first['id'].toString());
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('ربط قاعدة الهاتف بالشركة السحابية', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('سيتم إرسال عناصر قائمة الانتظار المحلية إلى الشركة السحابية الحالية. اختر الشركة المحلية المطابقة قبل البدء.'),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: localId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الشركة المحلية'),
                    items: data.localCompanies.map((company) => DropdownMenuItem<String>(
                      value: company['id'].toString(),
                      child: Text(company['name'].toString()),
                    )).toList(),
                    onChanged: _running ? null : (value) => setState(() => _localCompanyId = value),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: cashId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'حساب استلام المدفوعات المحلية (اختياري)'),
                    items: [
                      const DropdownMenuItem<String>(value: null, child: Text('عدم تحديد حساب')),
                      ...data.cashAccounts.map((account) => DropdownMenuItem<String>(
                        value: account['id'].toString(),
                        child: Text(account['name'].toString()),
                      )),
                    ],
                    onChanged: _running ? null : (value) => setState(() => _cashAccountId = value),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _running ? null : () => _startSync(data),
                      icon: _running
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.sync),
                      label: Text(_running ? 'جارٍ إرسال البيانات...' : 'بدء إرسال البيانات المعلقة'),
                    ),
                  ),
                ]),
              )),
              if (_report != null) ...[
                Card(child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('نتيجة المزامنة', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text('تمت مزامنة ${_report!.completed} عملية'),
                    Text('عمليات تحتاج إلى معالجة: ${_report!.failed}'),
                    if (_report!.errors.isNotEmpty) ...[
                      const Divider(),
                      ..._report!.errors.map((error) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      )),
                    ],
                  ]),
                )),
              ],
              const Card(child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('هذه نسخة مزامنة دفع أحادي الاتجاه لعناصر outbox المدعومة. لا تقوم بعد بجلب تعديلات الخادم إلى الهاتف أو حل تعارضات تحرير السجل نفسه. راجع الأخطاء قبل إعادة المحاولة.'),
              )),
            ],
          );
        },
      ),
    ),
  );
}

class _SyncData {
  const _SyncData({required this.localCompanies, required this.cashAccounts});
  final List<Map<String, Object?>> localCompanies;
  final List<Map> cashAccounts;
}
