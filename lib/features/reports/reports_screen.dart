// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import '../../core/database/reports_repository.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({required this.companyId, required this.currencyCode, super.key});
  final String companyId;
  final String currencyCode;
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _repository = ReportsRepository();
  late Future<Map<String, int>> _summary;

  @override
  void initState() {
    super.initState();
    _summary = _repository.loadSummary(widget.companyId);
  }

  Future<void> _refresh() async {
    final future = _repository.loadSummary(widget.companyId);
    setState(() => _summary = future);
    await future;
  }

  Widget _metric(String title, String value, IconData icon, {String? subtitle}) => Card(
    child: ListTile(
      leading: CircleAvatar(child: Icon(icon)),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
    ),
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('التقارير ومؤشرات الأداء'), actions: [
        IconButton(tooltip: 'تحديث', onPressed: _refresh, icon: const Icon(Icons.refresh)),
      ]),
      body: FutureBuilder<Map<String, int>>(
        future: _summary,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return Center(child: Text('تعذر تحميل التقارير: ${snapshot.error}'));
          final data = snapshot.data!;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(padding: const EdgeInsets.all(14), children: [
              Text('ملخص النشاط منذ بدء الاستخدام', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              _metric('عدد الفواتير', data['salesCount'].toString(), Icons.receipt_long),
              _metric('إجمالي المبيعات', '${data['salesTotal']} ${widget.currencyCode}', Icons.point_of_sale),
              _metric('المبالغ المحصلة', '${data['salesPaid']} ${widget.currencyCode}', Icons.payments_outlined),
              _metric('المبالغ المتبقية', '${data['salesDue']} ${widget.currencyCode}', Icons.account_balance_wallet_outlined),
              const Divider(height: 24),
              _metric('المنتجات النشطة', data['productsCount'].toString(), Icons.inventory_2_outlined),
              _metric('وحدات المخزون الصافية', data['stockUnits'].toString(), Icons.warehouse_outlined),
              _metric('العملاء', data['customersCount'].toString(), Icons.people_alt_outlined),
              _metric('الموردون', data['suppliersCount'].toString(), Icons.local_shipping_outlined),
              _metric('أوامر الشراء', data['purchaseOrders'].toString(), Icons.shopping_cart_outlined),
              _metric('طلبات الصيانة المفتوحة', data['repairsActive'].toString(), Icons.build_circle_outlined),
              const SizedBox(height: 10),
              const Text('هذه المؤشرات تُحسب من البيانات المحلية المسجلة على هذا الجهاز، ولا تشمل أجهزة أو فروعاً أخرى قبل تفعيل الخادم والمزامنة.', style: TextStyle(color: Colors.black54, fontSize: 12)),
            ]),
          );
        },
      ),
    ),
  );
}
