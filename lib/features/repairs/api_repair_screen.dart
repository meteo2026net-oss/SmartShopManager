// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiRepairScreen extends StatefulWidget {
  const ApiRepairScreen({required this.api, required this.companyId, super.key});

  final ApiClient api;
  final String companyId;

  @override
  State<ApiRepairScreen> createState() => _ApiRepairScreenState();
}

class _ApiRepairScreenState extends State<ApiRepairScreen> {
  late Future<_RepairData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_RepairData> _load() async {
    final values = await Future.wait([
      widget.api.get('/api/v1/repairs', companyId: widget.companyId),
      widget.api.get('/api/v1/contacts?contact_type=customer', companyId: widget.companyId),
      widget.api.get('/api/v1/warehouses', companyId: widget.companyId),
      widget.api.get('/api/v1/products', companyId: widget.companyId),
    ]);
    return _RepairData(
      repairs: (values[0] as List).cast<Map>(),
      customers: (values[1] as List).cast<Map>(),
      warehouses: (values[2] as List).cast<Map>(),
      products: (values[3] as List).cast<Map>(),
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _data = next);
    await next;
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _createTicket(_RepairData data) async {
    if (data.warehouses.isEmpty) {
      _message('أنشئ مستودعاً أولاً لتحديد مستودع قطع الغيار');
      return;
    }
    final form = GlobalKey<FormState>();
    final number = TextEditingController(text: 'REP-${DateTime.now().millisecondsSinceEpoch}');
    final device = TextEditingController(text: 'هاتف محمول');
    final brand = TextEditingController();
    final model = TextEditingController();
    final imei = TextEditingController();
    final issue = TextEditingController();
    final quantity = TextEditingController(text: '1');
    String? customerId;
    String warehouseId = data.warehouses.first['id'].toString();
    String? partProductId;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('فتح بطاقة صيانة'),
            content: SizedBox(
              width: 460,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextFormField(controller: number, decoration: const InputDecoration(labelText: 'رقم بطاقة الصيانة'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
                    if (data.customers.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: customerId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'العميل (اختياري)'),
                        items: [
                          const DropdownMenuItem<String>(value: null, child: Text('بدون عميل محدد')),
                          ...data.customers.map((c) => DropdownMenuItem<String>(value: c['id'].toString(), child: Text(c['name'].toString()))),
                        ],
                        onChanged: (v) => setDialogState(() => customerId = v),
                      ),
                    TextFormField(controller: device, decoration: const InputDecoration(labelText: 'نوع الجهاز'), validator: (v) => v == null || v.trim().length < 2 ? 'مطلوب' : null),
                    TextFormField(controller: brand, decoration: const InputDecoration(labelText: 'الشركة المصنعة')),
                    TextFormField(controller: model, decoration: const InputDecoration(labelText: 'موديل الجهاز')),
                    TextFormField(controller: imei, decoration: const InputDecoration(labelText: 'IMEI (اختياري)')),
                    TextFormField(controller: issue, maxLines: 2, decoration: const InputDecoration(labelText: 'وصف العطل'), validator: (v) => v == null || v.trim().length < 3 ? 'اكتب وصف العطل' : null),
                    DropdownButtonFormField<String>(
                      value: warehouseId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'مستودع قطع الغيار'),
                      items: data.warehouses.map((w) => DropdownMenuItem<String>(value: w['id'].toString(), child: Text(w['name'].toString()))).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => warehouseId = v); },
                    ),
                    if (data.products.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: partProductId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'قطعة غيار (اختياري)'),
                        items: [
                          const DropdownMenuItem<String>(value: null, child: Text('لا توجد قطعة محددة')),
                          ...data.products.map((p) => DropdownMenuItem<String>(value: p['id'].toString(), child: Text(p['name'].toString()))),
                        ],
                        onChanged: (v) => setDialogState(() => partProductId = v),
                      ),
                    if (partProductId != null)
                      TextFormField(
                        controller: quantity,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'كمية قطعة الغيار'),
                        validator: (v) { final n = double.tryParse((v ?? '').replaceAll(',', '.')); return n == null || n <= 0 ? 'أدخل كمية صحيحة' : null; },
                      ),
                  ]),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(dialogContext, true); }, child: const Text('حفظ البطاقة')),
            ],
          ),
        ),
      ),
    );
    if (accepted == true) {
      try {
        final parts = partProductId == null ? <Map<String, Object?>>[] : [{
          'product_id': partProductId,
          'quantity_milli': (double.parse(quantity.text.replaceAll(',', '.')) * 1000).round(),
        }];
        await widget.api.post('/api/v1/repairs', companyId: widget.companyId, body: {
          'ticket_number': number.text.trim(),
          'customer_id': customerId,
          'warehouse_id': warehouseId,
          'device_type': device.text.trim(),
          'brand': brand.text.trim().isEmpty ? null : brand.text.trim(),
          'model': model.text.trim().isEmpty ? null : model.text.trim(),
          'imei': imei.text.trim().isEmpty ? null : imei.text.trim(),
          'issue_description': issue.text.trim(),
          'parts': parts,
        });
        await _refresh();
      } catch (error) {
        _message('تعذر فتح بطاقة الصيانة: $error');
      }
    }
    number.dispose();
    device.dispose();
    brand.dispose();
    model.dispose();
    imei.dispose();
    issue.dispose();
    quantity.dispose();
  }

  Future<void> _advance(Map repair) async {
    final current = repair['status'].toString();
    final next = switch (current) {
      'received' => 'diagnosing',
      'diagnosing' => 'in_progress',
      'waiting_parts' => 'in_progress',
      'in_progress' => 'completed',
      'completed' => 'delivered',
      _ => null,
    };
    if (next == null) return;
    final labels = {
      'diagnosing': 'بدء التشخيص',
      'in_progress': 'بدء الإصلاح',
      'completed': 'إكمال الصيانة وخصم قطع الغيار',
      'delivered': 'تسليم الجهاز',
    };
    try {
      await widget.api.post('/api/v1/repairs/${repair['id']}/transition', companyId: widget.companyId, body: {
        'status': next,
      });
      await _refresh();
    } catch (error) {
      _message('تعذر تنفيذ "${labels[next]}": $error');
    }
  }

  String _status(String value) => switch (value) {
    'received' => 'مستلم',
    'diagnosing' => 'قيد التشخيص',
    'waiting_parts' => 'بانتظار قطع',
    'in_progress' => 'قيد الإصلاح',
    'completed' => 'مكتمل',
    'delivered' => 'تم التسليم',
    _ => 'ملغى',
  };

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('الصيانة وبطاقات الإصلاح'), actions: [
        IconButton(onPressed: _refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh)),
      ]),
      body: FutureBuilder<_RepairData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('تعذر تحميل بطاقات الصيانة'),
              TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
            ]));
          }
          final data = snapshot.data!;
          final customers = {for (final c in data.customers) c['id'].toString(): c['name'].toString()};
          final warehouses = {for (final w in data.warehouses) w['id'].toString(): w['name'].toString()};
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  Expanded(child: Text('بطاقات الصيانة', style: Theme.of(context).textTheme.titleLarge)),
                  TextButton.icon(onPressed: () => _createTicket(data), icon: const Icon(Icons.add), label: const Text('بطاقة جديدة')),
                ]),
                if (data.repairs.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('لا توجد بطاقات صيانة بعد')))
                else
                  ...data.repairs.map((repair) {
                    final status = repair['status'].toString();
                    final parts = (repair['parts'] as List? ?? const []).cast<Map>();
                    final next = switch (status) {
                      'received' => 'تشخيص',
                      'diagnosing' => 'بدء الإصلاح',
                      'waiting_parts' => 'متابعة الإصلاح',
                      'in_progress' => 'إكمال وخصم القطع',
                      'completed' => 'تسليم',
                      _ => null,
                    };
                    return Card(child: Column(children: [
                      ListTile(
                        leading: const Icon(Icons.build_circle_outlined),
                        title: Text(repair['ticket_number'].toString()),
                        subtitle: Text('${repair['device_type']} • ${repair['brand'] ?? ''} ${repair['model'] ?? ''}\n${customers[repair['customer_id']?.toString()] ?? 'بدون عميل'} • ${warehouses[repair['warehouse_id'].toString()] ?? 'مستودع'} • ${_status(status)}'),
                        isThreeLine: true,
                        trailing: next == null ? const Icon(Icons.verified_outlined, color: Colors.green) : TextButton(onPressed: () => _advance(repair), child: Text(next)),
                      ),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(repair['issue_description'].toString()),
                          if (repair['diagnosis'] != null) Text('التشخيص: ${repair['diagnosis']}'),
                          if (parts.isNotEmpty) Text('قطع الغيار: ${parts.map((p) => p['description']).join('، ')}'),
                        ]),
                      ),
                    ]));
                  }),
                const SizedBox(height: 90),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FutureBuilder<_RepairData>(
        future: _data,
        builder: (context, snapshot) => FloatingActionButton.extended(
          onPressed: snapshot.hasData ? () => _createTicket(snapshot.data!) : null,
          icon: const Icon(Icons.build_outlined),
          label: const Text('بطاقة صيانة'),
        ),
      ),
    ),
  );
}

class _RepairData {
  const _RepairData({required this.repairs, required this.customers, required this.warehouses, required this.products});
  final List<Map> repairs;
  final List<Map> customers;
  final List<Map> warehouses;
  final List<Map> products;
}
