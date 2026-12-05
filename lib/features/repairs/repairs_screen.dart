// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/products_repository.dart';
import '../../core/database/store_repository.dart';

class RepairsScreen extends StatefulWidget {
  const RepairsScreen({required this.companyId, super.key});
  final String companyId;
  @override
  State<RepairsScreen> createState() => _RepairsScreenState();
}

class _RepairsScreenState extends State<RepairsScreen> {
  final _store = StoreRepository();
  final _products = ProductsRepository();
  late Future<List<Map<String, Object?>>> _orders;

  @override
  void initState() {
    super.initState();
    _orders = _store.listRepairOrders(companyId: widget.companyId);
  }

  void _refresh() => setState(() => _orders = _store.listRepairOrders(companyId: widget.companyId));

  String _label(String status) => switch (status) {
    'received' => 'تم الاستلام',
    'diagnosing' => 'قيد التشخيص',
    'waitingForApproval' => 'بانتظار موافقة العميل',
    'waitingForParts' => 'بانتظار قطع الغيار',
    'inProgress' => 'قيد الإصلاح',
    'qualityCheck' => 'فحص الجودة',
    'readyForPickup' => 'جاهز للتسليم',
    'delivered' => 'تم التسليم',
    'cancelled' => 'ملغى',
    _ => status,
  };

  Future<void> _create() async {
    final branches = await _products.listBranches(widget.companyId);
    if (!mounted) return;
    if (branches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أنشئ فرعاً أولاً')));
      return;
    }
    final ticket = TextEditingController(text: 'R-${DateTime.now().millisecondsSinceEpoch}');
    final customer = TextEditingController();
    final phone = TextEditingController();
    final device = TextEditingController();
    final issue = TextEditingController();
    String branchId = branches.first['id']! as String;
    final draft = await showDialog<_RepairDraft>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('فتح طلب صيانة'),
          content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: ticket, decoration: const InputDecoration(labelText: 'رقم التذكرة')),
            const SizedBox(height: 8),
            TextField(controller: customer, decoration: const InputDecoration(labelText: 'اسم العميل')),
            const SizedBox(height: 8),
            TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'هاتف العميل')),
            const SizedBox(height: 8),
            TextField(controller: device, decoration: const InputDecoration(labelText: 'نوع الجهاز / الموديل')),
            const SizedBox(height: 8),
            TextField(controller: issue, maxLines: 3, decoration: const InputDecoration(labelText: 'وصف العطل')),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: branchId,
              decoration: const InputDecoration(labelText: 'فرع الاستلام'),
              items: branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(),
              onChanged: (v) { if (v != null) branchId = v; },
            ),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if ([ticket.text, customer.text, device.text, issue.text].any((v) => v.trim().isEmpty)) return;
              Navigator.pop(ctx, _RepairDraft(ticket.text.trim(), customer.text.trim(), phone.text.trim(), device.text.trim(), issue.text.trim(), branchId));
            }, child: const Text('حفظ الطلب')),
          ],
        ),
      ),
    );
    for (final controller in [ticket, customer, phone, device, issue]) { controller.dispose(); }
    if (draft == null || !mounted) return;
    try {
      await _store.createRepairOrder(
        companyId: widget.companyId,
        intakeBranchId: draft.branchId,
        ticketNumber: draft.ticket,
        customerName: draft.customer,
        customerPhone: draft.phone,
        deviceDescription: draft.device,
        reportedIssue: draft.issue,
      );
      if (mounted) { _refresh(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم فتح طلب الصيانة'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح الطلب: $error')));
    }
  }

  Future<void> _transition(Map<String, Object?> order, String next) async {
    var approved = false;
    if (order['status'] == 'waitingForApproval' && next == 'inProgress') {
      approved = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تأكيد موافقة العميل'),
            content: const Text('هل تم الحصول على موافقة العميل على بدء أعمال الإصلاح؟'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ليس بعد')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('نعم، تمت الموافقة')),
            ],
          ),
        ),
      ) ?? false;
      if (!approved) return;
    }
    try {
      await _store.transitionRepairOrder(
        companyId: widget.companyId,
        repairOrderId: order['id']! as String,
        nextStatus: next,
        customerApproved: approved,
      );
      _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تحديث حالة الصيانة: $error')));
    }
  }

  List<String> _nextStatuses(String current) => switch (current) {
    'received' => ['diagnosing', 'cancelled'],
    'diagnosing' => ['waitingForApproval', 'waitingForParts', 'inProgress', 'cancelled'],
    'waitingForApproval' => ['inProgress', 'waitingForParts', 'cancelled'],
    'waitingForParts' => ['inProgress', 'cancelled'],
    'inProgress' => ['qualityCheck'],
    'qualityCheck' => ['inProgress', 'readyForPickup'],
    'readyForPickup' => ['delivered'],
    _ => [],
  };

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('إدارة الصيانة')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add), label: const Text('طلب صيانة')),
      body: FutureBuilder<List<Map<String, Object?>>>(future: _orders, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text('تعذر تحميل الطلبات: ${snapshot.error}'));
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const Center(child: Text('لا توجد طلبات صيانة بعد.'));
        return RefreshIndicator(
          onRefresh: () async { final future = _store.listRepairOrders(companyId: widget.companyId); setState(() => _orders = future); await future; },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final order = rows[index], status = order['status'].toString();
              final next = _nextStatuses(status);
              return Card(child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.build_circle_outlined)),
                title: Text('${order['ticket_number']} — ${order['customer_name']}'),
                subtitle: Text('${order['device_description']} • ${_label(status)}\n${order['reported_issue']}'),
                isThreeLine: true,
                trailing: next.isEmpty ? const Icon(Icons.check_circle_outline) : PopupMenuButton<String>(
                  tooltip: 'تغيير الحالة',
                  onSelected: (value) => _transition(order, value),
                  itemBuilder: (_) => next.map((value) => PopupMenuItem(value: value, child: Text(_label(value)))).toList(),
                ),
              ));
            },
          ),
        );
      }),
    ),
  );
}

class _RepairDraft {
  const _RepairDraft(this.ticket, this.customer, this.phone, this.device, this.issue, this.branchId);
  final String ticket, customer, phone, device, issue, branchId;
}
