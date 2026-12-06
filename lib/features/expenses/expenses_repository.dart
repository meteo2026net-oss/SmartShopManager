// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/network/api_client.dart';

class ExpensesRepository {
  ExpensesRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> list(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/expenses');
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  Future<Map<String, dynamic>> create(
    String companyId, {
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) => _api.post('/api/v1/companies/$companyId/expenses',
      idempotencyKey: idempotencyKey, body: {
        'category': category,
        'description': description,
        'amount_minor': amountMinor,
        'payment_method': paymentMethod,
        if (branchId != null) 'branch_id': branchId,
      });
}
