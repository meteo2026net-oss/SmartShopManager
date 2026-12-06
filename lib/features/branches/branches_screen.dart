// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/products_repository.dart';
import '../../core/database/store_repository.dart';

class BranchesScreen extends StatefulWidget {
  const BranchesScreen({required this.companyId, super.key});
  final String companyId;
  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchesScreenState extends State<BranchesScreen> {
  final _store = StoreRepository();
  final _catalog = ProductsRepository();
  late Future<List<Map<String, Object?>>> _branches;

  @override
  void initState() {
    super.initState();
    _branches = _catalog.listBranches(widget.companyId);
  }

  void _refresh() => setState(() => _branches = _catalog.listBranches(widget.companyId));

  Future<void> _addBranch() async {
    final name = TextEditingController();
    final code = TextEditingController();
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة فرع'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم الفرع')),
            const SizedBox(height: 10),
            TextField(controller: code, decoration: const InputDecoration(labelText: 'رمز الفرع')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if (name.text.trim().isEmpty || code.text.trim().isEmpty) return;
              Navigator.pop(ctx, (name.text.trim(), code.text.trim()));
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
    name.dispose(); code.dispose();
    if (result == null || !mounted) return;
    try {
      await _store.createBranch(id: const Uuid().v4(), companyId: widget.companyId, name: result.$1, code: result.$2);
      if (mounted) { _refresh(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إضافة الفرع'))); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت إضافة الفرع: $error')));
    }
  }

  Future<void> _addWarehouse(List<Map<String, Object?>> branches) async {
    if (branches.isEmpty) return;
    String branchId = branches.first['id']! as String;
    final name = TextEditingController();
    final code = TextEditingController();
    final result = await showDialog<_WarehouseDraft>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة مستودع'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: branchId,
              decoration: const InputDecoration(labelText: 'الفرع'),
              items: branches.map((b) => DropdownMenuItem(value: b['id']! as String, child: Text(b['name'].toString()))).toList(),
              onChanged: (v) { if (v != null) setDialogState(() => branchId = v); },
            ),
            const SizedBox(height: 10),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المستودع')),
            const SizedBox(height: 10),
            TextField(controller: code, decoration: const InputDecoration(labelText: 'رمز المستودع')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () {
              if (name.text.trim().isEmpty || code.text.trim().isEmpty) return;
              Navigator.pop(ctx, _WarehouseDraft(branchId, name.text.trim(), code.text.trim()));
            }, child: const Text('حفظ المستودع')),
          ],
        ),
      )),
    );
    name.dispose(); code.dispose();
    if (result == null || !mounted) return;
    try {
      await _store.createWarehouse(id: const Uuid().v4(), companyId: widget.companyId, branchId: result.branchId, name: result.name, code: result.code);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إضافة المستودع')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت إضافة المستودع: $error')));
    }
  }

  Future<void> _showWarehouses(Map<String, Object?> branch) async {
    final warehouses = await _store.listWarehouses(companyId: widget.companyId, branchId: branch['id']! as String);
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('مستودعات ${branch['name']}'),
          content: SizedBox(width: 360, child: warehouses.isEmpty
              ? const Text('لا توجد مستودعات لهذا الفرع.')
              : Column(mainAxisSize: MainAxisSize.min, children: warehouses.map((w) => ListTile(leading: const Icon(Icons.warehouse_outlined), title: Text(w['name'].toString()), subtitle: Text(w['code'].toString()))).toList())),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('الفروع والمستودعات'), actions: [
        IconButton(tooltip: 'إضافة مستودع', onPressed: () async => _addWarehouse(await _branches), icon: const Icon(Icons.warehouse_outlined)),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addBranch, icon: const Icon(Icons.add_business), label: const Text('إضافة فرع')),
      body: FutureBuilder<List<Map<String, Object?>>>(future: _branches, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text('تعذر تحميل الفروع: ${snapshot.error}'));
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const Center(child: Text('لا توجد فروع بعد.'));
        return RefreshIndicator(
          onRefresh: () async { final future = _catalog.listBranches(widget.companyId); setState(() => _branches = future); await future; },
          child: ListView.separated(
            padding: const EdgeInsets.all(12), itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final branch = rows[index];
              return Card(child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.storefront_outlined)),
                title: Text(branch['name'].toString()),
                subtitle: Text('رمز الفرع: ${branch['code']}'),
                trailing: IconButton(tooltip: 'عرض المستودعات', onPressed: () => _showWarehouses(branch), icon: const Icon(Icons.warehouse_outlined)),
              ));
            },
          ),
        );
      }),
    ),
  );
}

class _WarehouseDraft {
  const _WarehouseDraft(this.branchId, this.name, this.code);
  final String branchId, name, code;
}
