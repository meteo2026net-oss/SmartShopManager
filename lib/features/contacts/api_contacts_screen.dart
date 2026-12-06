// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiContactsScreen extends StatefulWidget {
  const ApiContactsScreen({required this.api, required this.companyId, required this.contactType, super.key});
  final ApiClient api;
  final String companyId;
  final String contactType;

  @override
  State<ApiContactsScreen> createState() => _ApiContactsScreenState();
}

class _ApiContactsScreenState extends State<ApiContactsScreen> {
  late Future<dynamic> _contacts;
  final _search = TextEditingController();

  String get _title => widget.contactType == 'supplier' ? 'الموردون' : 'العملاء';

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

  Future<dynamic> _load() => widget.api.get(
        '/api/v1/contacts?contact_type=${widget.contactType}',
        companyId: widget.companyId,
      );

  void _refresh() => setState(() => _contacts = _load());

  Future<void> _create() async {
    final form = GlobalKey<FormState>();
    final name = TextEditingController();
    final phone = TextEditingController();
    final email = TextEditingController();
    final address = TextEditingController();
    final tax = TextEditingController();
    final notes = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('إضافة جهة اتصال - $_title'),
          content: SizedBox(
            width: 440,
            child: Form(
              key: form,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _field(name, 'الاسم', required: true),
                  _field(phone, 'الهاتف', keyboard: TextInputType.phone),
                  _field(email, 'البريد الإلكتروني', keyboard: TextInputType.emailAddress),
                  _field(address, 'العنوان'),
                  _field(tax, 'الرقم الضريبي'),
                  _field(notes, 'ملاحظات', maxLines: 2),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/contacts', companyId: widget.companyId, body: {
          'contact_type': widget.contactType,
          'name': name.text.trim(),
          'phone': phone.text.trim().isEmpty ? null : phone.text.trim(),
          'email': email.text.trim().isEmpty ? null : email.text.trim(),
          'address': address.text.trim().isEmpty ? null : address.text.trim(),
          'tax_number': tax.text.trim().isEmpty ? null : tax.text.trim(),
          'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
        });
        _refresh();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الحفظ: $error')));
      }
    }
    for (final controller in [name, phone, email, address, tax, notes]) {
      controller.dispose();
    }
  }

  Future<void> _archive(Map<String, dynamic> contact) async {
    try {
      await widget.api.post(
        '/api/v1/contacts/${contact['id']}/archive',
        companyId: widget.companyId,
      );
      _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت الأرشفة: $error')));
    }
  }

  Widget _field(TextEditingController controller, String label, {
    bool required = false,
    TextInputType? keyboard,
    int maxLines = 1,
  }) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextFormField(
          controller: controller,
          keyboardType: keyboard,
          maxLines: maxLines,
          validator: required
              ? (value) => value == null || value.trim().length < 2 ? 'أدخل اسماً صحيحاً' : null
              : null,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        ),
      );

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: Text(_title)),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _create,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('إضافة'),
          ),
          body: Column(children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: _search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'ابحث بالاسم أو الهاتف',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<dynamic>(
                future: _contacts,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('تعذر تحميل جهات الاتصال'),
                      TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
                    ]));
                  }
                  final query = _search.text.trim().toLowerCase();
                  final rows = (snapshot.data as List? ?? const []).map((item) => Map<String, dynamic>.from(item as Map)).where((item) {
                    final name = item['name'].toString().toLowerCase();
                    final phone = (item['phone'] ?? '').toString().toLowerCase();
                    return query.isEmpty || name.contains(query) || phone.contains(query);
                  }).toList();
                  if (rows.isEmpty) return Center(child: Text(query.isEmpty ? 'لا توجد بيانات بعد' : 'لا توجد نتائج مطابقة'));
                  return RefreshIndicator(
                    onRefresh: () async {
                      final future = _load();
                      setState(() => _contacts = future);
                      await future;
                    },
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final item = rows[index];
                        return Card(
                          child: ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                            title: Text(item['name'].toString()),
                            subtitle: Text([
                              if ((item['phone'] ?? '').toString().isNotEmpty) item['phone'].toString(),
                              if ((item['email'] ?? '').toString().isNotEmpty) item['email'].toString(),
                            ].join(' • ')),
                            trailing: PopupMenuButton<String>(
                              onSelected: (value) { if (value == 'archive') _archive(item); },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'archive', child: Text('أرشفة')),
                              ],
                            ),
                          ),
                        );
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
