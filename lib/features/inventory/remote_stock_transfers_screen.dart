// CI currently treats informational lints as failures; keep legacy Material import isolated.
// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/network/api_client.dart';
import '../catalog/catalog_repository.dart';
import '../workspaces/workspace_repository.dart';

class RemoteStockTransfersScreen extends StatefulWidget {
  const RemoteStockTransfersScreen({
    required this.companyId,
    required this.api,
    super.key,
  });

  final String companyId;
  final ApiClient api;

  @override
  State<RemoteStockTransfersScreen> createState() =>
      _RemoteStockTransfersScreenState();
}

class _RemoteStockTransfersScreenState
    extends State<RemoteStockTransfersScreen> {
  late Future<List<Map<String, dynamic>>> _transfers;

  @override
  void initState() {
    super.initState();
    _transfers = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final response = await widget.api.get(
      '/api/v1/companies/${widget.companyId}/stock/transfers/lifecycle',
    );
    final items = response['items'];
    return items is List
        ? items.whereType<Map<String, dynamic>>().toList(growable: false)
        : const [];
  }

  void _refresh() {
    final nextLoad = _load();
    setState(() {
      _transfers = nextLoad;
    });
  }

  String _status(String value) => switch (value) {
        'draft' => 'مسودة',
        'pending_approval' => 'بانتظار الموافقة',
        'approved' => 'تمت الموافقة',
        'dispatched' => 'تم الصرف',
        'partially_received' => 'استلام جزئي',
        'received' => 'مكتمل الاستلام',
        'cancelled' => 'ملغى',
        _ => value,
      };

  Future<void> _run(
    Future<Map<String, dynamic>> Function() action,
  ) async {
    try {
      await action();
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تنفيذ العملية بنجاح')),
      );
    } catch (error) {
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تأكيد العملية؛ تم تحديث الحالة من الخادم: $error')),
      );
    }
  }

  Future<void> _changeStatus(
    Map<String, dynamic> transfer,
    String status,
  ) => _run(() => widget.api.post(
        '/api/v1/companies/${widget.companyId}/stock/transfers/lifecycle/${transfer['id']}/status',
        idempotencyKey: const Uuid().v4(),
        body: {'status': status},
      ));

  Future<void> _receive(Map<String, dynamic> transfer) async {
    final lines = (transfer['lines'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final quantities = <String, int>{};
    final controllers = <String, TextEditingController>{};
    for (final line in lines) {
      final remaining = (line['quantity_sent'] as num).toInt() -
          (line['quantity_received'] as num).toInt();
      if (remaining > 0) {
        final productId = line['product_id'].toString();
        quantities[productId] = remaining;
        controllers[productId] = TextEditingController(text: '$remaining');
      }
    }
    if (quantities.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تسجيل الاستلام'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in quantities.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: controllers[entry.key],
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'الكمية المستلمة (المتبقي ${entry.value})',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('تأكيد الاستلام'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      for (final controller in controllers.values) {
        controller.dispose();
      }
      return;
    }
    final receivedLines = <Map<String, dynamic>>[];
    for (final entry in quantities.entries) {
      final quantity = int.tryParse(controllers[entry.key]!.text.trim());
      if (quantity == null || quantity <= 0 || quantity > entry.value) {
        for (final controller in controllers.values) {
          controller.dispose();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تحقق من كميات الاستلام')),
        );
        return;
      }
      receivedLines.add({'product_id': entry.key, 'quantity': quantity});
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
    await _run(() => widget.api.post(
          '/api/v1/companies/${widget.companyId}/stock/transfers/lifecycle/${transfer['id']}/receive',
          idempotencyKey: const Uuid().v4(),
          body: {'lines': receivedLines},
        ));
  }

  Future<void> _create() async {
    final workspace = WorkspaceRepository(widget.api);
    final catalog = CatalogRepository(widget.api);
    try {
      final branches = await workspace.branches(widget.companyId);
      final products = await catalog.products(widget.companyId);
      if (!mounted) return;
      if (branches.length < 2 || products.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('يلزم وجود فرعين نشطين ومنتج واحد على الأقل'),
          ),
        );
        return;
      }
      final warehousesByBranch = <String, List<Map<String, dynamic>>>{};
      Future<List<Map<String, dynamic>>> warehouses(String branchId) async {
        if (warehousesByBranch.containsKey(branchId)) {
          return warehousesByBranch[branchId]!;
        }
        final response = await widget.api.get(
          '/api/v1/companies/${widget.companyId}/warehouses?branch_id=$branchId',
        );
        final items = response['items'];
        final result = items is List
            ? items.whereType<Map<String, dynamic>>().toList(growable: false)
            : <Map<String, dynamic>>[];
        warehousesByBranch[branchId] = result;
        return result;
      }

      String sourceBranch = branches.first['id'].toString();
      String destinationBranch =
          branches.firstWhere((b) => b['id'] != sourceBranch)['id'].toString();
      var sourceWarehouses = await warehouses(sourceBranch);
      var destinationWarehouses = await warehouses(destinationBranch);
      if (!mounted) return;
      if (sourceWarehouses.isEmpty || destinationWarehouses.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أضف مستودعاً لكل فرع أولاً')),
        );
        return;
      }
      String sourceWarehouse = sourceWarehouses.first['id'].toString();
      String destinationWarehouse =
          destinationWarehouses.first['id'].toString();
      final quantities = <String, TextEditingController>{};
      String? notes;
      final result = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('إنشاء تحويل بين الفروع'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: sourceBranch,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'فرع المصدر'),
                        items: branches
                            .map((b) => DropdownMenuItem(
                                  value: b['id'].toString(),
                                  child: Text(b['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (value) async {
                          if (value == null || value == destinationBranch) return;
                          final next = await warehouses(value);
                          if (next.isEmpty) return;
                          setDialogState(() {
                            sourceBranch = value;
                            sourceWarehouses = next;
                            sourceWarehouse = next.first['id'].toString();
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: destinationBranch,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'فرع الوجهة'),
                        items: branches
                            .where((b) => b['id'].toString() != sourceBranch)
                            .map((b) => DropdownMenuItem(
                                  value: b['id'].toString(),
                                  child: Text(b['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (value) async {
                          if (value == null) return;
                          final next = await warehouses(value);
                          if (next.isEmpty) return;
                          setDialogState(() {
                            destinationBranch = value;
                            destinationWarehouses = next;
                            destinationWarehouse = next.first['id'].toString();
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: sourceWarehouse,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'مستودع المصدر'),
                        items: sourceWarehouses
                            .map((w) => DropdownMenuItem(
                                  value: w['id'].toString(),
                                  child: Text(w['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (v) => setDialogState(() => sourceWarehouse = v!),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: destinationWarehouse,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'مستودع الوجهة'),
                        items: destinationWarehouses
                            .map((w) => DropdownMenuItem(
                                  value: w['id'].toString(),
                                  child: Text(w['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (v) => setDialogState(() => destinationWarehouse = v!),
                      ),
                      const Divider(height: 24),
                      const Align(
                        alignment: Alignment.centerRight,
                        child: Text('المنتجات والكميات', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      for (final product in products)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: TextField(
                            controller: quantities.putIfAbsent(
                              product['id'].toString(),
                              TextEditingController.new,
                            ),
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: '${product['name']} — ${product['sku']}',
                              hintText: 'اتركه فارغاً لتجاوز المنتج',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'ملاحظات (اختياري)',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (value) => notes = value,
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('إرسال للموافقة'),
                ),
              ],
            ),
          ),
        ),
      );
      if (result != true || !mounted) {
        for (final controller in quantities.values) {
          controller.dispose();
        }
        return;
      }
      final lines = <Map<String, dynamic>>[];
      for (final entry in quantities.entries) {
        final value = entry.value.text.trim();
        if (value.isEmpty) continue;
        final quantity = int.tryParse(value);
        if (quantity == null || quantity <= 0 || quantity > 1000000) {
          for (final controller in quantities.values) {
            controller.dispose();
          }
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('أدخل كميات صحيحة موجبة لا تتجاوز مليوناً')),
          );
          return;
        }
        lines.add({'product_id': entry.key, 'quantity': quantity});
      }
      for (final controller in quantities.values) {
        controller.dispose();
      }
      if (lines.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أضف كمية لمنتج واحد على الأقل')),
        );
        return;
      }
      final transferId = const Uuid().v4();
      await _run(() => widget.api.post(
            '/api/v1/companies/${widget.companyId}/stock/transfers/lifecycle',
            idempotencyKey: transferId,
            body: {
              'id': transferId,
              'source_branch_id': sourceBranch,
              'destination_branch_id': destinationBranch,
              'source_warehouse_id': sourceWarehouse,
              'destination_warehouse_id': destinationWarehouse,
              'lines': lines,
              'notes': notes,
            },
          ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تحميل بيانات التحويل: $error')),
      );
    }
  }

  List<Widget> _actions(Map<String, dynamic> transfer) {
    final status = transfer['status'].toString();
    final actions = <Widget>[];
    if (status == 'pending_approval') {
      actions.add(TextButton(
        onPressed: () => _changeStatus(transfer, 'approved'),
        child: const Text('موافقة'),
      ));
      actions.add(TextButton(
        onPressed: () => _changeStatus(transfer, 'cancelled'),
        child: const Text('إلغاء'),
      ));
    } else if (status == 'approved') {
      actions.add(TextButton(
        onPressed: () => _changeStatus(transfer, 'dispatched'),
        child: const Text('صرف المخزون'),
      ));
      actions.add(TextButton(
        onPressed: () => _changeStatus(transfer, 'cancelled'),
        child: const Text('إلغاء'),
      ));
    } else if (status == 'dispatched' || status == 'partially_received') {
      actions.add(TextButton(
        onPressed: () => _receive(transfer),
        child: const Text('تسجيل الاستلام'),
      ));
    }
    return actions;
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('تحويلات المخزون بين الفروع'),
            actions: [
              IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _create,
            icon: const Icon(Icons.swap_horiz),
            label: const Text('تحويل جديد'),
          ),
          body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _transfers,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('تعذر تحميل التحويلات: ${snapshot.error}'),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
                      ],
                    ),
                  ),
                );
              }
              final transfers = snapshot.data ?? [];
              if (transfers.isEmpty) {
                return const Center(child: Text('لا توجد تحويلات مخزون حتى الآن'));
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                itemCount: transfers.length,
                itemBuilder: (context, index) {
                  final transfer = transfers[index];
                  final lines = transfer['lines'] as List? ?? const [];
                  return Card(
                    child: ExpansionTile(
                      title: Text('تحويل ${transfer['id'].toString().substring(0, 8)}'),
                      subtitle: Text(_status(transfer['status'].toString())),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      children: [
                        for (final raw in lines.whereType<Map<String, dynamic>>())
                          ListTile(
                            dense: true,
                            title: Text('منتج ${raw['product_id']}'),
                            subtitle: Text('المرسل: ${raw['quantity_sent']} — المستلم: ${raw['quantity_received']}'),
                          ),
                        if ((transfer['events'] as List? ?? const []).isNotEmpty)
                          const Align(
                            alignment: Alignment.centerRight,
                            child: Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text('سجل الإجراءات', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        for (final event in (transfer['events'] as List? ?? const []).whereType<Map<String, dynamic>>())
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.history, size: 18),
                            title: Text(_status(event['next_status'].toString())),
                            subtitle: Text([
                              if (event['note'] != null) event['note'].toString(),
                              event['created_at']?.toString() ?? '',
                            ].where((value) => value.isNotEmpty).join(' • ')),
                          ),
                        Wrap(alignment: WrapAlignment.start, children: _actions(transfer)),
                        if (transfer['notes'] != null)
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text('ملاحظات: ${transfer['notes']}'),
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
}
