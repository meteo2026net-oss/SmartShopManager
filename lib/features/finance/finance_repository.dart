import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:uuid/uuid.dart';

/// Central cash accounts and transaction history. All amounts are minor units.
class FinanceRepository {
  FinanceRepository(this._api);

  static const _uuid = Uuid();

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> accounts(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/cash/accounts');
    return _items(response);
  }

  Future<Map<String, dynamic>> createAccount(
    String companyId, {
    required String branchId,
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
    String? idempotencyKey,
  }) {
    return _api.post('/api/v1/companies/$companyId/cash/accounts',
      idempotencyKey: idempotencyKey ?? _uuid.v4(), body: {
      'branch_id': branchId,
      'name': name,
      'account_type': accountType,
      'currency_code': currencyCode,
      'opening_balance_minor': openingBalanceMinor,
    },);
  }

  Future<List<Map<String, dynamic>>> transactions(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/cash/transactions');
    return _items(response);
  }

  Future<Map<String, dynamic>> recordTransaction(
    String companyId, {
    required String accountId,
    required String direction,
    required String category,
    required int amountMinor,
    required String currencyCode,
    String? reference,
    String? notes,
    String? idempotencyKey,
  }) {
    return _api.post('/api/v1/companies/$companyId/cash/transactions',
      idempotencyKey: idempotencyKey, body: {
      'account_id': accountId,
      'direction': direction,
      'category': category,
      'amount_minor': amountMinor,
      'currency_code': currencyCode,
      'reference': reference,
      'notes': notes,
    },);
  }

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
