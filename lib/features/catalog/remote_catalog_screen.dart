// ignore_for_file: deprecated_member_use, require_trailing_commas, prefer_interpolation_to_compose_strings

import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:intl/intl.dart';

import 'catalog_repository.dart';

class RemoteCatalogScreen extends StatefulWidget {
  const RemoteCatalogScreen({
    required this.companyId,
    required this.currencyCode,
    required this.repository,
    super.key,
  });

  final String companyId;
  final String currencyCode;
  final CatalogRepository repository;

  @override
  State<RemoteCatalogScreen> createState() => _RemoteCatalogScreenState();
}

class _RemoteCatalogScreenState extends State<RemoteCatalogScreen> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.repository.products(widget.companyId);
  }

  void _refresh() => setState(() => _future = widget.repository.products(widget.companyId));

  String _money(dynamic minor) => NumberFormat.currency(name: widget.currencyCode)
      .format((minor as num? ?? 0).toDouble() / 100);


  Future<void> _archive(Map<String, dynamic> product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: AlertDialog(
          title: const Text('أرشفة المنتج'),
          content: Text('هل تريد أرشفة «${product['name']}»؟ لن يظهر ضمن المنتجات النشطة.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('تأكيد الأرشفة'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.repository.archiveProduct(
        widget.companyId,
        productId: product['id'].toString(),
      );
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمت أرشفة المنتج')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذرت أرشفة المنتج: $error')),
      );
    }
  }

  Future<void> _add() async {
    final sku = TextEditingController();
    final name = TextEditingController();
    final barcode = TextEditingController();
    final sale = TextEditingController(text: '0');
    final cost = TextEditingController(text: '0');
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة منتج إلى الكتالوج'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: sku, decoration: const InputDecoration(labelText: 'رمز SKU')),
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم المنتج')),
                  TextField(controller: barcode, decoration: const InputDecoration(labelText: 'الباركود (اختياري)')),
                  TextField(controller: sale, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'سعر البيع بأصغر وحدة')),
                  TextField(controller: cost, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'تكلفة الشراء بأصغر وحدة')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final saleValue = int.tryParse(sale.text.trim());
                final costValue = int.tryParse(cost.text.trim());
                if (sku.text.trim().isNotEmpty && name.text.trim().length >= 2 &&
                    saleValue != null && saleValue >= 0 && costValue != null && costValue >= 0) {
                  Navigator.pop(dialogContext, {
                    'sku': sku.text.trim(),
                    'name': name.text.trim(),
                    'barcode': barcode.text.trim(),
                    'sale': saleValue.toString(),
                    'cost': costValue.toString(),
                  });
                }
              },
              child: const Text('حفظ المنتج'),
            ),
          ],
        ),
      ),
    );
    sku.dispose();
    name.dispose();
    barcode.dispose();
    sale.dispose();
    cost.dispose();
    if (values == null || !mounted) return;
    try {
      await widget.repository.createProduct(
        widget.companyId,
        sku: values['sku']!,
        name: values['name']!,
        barcode: values['barcode']!.isEmpty ? null : values['barcode'],
        unitPriceMinor: int.parse(values['sale']!),
        costPriceMinor: int.parse(values['cost']!),
      );
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تمت إضافة المنتج إلى الكتالوج')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت إضافة المنتج: ' + error.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widgets.TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('المنتجات والكتالوج'),
            actions: [IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh))],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('منتج جديد'),
          ),
          body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('تعذر تحميل المنتجات: ' + snapshot.error.toString()));
              }
              final products = snapshot.data ?? [];
              if (products.isEmpty) return const Center(child: Text('أضف المنتجات لبدء البيع والشراء'));
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: products.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final product = products[index];
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                    title: Text(product['name'].toString()),
                    subtitle: Text('SKU: ' + product['sku'].toString() +
                        (product['barcode'] == null ? '' : ' · ' + product['barcode'].toString()) +
                        ' · تكلفة ' + _money(product['cost_price_minor'])),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_money(product['unit_price_minor'])),
                        IconButton(
                          tooltip: 'أرشفة المنتج',
                          onPressed: () => _archive(product),
                          icon: const Icon(Icons.archive_outlined),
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
