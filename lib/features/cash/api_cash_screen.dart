// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

class ApiCashScreen extends StatefulWidget {
  const ApiCashScreen({required this.api, required this.companyId, required this.currencyCode, super.key});

  final ApiClient api;
  final String companyId;
  final String currencyCode;

  @override
  State<ApiCashScreen> createState() => _ApiCashScreenState();
}

class _ApiCashScreenState extends State<ApiCashScreen> {
  late Future<_CashData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<_CashData> _load() async {
    final values = await Future.wait([
      widget.api.get('/api/v1/cash-accounts', companyId: widget.companyId),
      widget.api.get('/api/v1/cash-accounts/balances', companyId: widget.companyId),
      widget.api.get('/api/v1/cash-transactions?limit=50', companyId: widget.companyId),
      widget.api.get('/api/v1/sales', companyId: widget.companyId),
      widget.api.get('/api/v1/contacts?contact_type=customer', companyId: widget.companyId),
      widget.api.get('/api/v1/customer-balances', companyId: widget.companyId),
      widget.api.get('/api/v1/contacts?contact_type=supplier', companyId: widget.companyId),
      widget.api.get('/api/v1/supplier-balances', companyId: widget.companyId),
    ]);
    return _CashData(
      accounts: (values[0] as List).cast<Map>(),
      balances: (values[1] as List).cast<Map>(),
      transactions: (values[2] as List).cast<Map>(),
      sales: (values[3] as List).cast<Map>(),
      customers: (values[4] as List).cast<Map>(),
      customerBalances: (values[5] as List).cast<Map>(),
      suppliers: (values[6] as List).cast<Map>(),
      supplierBalances: (values[7] as List).cast<Map>(),
    );
  }

  Future<void> _refresh() async {
    final next = _load();
    setState(() => _data = next);
    await next;
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _createAccount() async {
    final form = GlobalKey<FormState>();
    final code = TextEditingController();
    final name = TextEditingController();
    final currency = TextEditingController(text: widget.currencyCode);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة صندوق أو حساب نقدي'),
          content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: code, decoration: const InputDecoration(labelText: 'رمز الحساب'), validator: (v) => v == null || v.trim().length < 2 ? 'مطلوب' : null),
              TextFormField(controller: name, decoration: const InputDecoration(labelText: 'اسم الحساب'), validator: (v) => v == null || v.trim().length < 2 ? 'مطلوب' : null),
              TextFormField(controller: currency, textCapitalization: TextCapitalization.characters, maxLength: 3, decoration: const InputDecoration(labelText: 'العملة (مثل GBP)'), validator: (v) => v == null || v.trim().length != 3 ? 'أدخل رمز العملة من 3 أحرف' : null),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(dialogContext, true); }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/cash-accounts', companyId: widget.companyId, body: {
          'code': code.text.trim(),
          'name': name.text.trim(),
          'currency_code': currency.text.trim().toUpperCase(),
        });
        await _refresh();
      } catch (error) {
        _message('تعذر إنشاء الحساب: $error');
      }
    }
    code.dispose();
    name.dispose();
    currency.dispose();
  }

  Future<void> _recordTransaction(_CashData data) async {
    if (data.accounts.isEmpty) {
      _message('أنشئ صندوقاً أو حساباً نقدياً أولاً');
      return;
    }
    final postedSales = data.sales.where((sale) => sale['status'] == 'posted' && sale['customer_id'] != null).toList();
    String accountId = data.accounts.first['id'].toString();
    String direction = 'in';
    String? saleId = postedSales.isEmpty ? null : postedSales.first['id'].toString();
    String? supplierId = data.suppliers.isEmpty ? null : data.suppliers.first['id'].toString();
    String method = 'cash';
    final amount = TextEditingController();
    final reference = TextEditingController();
    final form = GlobalKey<FormState>();

    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل حركة مالية'),
            content: SizedBox(
              width: 440,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButtonFormField<String>(
                      value: accountId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'الصندوق / الحساب'),
                      items: data.accounts.map((item) => DropdownMenuItem<String>(
                        value: item['id'].toString(),
                        child: Text(item['name'].toString()),
                      )).toList(),
                      onChanged: (v) { if (v != null) setDialogState(() => accountId = v); },
                    ),
                    DropdownButtonFormField<String>(
                      value: direction,
                      decoration: const InputDecoration(labelText: 'نوع الحركة'),
                      items: const [
                        DropdownMenuItem(value: 'in', child: Text('قبض / وارد')),
                        DropdownMenuItem(value: 'out', child: Text('صرف / صادر')),
                      ],
                      onChanged: (v) { if (v != null) setDialogState(() { direction = v; if (direction == 'out') saleId = null; }); },
                    ),
                    if (direction == 'out' && data.suppliers.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: supplierId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'المورد (اختياري)'),
                        items: [
                          const DropdownMenuItem<String>(value: null, child: Text('مصروف غير مرتبط بمورد')),
                          ...data.suppliers.map((supplier) => DropdownMenuItem<String>(
                            value: supplier['id'].toString(),
                            child: Text(supplier['name'].toString()),
                          )),
                        ],
                        onChanged: (v) => setDialogState(() => supplierId = v),
                      ),
                    if (direction == 'in' && postedSales.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: saleId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'الفاتورة (اختياري للقبض العام)'),
                        items: [
                          const DropdownMenuItem<String>(value: null, child: Text('قبض غير مرتبط بفاتورة')),
                          ...postedSales.map((sale) => DropdownMenuItem<String>(
                            value: sale['id'].toString(),
                            child: Text('${sale['invoice_number']} • ${sale['total_minor']}'),
                          )),
                        ],
                        onChanged: (v) => setDialogState(() => saleId = v),
                      ),
                    TextFormField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'المبلغ بأصغر وحدة نقدية'),
                      validator: (v) { final n = int.tryParse(v ?? ''); return n == null || n <= 0 ? 'أدخل مبلغاً أكبر من صفر' : null; },
                    ),
                    DropdownButtonFormField<String>(
                      value: method,
                      decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                      items: const [
                        DropdownMenuItem(value: 'cash', child: Text('نقداً')),
                        DropdownMenuItem(value: 'card', child: Text('بطاقة')),
                        DropdownMenuItem(value: 'bank', child: Text('تحويل مصرفي')),
                        DropdownMenuItem(value: 'other', child: Text('أخرى')),
                      ],
                      onChanged: (v) { if (v != null) setDialogState(() => method = v); },
                    ),
                    TextFormField(controller: reference, decoration: const InputDecoration(labelText: 'المرجع (اختياري)')),
                  ]),
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () { if (form.currentState!.validate()) Navigator.pop(dialogContext, true); }, child: const Text('تسجيل')),
            ],
          ),
        ),
      ),
    );

    if (accepted == true) {
      try {
        await widget.api.post('/api/v1/cash-transactions', companyId: widget.companyId, body: {
          'cash_account_id': accountId,
          'direction': direction,
          'amount_minor': int.parse(amount.text),
          'payment_method': method,
          'sale_id': direction == 'in' ? saleId : null,
          'contact_id': direction == 'out' ? supplierId : null,
          'reference': reference.text.trim().isEmpty ? null : reference.text.trim(),
          'idempotency_key': 'cash-ui-${DateTime.now().microsecondsSinceEpoch}',
        });
        await _refresh();
      } catch (error) {
        _message('تعذر تسجيل الحركة: $error');
      }
    }
    amount.dispose();
    reference.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('الصناديق والمدفوعات'),
        actions: [IconButton(onPressed: _refresh, tooltip: 'تحديث', icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<_CashData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('تعذر تحميل الحسابات المالية'),
              TextButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
            ]));
          }
          final data = snapshot.data!;
          final accountNames = {for (final a in data.accounts) a['id'].toString(): a['name'].toString()};
          final balances = {for (final b in data.balances) b['cash_account_id'].toString(): b};
          final customerNames = {for (final c in data.customers) c['id'].toString(): c['name'].toString()};
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  Expanded(child: Text('الصناديق والحسابات', style: Theme.of(context).textTheme.titleLarge)),
                  TextButton.icon(onPressed: _createAccount, icon: const Icon(Icons.add), label: const Text('حساب جديد')),
                ]),
                if (data.accounts.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('لا توجد حسابات نقدية. أضف الصندوق الرئيسي للبدء.')))
                else
                  ...data.accounts.map((account) {
                    final balance = balances[account['id'].toString()];
                    return Card(child: ListTile(
                      leading: const Icon(Icons.account_balance_wallet_outlined),
                      title: Text(account['name'].toString()),
                      subtitle: Text('رمز الحساب: ${account['code']}'),
                      trailing: Text('${balance?['balance_minor'] ?? 0} ${account['currency_code']}'),
                    ));
                  }),
                const SizedBox(height: 20),
                Text('أرصدة العملاء', style: Theme.of(context).textTheme.titleLarge),
                if (data.customerBalances.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد أرصدة عملاء حالياً')))
                else
                  ...data.customerBalances.map((item) {
                    final id = item['contact_id'].toString();
                    return Card(child: ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(customerNames[id] ?? item['customer_name'].toString()),
                      subtitle: Text('فواتير: ${item['invoiced_minor']} • المقبوض: ${item['received_minor']}'),
                      trailing: Text(item['balance_minor'].toString()),
                    ));
                  }),
                const SizedBox(height: 20),
                Text('أرصدة الموردين', style: Theme.of(context).textTheme.titleLarge),
                if (data.supplierBalances.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد أرصدة موردين حالياً')))
                else
                  ...data.supplierBalances.map((item) => Card(child: ListTile(
                    leading: const Icon(Icons.local_shipping_outlined),
                    title: Text(item['supplier_name'].toString()),
                    subtitle: Text('مشتريات مستلمة: ${item['received_cost_minor']} • المدفوع: ${item['paid_minor']}'),
                    trailing: Text(item['balance_minor'].toString()),
                  ))),
                const SizedBox(height: 20),
                Text('آخر الحركات المالية', style: Theme.of(context).textTheme.titleLarge),
                if (data.transactions.isEmpty)
                  const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد حركات مالية بعد')))
                else
                  ...data.transactions.map((item) {
                    final incoming = item['direction'] == 'in';
                    return Card(child: ListTile(
                      leading: Icon(incoming ? Icons.south_west : Icons.north_east),
                      title: Text('${incoming ? 'قبض' : 'صرف'} • ${item['payment_method']}'),
                      subtitle: Text('${accountNames[item['cash_account_id'].toString()] ?? 'حساب'} • ${item['reference'] ?? 'بدون مرجع'}'),
                      trailing: Text('${incoming ? '+' : '-'}${item['amount_minor']}'),
                    ));
                  }),
                const SizedBox(height: 90),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FutureBuilder<_CashData>(
        future: _data,
        builder: (context, snapshot) => FloatingActionButton.extended(
          onPressed: snapshot.hasData ? () => _recordTransaction(snapshot.data!) : null,
          icon: const Icon(Icons.payments_outlined),
          label: const Text('حركة مالية'),
        ),
      ),
    ),
  );
}

class _CashData {
  const _CashData({
    required this.accounts,
    required this.balances,
    required this.transactions,
    required this.sales,
    required this.customers,
    required this.customerBalances,
    required this.suppliers,
    required this.supplierBalances,
  });
  final List<Map> accounts;
  final List<Map> balances;
  final List<Map> transactions;
  final List<Map> sales;
  final List<Map> customers;
  final List<Map> customerBalances;
  final List<Map> suppliers;
  final List<Map> supplierBalances;
}
