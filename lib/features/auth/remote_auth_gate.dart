import 'dart:async';

// ignore_for_file: deprecated_member_use, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/core/database/cash_sync_service.dart';
import 'package:smart_shop_manager/core/database/sync_queue_status_card.dart';

import 'package:smart_shop_manager/core/network/api_client_factory.dart';
import 'package:smart_shop_manager/core/security/session_store.dart';
import 'package:smart_shop_manager/features/accounting/accounting_repository.dart';
import 'package:smart_shop_manager/features/accounting/accounting_screen.dart';
import 'package:smart_shop_manager/features/auth/auth_repository.dart';
import 'package:smart_shop_manager/features/auth/auth_screen.dart';
import 'package:smart_shop_manager/features/employees/employee_repository.dart';
import 'package:smart_shop_manager/features/employees/employees_screen.dart';
import 'package:smart_shop_manager/features/commerce/remote_operations_repository.dart';
import 'package:smart_shop_manager/features/catalog/catalog_repository.dart';
import 'package:smart_shop_manager/features/catalog/remote_catalog_screen.dart';
import 'package:smart_shop_manager/features/inventory/remote_stock_transfers_screen.dart';
import 'package:smart_shop_manager/features/commerce/remote_operations_screen.dart';
import 'package:smart_shop_manager/features/finance/finance_repository.dart';
import 'package:smart_shop_manager/features/expenses/expenses_repository.dart';
import 'package:smart_shop_manager/features/expenses/remote_expenses_screen.dart';
import 'package:smart_shop_manager/features/finance/remote_cash_screen.dart';
import 'package:smart_shop_manager/features/repairs/remote_repairs_repository.dart';
import 'package:smart_shop_manager/features/repairs/remote_repairs_screen.dart';
import 'package:smart_shop_manager/features/reports/remote_reports_repository.dart';
import 'package:smart_shop_manager/features/reports/remote_reports_screen.dart';
import 'package:smart_shop_manager/features/workspaces/workspace_repository.dart';

class RemoteAuthGate extends StatefulWidget {
  const RemoteAuthGate({required this.apiBaseUrl, super.key});

  final String apiBaseUrl;

  @override
  State<RemoteAuthGate> createState() => _RemoteAuthGateState();
}

class _RemoteAuthGateState extends State<RemoteAuthGate> {
  late final SessionStore _session;
  late final AuthRepository _auth;
  late final ApiClient _api;
  late Future<bool> _sessionFuture;
  late Future<void> _readinessFuture;

  @override
  void initState() {
    super.initState();
    _session = SecureSessionStore();
    _api = createAuthenticatedApiClient(
      baseUrl: widget.apiBaseUrl,
      sessionStore: _session,
    );
    _auth = AuthRepository(api: _api, sessionStore: _session);
    _sessionFuture = _auth.hasSession();
    _readinessFuture = _api.verifyReadiness();
  }

  void _authenticated() => setState(() => _sessionFuture = Future.value(true));

  void _loggedOut() {
    setState(() => _sessionFuture = Future.value(false));
  }

  void _retryReadiness() {
    setState(() => _readinessFuture = _api.verifyReadiness());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _readinessFuture,
        builder: (context, readiness) {
          if (readiness.connectionState != ConnectionState.done) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (readiness.hasError) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: SafeArea(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off_outlined, size: 56),
                          const SizedBox(height: 16),
                          Text(
                            'الخادم المركزي غير جاهز حالياً',
                            style: Theme.of(context).textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'تحقق من اتصال الإنترنت وحالة الخادم وقاعدة البيانات، ثم أعد المحاولة. لم يتم تسجيل الدخول بعد.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: _retryReadiness,
                            icon: const Icon(Icons.refresh),
                            label: const Text('إعادة الاتصال'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return FutureBuilder<bool>(
            future: _sessionFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.data == true) {
                return RemoteWorkspaceScreen(
                  api: _api,
                  auth: _auth,
                  onLogout: _loggedOut,
                );
              }
              return AuthScreen(auth: _auth, onAuthenticated: _authenticated);
            },
          );
        },
      );
}

class RemoteWorkspaceScreen extends StatefulWidget {
  const RemoteWorkspaceScreen({
    required this.api,
    required this.auth,
    required this.onLogout,
    super.key,
  });

  final ApiClient api;
  final AuthRepository auth;
  final VoidCallback onLogout;

  @override
  State<RemoteWorkspaceScreen> createState() => _RemoteWorkspaceScreenState();
}

class _RemoteWorkspaceScreenState extends State<RemoteWorkspaceScreen>
    with WidgetsBindingObserver {
  late Future<List<Map<String, dynamic>>> _companies;
  late final CashSyncService _cashSync;
  int _syncRevision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _companies = WorkspaceRepository(widget.api).companies();
    _cashSync = CashSyncService(
      api: widget.api,
      onBatch: (_) {
        if (mounted) setState(() => _syncRevision++);
      },
    );
    unawaited(_cashSync.start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_cashSync.syncNow());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_cashSync.dispose());
    super.dispose();
  }

  Future<void> _logout() async {
    await widget.auth.logout();
    if (mounted) widget.onLogout();
  }

  Future<void> _revokeAllSessions() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إنهاء الجلسات الأخرى؟'),
        content: const Text(
          'سيتم إبطال جميع الجلسات المسجلة لهذا الحساب. سيُسجّل خروج هذا الجهاز أيضاً، ويمكنك تسجيل الدخول مجدداً.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إبطال الجلسات'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.auth.revokeAllSessions();
      if (mounted) widget.onLogout();
    } catch (error) {
      if (!mounted) return;
      final message = error is ApiException
          ? error.message
          : 'تعذر إبطال الجلسات؛ تحقق من الاتصال وحاول مجدداً';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<void> _changePassword() async {
    final currentPassword = TextEditingController();
    final newPassword = TextEditingController();
    final confirmation = TextEditingController();
    String? validationError;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('تغيير كلمة المرور'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: currentPassword,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'كلمة المرور الحالية'),
                ),
                TextField(
                  controller: newPassword,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة (12 حرفاً على الأقل)'),
                ),
                TextField(
                  controller: confirmation,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور الجديدة'),
                ),
                if (validationError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      validationError!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  if (currentPassword.text.isEmpty) {
                    setDialogState(() => validationError = 'أدخل كلمة المرور الحالية');
                  } else if (newPassword.text.length < 12) {
                    setDialogState(() => validationError = 'كلمة المرور الجديدة يجب ألا تقل عن 12 حرفاً');
                  } else if (newPassword.text != confirmation.text) {
                    setDialogState(() => validationError = 'تأكيد كلمة المرور غير مطابق');
                  } else {
                    Navigator.pop(dialogContext, true);
                  }
                },
                child: const Text('تأكيد التغيير'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true) return;
      await widget.auth.changePassword(
        currentPassword: currentPassword.text,
        newPassword: newPassword.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تغيير كلمة المرور وتحديث الجلسة الحالية')),
        );
      }
    } catch (error) {
      if (mounted) {
        final message = error is ApiException
            ? error.message
            : 'تعذر تغيير كلمة المرور؛ تحقق من الاتصال وحاول مجدداً';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } finally {
      currentPassword.dispose();
      newPassword.dispose();
      confirmation.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('مساحة العمل'),
            actions: [
              IconButton(
                onPressed: _changePassword,
                tooltip: 'تغيير كلمة المرور',
                icon: const Icon(Icons.key_outlined),
              ),
              IconButton(
                onPressed: _revokeAllSessions,
                tooltip: 'إبطال جميع الجلسات',
                icon: const Icon(Icons.phonelink_lock_outlined),
              ),
              IconButton(
                onPressed: _logout,
                tooltip: 'تسجيل الخروج',
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _companies,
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
                        Text('تعذر تحميل مساحة العمل: ' + snapshot.error.toString()),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => setState(
                            () => _companies = WorkspaceRepository(widget.api).companies(),
                          ),
                          child: const Text('إعادة المحاولة'),
                        ),
                        TextButton(
                          onPressed: _logout,
                          child: const Text('تسجيل الخروج'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              final companies = snapshot.data ?? [];
              if (companies.isEmpty) {
                return const Center(child: Text('لا توجد مساحة عمل مرتبطة بهذا الحساب'));
              }
              final company = companies.first;
              final companyId = company['id'].toString();
              final currency = company['base_currency']?.toString() ?? 'GBP';
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.storefront, size: 36),
                      title: Text(company['name']?.toString() ?? 'المتجر'),
                      subtitle: Text('العملة الأساسية: ' + currency),
                    ),
                  ),
                  SyncQueueStatusCard(
                    companyId: companyId,
                    onSync: _cashSync.syncNow,
                    refreshToken: _syncRevision,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.account_balance_wallet_outlined),
                      title: const Text('الصناديق والبنوك'),
                      subtitle: const Text('الأرصدة والمقبوضات والمدفوعات'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteCashScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: FinanceRepository(widget.api),
                            loadBranches: () => WorkspaceRepository(widget.api).branches(companyId),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.build_circle_outlined),
                      title: const Text('طلبات الصيانة'),
                      subtitle: const Text('استقبال الأجهزة ومتابعة مراحل الإصلاح'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteRepairsScreen(
                            companyId: companyId,
                            repository: RemoteRepairsRepository(widget.api),
                            loadBranches: () => WorkspaceRepository(widget.api).branches(companyId),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: const Text('المنتجات والكتالوج'),
                      subtitle: const Text('إضافة المنتجات والأسعار والباركود'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteCatalogScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: CatalogRepository(widget.api),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.swap_horiz),
                      title: const Text('تحويلات المخزون بين الفروع'),
                      subtitle: const Text('إنشاء التحويلات والموافقة والصرف والاستلام الجزئي'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteStockTransfersScreen(
                            companyId: companyId,
                            api: widget.api,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.point_of_sale),
                      title: const Text('المبيعات والمشتريات'),
                      subtitle: const Text('فواتير البيع وأوامر الشراء والاستلام الجزئي'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteOperationsScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: RemoteOperationsRepository(
                              widget.api,
                              syncNow: _cashSync.syncNow,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: const Text('المصروفات التشغيلية'),
                      subtitle: const Text('تسجيل المصروفات وربطها بالقيود المحاسبية'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteExpensesScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: ExpensesRepository(widget.api, syncNow: _cashSync.syncNow),
                            loadBranches: () => WorkspaceRepository(widget.api).branches(companyId),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.analytics_outlined),
                      title: const Text('التقارير المركزية'),
                      subtitle: const Text('مؤشرات المبيعات والتحصيل والمصروفات والمخزون والصيانة'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteReportsScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: RemoteReportsRepository(widget.api),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.account_balance),
                      title: const Text('المحاسبة وميزان المراجعة'),
                      subtitle: const Text('الحسابات والقيود المالية المركزية'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => AccountingScreen(
                            companyId: companyId,
                            currencyCode: currency,
                            repository: AccountingRepository(widget.api),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.groups_outlined),
                      title: const Text('إدارة الموظفين'),
                      subtitle: const Text('عرض أعضاء الشركة وإضافة حسابات الموظفين'),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => EmployeesScreen(
                            companyId: companyId,
                            repository: EmployeeRepository(widget.api),
                          ),
                        ),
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
