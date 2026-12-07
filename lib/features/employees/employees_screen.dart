// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';

import 'employee_repository.dart';

class EmployeesScreen extends StatefulWidget {
  const EmployeesScreen({
    required this.companyId,
    required this.repository,
    super.key,
  });

  final String companyId;
  final EmployeeRepository repository;

  @override
  State<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends State<EmployeesScreen> {
  late Future<List<Map<String, dynamic>>> _future;
  static const _roles = [
    'manager',
    'sales_manager',
    'cashier',
    'stock_clerk',
    'technician',
    'accountant',
    'viewer',
  ];

  @override
  void initState() {
    super.initState();
    _future = widget.repository.list(widget.companyId);
  }

  void _refresh() =>
      setState(() => _future = widget.repository.list(widget.companyId));

  Future<void> _addEmployee() async {
    final email = TextEditingController();
    var role = 'cashier';
    final formKey = GlobalKey<FormState>();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة موظف'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  validator: (value) {
                    if (value == null || !value.contains('@')) {
                      return 'أدخل بريداً إلكترونياً صحيحاً';
                    }
                    return null;
                  },
                  decoration: const InputDecoration(
                    labelText: 'البريد الإلكتروني للحساب الموجود',
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  decoration: const InputDecoration(labelText: 'الدور'),
                  items: _roles
                      .map((value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => role = value);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(dialogContext, {
                    'email': email.text.trim(),
                    'role': role,
                  });
                }
              },
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );
    email.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.add(
        widget.companyId,
        email: values['email']!,
        role: values['role']!,
      );
      _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت إضافة الموظف: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _changeActive(
    Map<String, dynamic> employee,
    bool isActive,
  ) async {
    final membershipId = employee['membership_id']?.toString();
    if (membershipId == null || membershipId.isEmpty) return;
    try {
      await widget.repository.updateActive(
        widget.companyId,
        membershipId,
        isActive: isActive,
      );
      _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحديث حالة الموظف: ' + error.toString())),
        );
      }
    }
  }

  Future<void> _changeRole(Map<String, dynamic> employee, String role) async {
    final membershipId = employee['membership_id']?.toString();
    if (membershipId == null || membershipId.isEmpty) return;
    try {
      await widget.repository.updateRole(
        widget.companyId,
        membershipId,
        role: role,
      );
      _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تغيير الصلاحية: ' + error.toString())),
        );
      }
    }
  }

  String _roleLabel(String role) {
    const labels = {
      'owner': 'مالك',
      'admin': 'مدير النظام',
      'manager': 'مدير فرع',
      'sales_manager': 'مدير المبيعات',
      'cashier': 'كاشير',
      'stock_clerk': 'مسؤول مخزون',
      'technician': 'فني صيانة',
      'accountant': 'محاسب',
      'viewer': 'مشاهد',
    };
    return labels[role] ?? role;
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('إدارة الموظفين'),
            actions: [
              IconButton(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _addEmployee,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('إضافة موظف'),
          ),
          body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text('تعذر تحميل الموظفين: ' + snapshot.error.toString()),
                );
              }
              final employees = snapshot.data ?? [];
              if (employees.isEmpty) {
                return const Center(child: Text('لا يوجد موظفون مسجلون'));
              }
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: employees.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final employee = employees[index];
                  final name = employee['display_name']?.toString();
                  final email = employee['email']?.toString() ?? '';
                  final role = employee['role']?.toString() ?? 'viewer';
                  return ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        (name?.isNotEmpty == true ? name![0] : (email.isNotEmpty ? email[0] : '?'))
                            .toUpperCase(),
                      ),
                    ),
                    title: Text(name?.isNotEmpty == true ? name! : email),
                    subtitle: Text(email + ' · ' + _roleLabel(role)),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'تغيير الدور',
                      onSelected: (value) {
                        if (value == 'toggle_active') {
                          _changeActive(
                            employee,
                            employee['is_active'] != true,
                          );
                        } else {
                          _changeRole(employee, value);
                        }
                      },
                      itemBuilder: (context) => [
                        ..._roles.map((value) => PopupMenuItem(
                          value: value,
                          child: Text(_roleLabel(value)),
                        )),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'toggle_active',
                          child: Text(
                            employee['is_active'] == true
                                ? 'إيقاف العضوية'
                                : 'إعادة تفعيل العضوية',
                          ),
                        ),
                      ],
                      icon: Icon(
                        employee['is_active'] == true
                            ? Icons.verified_user_outlined
                            : Icons.person_off_outlined,
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
}
