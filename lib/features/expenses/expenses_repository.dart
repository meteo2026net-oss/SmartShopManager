// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/database/local_expenses_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class ExpensesRepository {
  ExpensesRepository(this._api, {ExpensesLocalStore? local})
      : _local = local ?? LocalExpensesRepository();

  final ApiClient _api;
  final LocalExpensesRepository _local;

  Future<List<Map<String, dynamic>>> list(String companyId) async {
    try {
      final response = await _api.get('/api/v1/companies/$companyId/expenses');
      final items = response['items'];
      if (items is List) {
        for (final item in items.whereType<Map<String, dynamic>>()) {
          await _local.cacheRemote(item, companyId);
        }
      }
    } catch (_) {
      // The local ledger remains available while offline or during API outages.
    }
    return _local.list(companyId);
  }

  Future<Map<String, dynamic>> create(
    String companyId, {
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) => _local.create(
        companyId: companyId,
        category: category,
        description: description,
        amountMinor: amountMinor,
        paymentMethod: paymentMethod,
        branchId: branchId,
        idempotencyKey: idempotencyKey,
      );
}
