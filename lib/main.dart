// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartShopManagerApp());
}

class SmartShopManagerApp extends StatelessWidget {
  const SmartShopManagerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
        appBarTheme: const AppBarTheme(centerTitle: false),
      ),
      home: const DashboardScreen(),
    );
  }
}

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  static const modules = <_ModuleData>[
    _ModuleData('نقطة البيع', 'الفواتير والمدفوعات', Icons.point_of_sale_rounded, _ModuleKind.sales),
    _ModuleData('المخزون', 'المنتجات والجرد', Icons.inventory_2_outlined, _ModuleKind.inventory),
    _ModuleData('الصيانة', 'طلبات الإصلاح والفنيون', Icons.build_circle_outlined, _ModuleKind.repairs),
    _ModuleData('الفروع', 'إدارة مواقع الشركة', Icons.store_mall_directory_outlined, _ModuleKind.branches),
    _ModuleData('المشتريات', 'الموردون والاستلام', Icons.shopping_cart_outlined, _ModuleKind.purchases),
    _ModuleData('التقارير', 'الأداء والحسابات', Icons.bar_chart_rounded, _ModuleKind.reports),
  ];

  void _openModule(BuildContext context, _ModuleData module) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ModuleScreen(module: module),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('إدارة المتجر'),
          actions: [
            IconButton(
              tooltip: 'الإشعارات',
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('لا توجد إشعارات جديدة')),
              ),
              icon: const Icon(Icons.notifications_none_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF176B5B), Color(0xFF258C78)],
                  ),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'مرحباً بك في SmartShopManager',
                      style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'إدارة المبيعات والمخزون والصيانة من مكان واحد',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Text('الأقسام الرئيسية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              GridView.builder(
                itemCount: modules.length,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.35,
                ),
                itemBuilder: (context, index) => _ModuleTile(
                  module: modules[index],
                  onTap: () => _openModule(context, modules[index]),
                ),
              ),
              const SizedBox(height: 16),
              const Card(
                child: ListTile(
                  leading: Icon(Icons.cloud_outlined, color: Color(0xFF176B5B)),
                  title: Text('النسخ الاحتياطي السحابي'),
                  subtitle: Text('ربط Google Drive يتطلب إعداد OAuth وخدمة خلفية آمنة'),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'وضع العرض الحالي يستخدم بيانات تجريبية؛ لم يتم ربط قاعدة بيانات بعد.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _ModuleKind { sales, inventory, repairs, branches, purchases, reports }

class _ModuleData {
  const _ModuleData(this.title, this.subtitle, this.icon, this.kind);
  final String title;
  final String subtitle;
  final IconData icon;
  final _ModuleKind kind;
}

class _ModuleTile extends StatelessWidget {
  const _ModuleTile({required this.module, required this.onTap});
  final _ModuleData module;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(module.icon, size: 28, color: const Color(0xFF176B5B)),
              const SizedBox(height: 10),
              Text(module.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 3),
              Text(module.subtitle, style: const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModuleScreen extends StatefulWidget {
  const _ModuleScreen({super.key, required this.module});
  final _ModuleData module;

  @override
  State<_ModuleScreen> createState() => __ModuleScreenState();
}

class __ModuleScreenState extends State<_ModuleScreen> {
  int _cartCount = 0;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.module.title)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _ModuleContent(
              kind: widget.module.kind,
              cartCount: _cartCount,
              onAddToCart: () => setState(() => _cartCount++),
            ),
            const SizedBox(height: 18),
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('بيئة تجريبية'),
                subtitle: Text('المعلومات المعروضة أمثلة محلية وليست سجلات متجر حقيقية.'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleContent extends StatelessWidget {
  const _ModuleContent({required this.kind, required this.cartCount, required this.onAddToCart});
  final _ModuleKind kind;
  final int cartCount;
  final VoidCallback onAddToCart;

  @override
  Widget build(BuildContext context) {
    switch (kind) {
      case _ModuleKind.sales:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('السلة الحالية: $cartCount عنصر', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            const ListTile(title: Text('هاتف تجريبي'), subtitle: Text('مثال توضيحي — 250.00')),
            FilledButton.icon(onPressed: onAddToCart, icon: const Icon(Icons.add_shopping_cart), label: const Text('إضافة عنصر تجريبي')),
          ],
        );
      case _ModuleKind.inventory:
        return const Column(
          children: [
            ListTile(leading: Icon(Icons.phone_android), title: Text('هاتف ذكي تجريبي'), subtitle: Text('SKU: DEMO-001 • رصيد توضيحي: 5')),
            Divider(),
            ListTile(leading: Icon(Icons.headphones), title: Text('سماعة تجريبية'), subtitle: Text('SKU: DEMO-002 • رصيد توضيحي: 12')),
          ],
        );
      case _ModuleKind.repairs:
        return const Column(
          children: [
            ListTile(leading: Icon(Icons.build_circle_outlined), title: Text('تذكرة صيانة تجريبية #R-1001'), subtitle: Text('هاتف — قيد الفحص')),
            Divider(),
            ListTile(leading: Icon(Icons.check_circle_outline), title: Text('تذكرة صيانة تجريبية #R-1002'), subtitle: Text('جاهز للتسليم')),
          ],
        );
      case _ModuleKind.branches:
        return const Column(
          children: [
            ListTile(leading: Icon(Icons.store), title: Text('الفرع الرئيسي'), subtitle: Text('BR-001 • مثال تجريبي')),
            Divider(),
            ListTile(leading: Icon(Icons.storefront), title: Text('فرع السوق'), subtitle: Text('BR-002 • مثال تجريبي')),
          ],
        );
      case _ModuleKind.purchases:
        return const ListTile(leading: Icon(Icons.local_shipping_outlined), title: Text('إدارة أوامر الشراء'), subtitle: Text('ستظهر أوامر الشراء والموردون بعد ربط قاعدة البيانات.'));
      case _ModuleKind.reports:
        return const ListTile(leading: Icon(Icons.analytics_outlined), title: Text('التقارير والتحليلات'), subtitle: Text('ستُحسب المؤشرات من المبيعات والمخزون الفعليين بعد تنفيذ الخدمات الخلفية.'));
    }
  }
}
