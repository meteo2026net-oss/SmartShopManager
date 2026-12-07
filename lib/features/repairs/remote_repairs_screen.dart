// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;

import 'remote_repairs_repository.dart';

class RemoteRepairsScreen extends StatefulWidget {
  const RemoteRepairsScreen({
    required this.companyId,
    required this.repository,
    required this.loadBranches,
    super.key,
  });

  final String companyId;
  final RemoteRepairsRepository repository;
  final Future<List<Map<String, dynamic>>> Function() loadBranches;

  @override
  State<RemoteRepairsScreen> createState() => _RemoteRepairsScreenState();
}

class _RemoteRepairsScreenState extends State<RemoteRepairsScreen> {
  late Future<_RepairData> _future;
  static const int _repairPageSize = 50;
  final List<Map<String, dynamic>> _additionalRepairs = [];
  final Set<String> _knownRepairIds = {};
  int _repairOffset = 0;
  bool _hasMoreRepairs = false;
  bool _loadingMoreRepairs = false;
  int _repairRequestGeneration = 0;

  static const Map<String, List<String>> _next = {
    'received': ['diagnosing', 'cancelled'],
    'diagnosing': ['awaiting_approval', 'approved', 'cancelled'],
    'awaiting_approval': ['approved', 'cancelled'],
    'approved': ['in_progress', 'cancelled'],
    'in_progress': ['ready', 'cancelled'],
    'ready': ['in_progress', 'delivered'],
  };

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_RepairData> _load() async {
    final generation = _repairRequestGeneration;
    final values = await Future.wait([
      widget.repository.list(widget.companyId, limit: _repairPageSize, offset: 0),
      widget.loadBranches(),
    ]);
    if (generation == _repairRequestGeneration) {
      _repairOffset = values[0].length;
      _hasMoreRepairs = values[0].length == _repairPageSize;
      _additionalRepairs.clear();
      _knownRepairIds
        ..clear()
        ..addAll(values[0].map((row) => row['id'].toString()));
      _loadingMoreRepairs = false;
    }
    return _RepairData(repairs: values[0], branches: values[1]);
  }

  void _refresh() {
    _repairRequestGeneration++;
    setState(() {
      _repairOffset = 0;
      _hasMoreRepairs = false;
      _loadingMoreRepairs = false;
      _additionalRepairs.clear();
      _knownRepairIds.clear();
      _future = _load();
    });
  }

  Future<void> _loadMoreRepairs() async {
    if (_loadingMoreRepairs || !_hasMoreRepairs) return;
    final generation = _repairRequestGeneration;
    setState(() => _loadingMoreRepairs = true);
    try {
      final page = await widget.repository.list(
        widget.companyId,
        limit: _repairPageSize,
        offset: _repairOffset,
      );
      if (!mounted || generation != _repairRequestGeneration) return;
      final newRows = page.where((row) => _knownRepairIds.add(row['id'].toString()));
      setState(() {
        _additionalRepairs.addAll(newRows);
        _repairOffset += page.length;
        _hasMoreRepairs = page.length == _repairPageSize;
        _loadingMoreRepairs = false;
      });
    } catch (error) {
      if (!mounted || generation != _repairRequestGeneration) return;
      setState(() => _loadingMoreRepairs = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تحميل المزيد من طلبات الصيانة: ' + error.toString())),
      );
    }
  }

  String _label(String status) {
    const labels = {
      'received': 'تم الاستلام',
      'diagnosing': 'قيد التشخيص',
      'awaiting_approval': 'بانتظار الموافقة',
      'approved': 'تمت الموافقة',
      'in_progress': 'قيد الإصلاح',
      'ready': 'جاهز للتسليم',
      'delivered': 'تم التسليم',
      'cancelled': 'ملغى',
    };
    return labels[status] ?? status;
  }

  Future<void> _create(_RepairData data) async {
    if (data.branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف فرعاً قبل تسجيل طلب صيانة')),
      );
      return;
    }
    final ticket = TextEditingController(
      text: 'REP-' + DateTime.now().millisecondsSinceEpoch.toString(),
    );
    final customer = TextEditingController();
    final phone = TextEditingController();
    final device = TextEditingController();
    final issue = TextEditingController();
    final estimate = TextEditingController();
    var branchId = data.branches.first['id'].toString();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: widgets.TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل جهاز للصيانة'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: ticket, decoration: const InputDecoration(labelText: 'رقم التذكرة')),
                    TextField(controller: customer, decoration: const InputDecoration(labelText: 'اسم العميل')),
                    TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'الهاتف (اختياري)')),
                    TextField(controller: device, decoration: const InputDecoration(labelText: 'نوع الجهاز ووصفه')),
                    TextField(controller: issue, maxLines: 3, decoration: const InputDecoration(labelText: 'العطل المبلغ عنه')),
                    TextField(controller: estimate, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'التكلفة التقديرية (أصغر وحدة)')),
                    DropdownButtonFormField<String>(
                      initialValue: branchId,
                      decoration: const InputDecoration(labelText: 'فرع الاستلام'),
                      items: data.branches.map((row) => DropdownMenuItem(
                        value: row['id'].toString(),
                        child: Text(row['name'].toString()),
                      )).toList(),
                      onChanged: (value) => setDialogState(() => branchId = value ?? branchId),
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
                  final cost = estimate.text.trim();
                  final parsed = cost.isEmpty ? 0 : int.tryParse(cost);
                  if (ticket.text.trim().isNotEmpty &&
                      customer.text.trim().length >= 2 &&
                      device.text.trim().length >= 2 &&
                      issue.text.trim().length >= 3 &&
                      parsed != null && parsed >= 0) {
                    Navigator.pop(dialogContext, {
                      'ticket': ticket.text.trim(),
                      'customer': customer.text.trim(),
                      'phone': phone.text.trim(),
                      'device': device.text.trim(),
                      'issue': issue.text.trim(),
                      'estimate': parsed.toString(),
                      'branch': branchId,
                    });
                  }
                },
                child: const Text('حفظ طلب الصيانة'),
              ),
            ],
          ),
        ),
      ),
    );
    ticket.dispose();
    customer.dispose();
    phone.dispose();
    device.dispose();
    issue.dispose();
    estimate.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.create(
        widget.companyId,
        branchId: values['branch']!,
        ticketNumber: values['ticket']!,
        customerName: values['customer']!,
        customerPhone: values['phone']!.isEmpty ? null : values['phone'],
        deviceDescription: values['device']!,
        reportedIssue: values['issue']!,
        estimatedCostMinor: int.parse(values['estimate']!),
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تسجيل طلب الصيانة')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تسجيل الطلب: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _changeStatus(Map<String, dynamic> repair, String status) async {
    try {
      await widget.repository.updateStatus(
        widget.companyId,
        repair['id'].toString(),
        status: status,
      );
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحديث الحالة: ' + error.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('طلبات الصيانة'),
            actions: [
              IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
            ],
          ),
          body: FutureBuilder<_RepairData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('تعذر تحميل طلبات الصيانة: ' + snapshot.error.toString()));
              }
              final data = snapshot.data!;
              final repairs = [...data.repairs, ..._additionalRepairs];
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  FilledButton.icon(
                    onPressed: () => _create(data),
                    icon: const Icon(Icons.add),
                    label: const Text('طلب صيانة جديد'),
                  ),
                  const SizedBox(height: 8),
                  if (repairs.isEmpty) const ListTile(title: Text('لا توجد طلبات صيانة مسجلة')),
                  for (final row in repairs)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.build_circle_outlined),
                        title: Text(row['ticket_number'].toString() + ' · ' + row['device_description'].toString()),
                        subtitle: Text(row['customer_name'].toString() + ' · ' + _label(row['status'].toString())),
                        isThreeLine: true,
                        trailing: PopupMenuButton<String>(
                          tooltip: 'تحديث حالة الصيانة',
                          onSelected: (value) => _changeStatus(row, value),
                          itemBuilder: (context) => (_next[row['status']] ?? const <String>[])
                              .map((value) => PopupMenuItem(
                                    value: value,
                                    child: Text(_label(value)),
                                  ))
                              .toList(),
                        ),
                      ),
                    ),
                  if (_hasMoreRepairs)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: OutlinedButton.icon(
                        onPressed: _loadingMoreRepairs ? null : _loadMoreRepairs,
                        icon: _loadingMoreRepairs
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.expand_more),
                        label: Text(
                          _loadingMoreRepairs
                              ? 'جارٍ تحميل المزيد...'
                              : 'تحميل المزيد من طلبات الصيانة',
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

class _RepairData {
  const _RepairData({required this.repairs, required this.branches});

  final List<Map<String, dynamic>> repairs;
  final List<Map<String, dynamic>> branches;
}
