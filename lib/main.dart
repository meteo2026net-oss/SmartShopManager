// Flutter 3.50 emits infos for the Material localization API used by this app.
// Keep the initial UI migration isolated while the app's localization layer is updated.
// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/database/app_database.dart';
import 'core/database/store_repository.dart';
import 'features/contacts/contacts_screen.dart';
import 'features/inventory/products_screen.dart';
import 'features/purchases/purchases_screen.dart';
import 'features/sales/sales_screen.dart';
import 'features/repairs/repairs_screen.dart';
import 'features/branches/branches_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/finance/cash_screen.dart';
import 'features/auth/remote_auth_gate.dart';


void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartShopManagerApp());
}

class SmartShopManagerApp extends StatelessWidget {
  const SmartShopManagerApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SmartShopManager',
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF176B5B)),
      scaffoldBackgroundColor: const Color(0xFFF5F7F6),
    ),
    home: const _AppEntryScreen(),
  );
}

class _AppEntryScreen extends StatelessWidget {
  const _AppEntryScreen();

  @override
  Widget build(BuildContext context) {
    const apiBaseUrl = String.fromEnvironment('API_BASE_URL');
    if (apiBaseUrl.isNotEmpty) {
      return const RemoteAuthGate(apiBaseUrl: apiBaseUrl);
    }
    return const _BootstrapScreen();
  }
}

class _BootstrapScreen extends StatefulWidget {
  const _BootstrapScreen();
  @override
  State<_BootstrapScreen> createState() => _BootstrapScreenState();
}

class _BootstrapScreenState extends State<_BootstrapScreen> {
  late Future<List<Map<String, Object?>>> _future;
  @override
  void initState() {
    super.initState();
    _future = _load();
  }
  Future<List<Map<String, Object?>>> _load() async {
    final db = await AppDatabase.instance.database;
    return db.query('companies', where: 'is_active = 1', orderBy: 'created_at', limit: 1);
  }
  void _reload() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, Object?>>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: CircularProgressIndicator())));
      }
      if (snapshot.hasError) {
        return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
          body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('تعذر فتح قاعدة البيانات المحلية'),
            const SizedBox(height: 12),
            Text(snapshot.error.toString(), textAlign: TextAlign.center),
            FilledButton(onPressed: _reload, child: const Text('إعادة المحاولة')),
          ])),
        ));
      }
      final rows = snapshot.data ?? [];
      if (rows.isEmpty) return OnboardingScreen(onCreated: _reload);
      return _DashboardScreen(company: rows.first);
    },
  );
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({required this.onCreated, super.key});
  final VoidCallback onCreated;
  @override
  State<OnboardingScreen> createState() => OnboardingScreenState();
}

class OnboardingScreenState extends State<OnboardingScreen> {
  final _form = GlobalKey<FormState>();
  final _company = TextEditingController();
  final _branch = TextEditingController(text: 'الفرع الرئيسي');
  final _branchCode = TextEditingController(text: 'MAIN');
  final _warehouse = TextEditingController(text: 'المستودع الرئيسي');
  final _warehouseCode = TextEditingController(text: 'MAIN-WH');
  final _currency = TextEditingController(text: 'GBP');
  String _organizationType = 'company';
  String _businessActivity = 'general';
  bool _saving = false;

  @override
  void dispose() {
    _company.dispose(); _branch.dispose(); _branchCode.dispose();
    _warehouse.dispose(); _warehouseCode.dispose(); _currency.dispose();
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty ? 'هذا الحقل مطلوب' : null;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await StoreRepository().createInitialWorkspace(
        companyName: _company.text,
        branchName: _branch.text,
        branchCode: _branchCode.text,
        warehouseName: _warehouse.text,
        warehouseCode: _warehouseCode.text,
        currencyCode: _currency.text,
        organizationType: _organizationType,
        businessActivity: _businessActivity,
      );
      if (mounted) widget.onCreated();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر حفظ الإعداد: ' + error.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String label, TextEditingController controller, {String? helper}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      validator: _required,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: label, helperText: helper, border: const OutlineInputBorder()),
    ),
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('إعداد المتجر لأول مرة')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.storefront_rounded, size: 52, color: Color(0xFF176B5B)),
        const SizedBox(height: 12),
        Text('إعداد نشاطك التجاري', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        const Text('أخبرنا بطبيعة جهتك ونشاطها لنهيّئ لك نظام المبيعات والمخزون والمحاسبة والديون المناسب.'),
        const SizedBox(height: 14),
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ماذا يقدم لك SmartShopManager؟', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                SizedBox(height: 8),
                Text('• المبيعات والفواتير والعملاء والتحصيل والديون المستحقة.'),
                Text('• المشتريات والموردون والذمم والدفعات المستحقة.'),
                Text('• إدارة الأصناف والمستودعات والجرد والتحويلات.'),
                Text('• محاسبة مزدوجة وقيود يومية ودليل حسابات وميزان مراجعة.'),
                Text('• المصروفات والإيرادات والصناديق والبنوك والتسويات.'),
                Text('• الفروع والموظفون وصلاحيات المالك والمحاسب ومدير المبيعات.'),
                Text('• تقارير الأرباح والمخزون والذمم والحركة المالية.'),
                SizedBox(height: 8),
                Text('تُرحّل العمليات المالية إلى الحسابات وفق قواعد محاسبية؛ وتُستكمل دفاتر الذمم المتقدمة وأعمار الديون ضمن مراحل التطوير.', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Form(key: _form, child: Column(children: [
          _field('اسم الشركة أو الجهة', _company),
          DropdownButtonFormField<String>(
            initialValue: _organizationType,
            decoration: const InputDecoration(labelText: 'نوع الجهة', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'company', child: Text('شركة أو مؤسسة')),
              DropdownMenuItem(value: 'store', child: Text('متجر أو محل تجاري')),
              DropdownMenuItem(value: 'center', child: Text('مركز أو منشأة خدمية')),
              DropdownMenuItem(value: 'institution', child: Text('جهة أو مؤسسة تعليمية')),
              DropdownMenuItem(value: 'clinic', child: Text('عيادة أو مركز صحي')),
              DropdownMenuItem(value: 'other', child: Text('نشاط آخر')),
            ],
            onChanged: _saving ? null : (value) { if (value != null) setState(() => _organizationType = value); },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _businessActivity,
            decoration: const InputDecoration(labelText: 'النشاط الرئيسي', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'general', child: Text('تجارة عامة')),
              DropdownMenuItem(value: 'retail', child: Text('بيع بالتجزئة')),
              DropdownMenuItem(value: 'wholesale', child: Text('بيع بالجملة')),
              DropdownMenuItem(value: 'distribution', child: Text('توزيع ومستودعات')),
              DropdownMenuItem(value: 'services', child: Text('خدمات')),
              DropdownMenuItem(value: 'manufacturing', child: Text('تصنيع وإنتاج')),
              DropdownMenuItem(value: 'education', child: Text('تعليم وتدريب')),
              DropdownMenuItem(value: 'healthcare', child: Text('رعاية صحية')),
              DropdownMenuItem(value: 'repairs', child: Text('صيانة وإصلاح')),
            ],
            onChanged: _saving ? null : (value) { if (value != null) setState(() => _businessActivity = value); },
          ),
          const SizedBox(height: 12),
          _field('اسم الفرع الأول', _branch),
          _field('رمز الفرع', _branchCode),
          _field('اسم المستودع الأول', _warehouse),
          _field('رمز المستودع', _warehouseCode),
          _field('رمز العملة (3 أحرف)', _currency, helper: 'مثال: USD أو GBP'),
        ])),
        FilledButton.icon(
          onPressed: _saving ? null : _submit,
          icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline),
          label: Text(_saving ? 'جارٍ الحفظ...' : 'إنشاء مساحة العمل'),
        ),
        const SizedBox(height: 12),
        const Text('التهيئة محلية على هذا الجهاز؛ لم يتم تفعيل تسجيل الدخول أو الخادم أو المزامنة السحابية.', style: TextStyle(fontSize: 12, color: Colors.black54)),
      ])),
    ),
  );
}

class _DashboardScreen extends StatelessWidget {
  const _DashboardScreen({required this.company});
  final Map<String, Object?> company;
  static const _modules = <(String, String, IconData)>[
    ('المبيعات', 'نقطة البيع والفواتير', Icons.point_of_sale_rounded),
    ('المنتجات والمخزون', 'الأصناف والأرصدة والاستلام', Icons.inventory_2_outlined),
    ('العملاء', 'دليل العملاء', Icons.people_alt_outlined),
    ('الموردون', 'دليل الموردين', Icons.local_shipping_outlined),
    ('المشتريات', 'أوامر الشراء واستلام البضائع', Icons.shopping_cart_outlined),
    ('الصيانة', 'طلبات الإصلاح ومراحل العمل', Icons.build_circle_outlined),
    ('الفروع والمستودعات', 'إدارة مواقع التخزين', Icons.store_mall_directory_outlined),
    ('الحسابات', 'الصناديق والمدفوعات والمصروفات', Icons.account_balance_wallet_outlined),
    ('التقارير', 'مؤشرات النشاط والتقارير', Icons.bar_chart_rounded),
  ];

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('SmartShopManager')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF176B5B), Color(0xFF258C78)]),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('مساحة العمل النشطة', style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 6),
            Text(company['name'].toString(), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
            Text('العملة: ' + (company['base_currency']?.toString() ?? '—'), style: const TextStyle(color: Colors.white70)),
          ]),
        ),
        const SizedBox(height: 20),
        Text('أقسام النظام', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        GridView.builder(
          itemCount: _modules.length,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.25),
          itemBuilder: (context, index) {
            final item = _modules[index];
            return Card(clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) {
                if (index == 0) {
                  return SalesScreen(companyId: company['id']! as String, currencyCode: company['base_currency']?.toString() ?? 'USD');
                }
                if (index == 1) {
                  return ProductsScreen(companyId: company['id']! as String);
                }
                if (index == 2 || index == 3) {
                  return ContactsScreen(companyId: company['id']! as String, isSupplier: index == 3);
                }
                if (index == 4) {
                  return PurchasesScreen(companyId: company['id']! as String, currencyCode: company['base_currency']?.toString() ?? 'USD');
                }
                if (index == 5) {
                  return RepairsScreen(companyId: company['id']! as String);
                }
                if (index == 6) {
                  return BranchesScreen(companyId: company['id']! as String);
                }
                if (index == 7) {
                  return CashScreen(companyId: company['id']! as String, currencyCode: company['base_currency']?.toString() ?? 'USD');
                }
                if (index == 8) {
                  return ReportsScreen(companyId: company['id']! as String, currencyCode: company['base_currency']?.toString() ?? 'USD');
                }
                return _ModulePlaceholder(title: item.$1, description: item.$2);
              })),
              child: Padding(padding: const EdgeInsets.all(14), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center,
                children: [Icon(item.$3, size: 30, color: const Color(0xFF176B5B)), const SizedBox(height: 10), Text(item.$1, style: const TextStyle(fontWeight: FontWeight.bold)), const SizedBox(height: 4), Text(item.$2, style: const TextStyle(fontSize: 11, color: Colors.black54))],
              )),
            ));
          },
        ),
        const Card(child: ListTile(leading: Icon(Icons.cloud_off_outlined), title: Text('التشغيل الحالي محلي'), subtitle: Text('الخادم المركزي والحسابات والمزامنة والنسخ السحابي لم تُفعّل بعد.'))),
      ]),
    ),
  );
}

class _ModulePlaceholder extends StatelessWidget {
  const _ModulePlaceholder({required this.title, required this.description});
  final String title;
  final String description;
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(appBar: AppBar(title: Text(title)), body: Center(
      child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.construction_rounded, size: 48),
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(description, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        const Text('هذه الشاشة لم تُربط بعد بعمليات قاعدة البيانات.', textAlign: TextAlign.center),
      ])),
    )),
  );
}
