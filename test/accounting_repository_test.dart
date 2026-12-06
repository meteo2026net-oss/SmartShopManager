import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/accounting/accounting_repository.dart';

void main() {
  test('AccountingRepository posts balanced journal payloads', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/accounting/journal');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['entry_number'], 'JE-100');
      expect(body['lines'], hasLength(2));
      return http.Response(
        jsonEncode({
          'id': 'entry-1',
          'entry_number': 'JE-100',
          'status': 'posted',
          'total_debit_minor': 2500,
          'total_credit_minor': 2500,
        }),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = AccountingRepository(api);

    final result = await repository.postJournalEntry(
      'company-1',
      entryNumber: 'JE-100',
      description: 'Cash sale',
      lines: [
        {'account_id': 'cash-id', 'debit_minor': 2500, 'credit_minor': 0},
        {'account_id': 'sales-id', 'debit_minor': 0, 'credit_minor': 2500},
      ],
    );

    expect(result['status'], 'posted');
    expect(result['total_debit_minor'], result['total_credit_minor']);
    api.close();
  });

  test('AccountingRepository reads trial balance totals', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/accounting/trial-balance',
      );
      return http.Response(
        jsonEncode({
          'accounts': [],
          'total_debit_minor': 5000,
          'total_credit_minor': 5000,
          'is_balanced': true,
        }),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = AccountingRepository(api);

    final result = await repository.trialBalance('company-1');

    expect(result['is_balanced'], isTrue);
    expect(result['total_debit_minor'], result['total_credit_minor']);
    api.close();
  });
}
