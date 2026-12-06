import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/finance/finance_repository.dart';

void main() {
  test('FinanceRepository forwards idempotency key for cash transactions', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/cash/transactions');
      expect(request.headers['idempotency-key'], 'cash-tx-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['account_id'], 'cash-1');
      expect(body['direction'], 'in');
      expect(body['amount_minor'], 1250);
      return http.Response(
        jsonEncode({
          'id': 'transaction-1',
          'account_id': 'cash-1',
          'direction': 'in',
          'amount_minor': 1250,
          'balance_minor': 3250,
        }),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = FinanceRepository(api);

    final result = await repository.recordTransaction(
      'company-1',
      accountId: 'cash-1',
      direction: 'in',
      category: 'sale',
      amountMinor: 1250,
      currencyCode: 'GBP',
      idempotencyKey: 'cash-tx-123',
    );

    expect(result['balance_minor'], 3250);
    api.close();
  });
}
