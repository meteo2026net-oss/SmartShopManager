import 'dart:async';

// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/database/local_expenses_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class ExpensesRepository {
  ExpensesRepository(
    this._api, {
    ExpensesLocalStore? local,
    Future<void> Function()? syncNow,
  })  : _local = local ?? LocalExpensesRepository(),
        _syncNow = syncNow;

  final ApiClient _api;
  final ExpensesLocalStore _local;
  final Future<void> Function()? _syncNow;

  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Expense page requires limit 1..250 and non-negative offset');
    }
    try {
      final response = await _api.get(
        '/api/v1/companies/$companyId/expenses?limit=$limit&offset=$offset',
      );
      final items = response['items'];
      if (items is List) {
        for (final item in items.whereType<Map<String, dynamic>>()) {
          await _local.cacheRemote(item, companyId);
        }
      }
    } catch (_) {
      // The local ledger remains available while offline or during API outages.
    }
    return _local.list(companyId, limit: limit, offset: offset);
  }

  Future<Map<String, dynamic>> create(
    String companyId, {
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) async {
    final created = await _local.create(
      companyId: companyId,
      category: category,
      description: description,
      amountMinor: amountMinor,
      paymentMethod: paymentMethod,
      branchId: branchId,
      idempotencyKey: idempotencyKey,
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync());
    return created;
  }
}
