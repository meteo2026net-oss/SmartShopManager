import 'package:smart_shop_manager/core/network/api_client.dart';

/// Typed feature boundary for the central commerce API.
/// Amounts are integer minor units (for example pence), never floating point.
class CommerceRepository {
  CommerceRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> sales(String companyId) async {
    final result = await _api.get('/api/v1/companies/$companyId/sales');
    return _items(result);
  }

  Future<Map<String, dynamic>> createSale(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String invoiceNumber,
    required List<Map<String, dynamic>> lines,
    int discountMinor = 0,
    int initialPaymentMinor = 0,
    String paymentMethod = 'cash',
    String? customerName,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/sales',
      idempotencyKey: idempotencyKey,
      body: {
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'invoice_number': invoiceNumber,
        'customer_name': customerName,
        'discount_minor': discountMinor,
        'lines': lines,
        'initial_payment_minor': initialPaymentMinor,
        'payment_method': paymentMethod,
      },
    );
  }

  Future<Map<String, dynamic>> addPayment(
    String companyId,
    String invoiceId, {
    required int amountMinor,
    required String method,
    String? reference,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/sales/$invoiceId/payments',
      idempotencyKey: idempotencyKey,
      body: {
        'amount_minor': amountMinor,
        'method': method,
        'reference': reference,
      },
    );
  }

  Future<List<Map<String, dynamic>>> purchases(String companyId) async {
    final result = await _api.get('/api/v1/companies/$companyId/purchases');
    return _items(result);
  }

  Future<Map<String, dynamic>> createPurchase(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String orderNumber,
    required String supplierName,
    required List<Map<String, dynamic>> lines,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/purchases',
      idempotencyKey: idempotencyKey,
      body: {
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'order_number': orderNumber,
        'supplier_name': supplierName,
        'lines': lines,
      },
    );
  }

  Future<Map<String, dynamic>> receivePurchase(
    String companyId,
    String orderId, {
    required List<Map<String, dynamic>> lines,
    String? reference,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/purchases/$orderId/receipts',
      idempotencyKey: idempotencyKey,
      body: {'lines': lines, 'reference': reference},
    );
  }

  Future<List<Map<String, dynamic>>> expenses(String companyId) async {
    final result = await _api.get('/api/v1/companies/$companyId/expenses');
    return _items(result);
  }

  Future<Map<String, dynamic>> createExpense(
    String companyId, {
    String? branchId,
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/expenses',
      idempotencyKey: idempotencyKey,
      body: {
        'branch_id': branchId,
        'category': category,
        'description': description,
        'amount_minor': amountMinor,
        'payment_method': paymentMethod,
      },
    );
  }

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
