// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/contacts_repository.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({required this.companyId, required this.isSupplier, super.key});
  final String companyId;
  final bool isSupplier;
  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _repository = ContactsRepository();
  final _search = TextEditingController();
  late Future<List<Map<String, Object?>>> _contacts;

  @override
  void initState() {
    super.initState();
    _contacts = _load();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<List<Map<String, Object?>>> _load() => widget.isSupplier
      ? _repository.listSuppliers(companyId: widget.companyId)
      : _repository.listCustomers(companyId: widget.companyId);

  void _refresh() => setState(() => _contacts = _load());

  Future<void> _refreshAndWait() async {
    final future = _load();
    setState(() => _contacts = future);
    await future;
  }

  Future<void> _addContact() async {
    final key = GlobalKey<FormState>();
    final name = TextEditingController();
    final phone = TextEditingController();
    final email = TextEditingController();
    final address = TextEditingController();
    final tax = TextEditingController();
    final notes = TextEditingController();
    final draft = await showDialog<ContactDraft>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(widget.isSupplier ? 'إضافة مورد' : 'إضافة عميل'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: key,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _field(name, 'الاسم', required: true),
                  _field(phone, 'رقم الهاتف', keyboard: TextInputType.phone),
                  _field(email, 'البريد الإلكتروني', keyboard: TextInputType.emailAddress),
                  _field(address, 'العنوان'),
                  _field(tax, 'الرقم الضريبي'),
                  _field(notes, 'ملاحظات', maxLines: 2),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (!key.currentState!.validate()) return;
                Navigator.pop(ctx, ContactDraft(
                  id: const Uuid().v4(),
                  companyId: widget.companyId,
                  name: name.text.trim(),
                  phone: phone.text,
                  email: email.text,
                  address: address.text,
                  taxNumber: tax.text,
                  notes: notes.text,
                ));
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    for (final controller in [name, phone, email, address, tax, notes]) {
      controller.dispose();
    }
    if (draft == null || !mounted) return;
    try {
      if (widget.isSupplier) {
        await _repository.createSupplier(draft);
      } else {
        await _repository.createCustomer(draft);
      }
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ جهة الاتصال')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الحفظ: $error')));
    }
  }

  Widget _field(TextEditingController controller, String label, {
    bool required = false, TextInputType? keyboard, int maxLines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: controller,
      keyboardType: keyboard,
      maxLines: maxLines,
      validator: required ? (v) => v == null || v.trim().isEmpty ? 'الاسم مطلوب' : null : null,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
    ),
  );

  Future<void> _archive(Map<String, Object?> row) async {
    try {
      if (widget.isSupplier) {
        await _repository.archiveSupplier(companyId: widget.companyId, supplierId: row['id']! as String);
      } else {
        await _repository.archiveCustomer(companyId: widget.companyId, customerId: row['id']! as String);
      }
      _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الأرشفة: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.isSupplier ? 'الموردون' : 'العملاء')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addContact,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('إضافة'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'ابحث بالاسم أو الهاتف',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: _contacts,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('تعذر تحميل البيانات'),
                TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
              ]));
              final q = _search.text.trim().toLowerCase();
              final rows = (snapshot.data ?? []).where((row) {
                final n = (row['name'] ?? '').toString().toLowerCase();
                final p = (row['phone'] ?? '').toString().toLowerCase();
                return q.isEmpty || n.contains(q) || p.contains(q);
              }).toList();
              if (rows.isEmpty) return Center(child: Text(q.isEmpty ? 'لا توجد بيانات بعد. أضف أول جهة اتصال.' : 'لا توجد نتائج مطابقة.'));
              return RefreshIndicator(
                onRefresh: _refreshAndWait,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final phone = row['phone']?.toString();
                    return Card(child: ListTile(
                      leading: CircleAvatar(child: Text(row['name'].toString().trim().isEmpty ? '؟' : row['name'].toString().trim().substring(0, 1))),
                      title: Text(row['name'].toString()),
                      subtitle: Text([
                        if (phone != null && phone.isNotEmpty) phone,
                        if (row['email'] != null) row['email'].toString(),
                      ].join(' • ')),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) { if (v == 'archive') _archive(row); },
                        itemBuilder: (_) => const [PopupMenuItem(value: 'archive', child: Text('أرشفة'))],
                      ),
                    ));
                  },
                ),
              );
            },
          ),
        ),
      ]),
    ),
  );
}
