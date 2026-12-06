// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../contacts/api_contacts_screen.dart';
import '../cash/api_cash_screen.dart';
import '../purchases/api_purchases_screen.dart';
import '../repairs/api_repair_screen.dart';
import '../sync/sync_screen.dart';
import '../inventory/api_inventory_screen.dart';
import '../sales/api_sales_screen.dart';

class ApiHomeScreen extends StatefulWidget {
  const ApiHomeScreen({required this.company, required this.api, super.key});
  final Map<String, dynamic> company;
  final ApiClient api;
  @override
  State<ApiHomeScreen> createState() => _ApiHomeScreenState();
}

class _ApiHomeScreenState extends State<ApiHomeScreen> {
  late Future<dynamic> _products;
  @override
  void initState() {
    super.initState();
    _products = _loadProducts();
  }

  Future<dynamic> _loadProducts() => widget.api.get('/api/v1/products', companyId: widget.company['id'] as String);
  void _refresh() => setState(() => _products = _loadProducts());

  Future<void> _addProduct() async {
    final sku = TextEditingController();
    final name = TextEditingController();
    final form = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إضافة منتج إلى الخادم'),
        content: Form(
          key: form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: sku, decoration: const InputDecoration(labelText: 'رمز المنتج SKU'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
            TextFormField(controller: name, decoration: const InputDecoration(labelText: 'اسم المنتج'), validator: (v) => v == null || v.trim().isEmpty ? 'مطلوب' : null),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(context, true); }, child: const Text('حفظ')),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/products', companyId: widget.company['id'] as String, body: {
          'sku': sku.text.trim(), 'name': name.text.trim(), 'unit_price_minor': 0, 'cost_price_minor': 0,
        });
        _refresh();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
    sku.dispose(); name.dispose();
  }

  Future<void> _logout() async {
    await widget.api.clearToken();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('SmartShopManager'), actions: [IconButton(onPressed: _logout, tooltip: 'تسجيل الخروج', icon: const Icon(Icons.logout))]),
          floatingActionButton: FloatingActionButton.extended(onPressed: _addProduct, icon: const Icon(Icons.add), label: const Text('إضافة منتج')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(child: ListTile(
                leading: const Icon(Icons.business, color: Color(0xFF176B5B)),
                title: Text(widget.company['name']?.toString() ?? 'الشركة'),
                subtitle: Text('الدور: ${widget.company['role'] ?? '—'} • العملة: ${widget.company['base_currency'] ?? '—'}'),
              )),
              const SizedBox(height: 16),
              Text('إدارة جهات الاتصال', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.people_alt_outlined),
                  title: const Text('العملاء'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ApiContactsScreen(api: widget.api, companyId: widget.company['id'] as String, contactType: 'customer'))),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.local_shipping_outlined),
                  title: const Text('الموردون'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ApiContactsScreen(api: widget.api, companyId: widget.company['id'] as String, contactType: 'supplier'))),
                ),
              ])),
              const SizedBox(height: 16),
              Text('المبيعات والفواتير', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.point_of_sale_outlined),
                title: const Text('إدارة المبيعات والفواتير'),
                subtitle: const Text('إنشاء مسودات الفواتير واعتمادها'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ApiSalesScreen(api: widget.api, companyId: widget.company['id'] as String))),
              )),
              const SizedBox(height: 16),
              Text('المخزون والمستودعات', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.warehouse_outlined),
                title: const Text('إدارة المستودعات والأرصدة'),
                subtitle: const Text('عرض الأرصدة وتسجيل الاستلام والصرف والتسويات'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ApiInventoryScreen(api: widget.api, companyId: widget.company['id'] as String),
                )),
              )),
              const SizedBox(height: 16),
              Text('الصناديق والمدفوعات', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('إدارة الصناديق والمدفوعات'),
                subtitle: const Text('حركات القبض والصرف وأرصدة العملاء'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ApiCashScreen(
                    api: widget.api,
                    companyId: widget.company['id'] as String,
                    currencyCode: widget.company['base_currency']?.toString() ?? 'USD',
                  ),
                )),
              )),
              const SizedBox(height: 16),
              Text('المشتريات والموردون', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.shopping_cart_outlined),
                title: const Text('أوامر الشراء والاستلام'),
                subtitle: const Text('إنشاء أوامر الشراء والاستلام الجزئي أو الكامل للمستودعات'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ApiPurchasesScreen(api: widget.api, companyId: widget.company['id'] as String),
                )),
              )),
              const SizedBox(height: 16),
              Text('الصيانة وخدمات الإصلاح', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.build_circle_outlined),
                title: const Text('بطاقات الصيانة والإصلاح'),
                subtitle: const Text('تتبع الجهاز من الاستلام حتى التسليم مع خصم قطع الغيار عند الإكمال'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ApiRepairScreen(api: widget.api, companyId: widget.company['id'] as String),
                )),
              )),
              const SizedBox(height: 16),
              Text('المزامنة والعمل دون اتصال', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.sync),
                title: const Text('مزامنة البيانات المحلية'),
                subtitle: const Text('إرسال العمليات المعلقة من قاعدة SQLite إلى هذه الشركة'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => SyncScreen(api: widget.api, remoteCompanyId: widget.company['id'] as String),
                )),
              )),
              const SizedBox(height: 16),
              Text('المنتجات المحفوظة على الخادم', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              FutureBuilder<dynamic>(
                future: _products,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
                  if (snapshot.hasError) return Card(child: ListTile(title: const Text('تعذر تحميل المنتجات'), subtitle: Text(snapshot.error.toString()), trailing: IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh))));
                  final rows = snapshot.data as List? ?? const [];
                  if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('لا توجد منتجات بعد. أضف أول منتج للبدء.')));
                  return Card(child: Column(children: rows.map((item) {
                    final product = Map<String, dynamic>.from(item as Map);
                    return ListTile(leading: const Icon(Icons.inventory_2_outlined), title: Text(product['name'].toString()), subtitle: Text('SKU: ${product['sku']}'));
                  }).toList()));
                },
              ),
              const SizedBox(height: 80),
            ],
          ),
        ),
      );
}
