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

  test('AccountingRepository sends journal reversal reason and entry number', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/accounting/journal/entry-9/reverse',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['reversal_entry_number'], 'JE-REV-10');
      expect(body['reason'], 'Correcting duplicate posting');
      return http.Response(
        jsonEncode({
          'id': 'entry-10',
          'entry_number': 'JE-REV-10',
          'reversal_of_id': 'entry-9',
          'status': 'posted',
          'total_debit_minor': 800,
          'total_credit_minor': 800,
        }),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = AccountingRepository(api);

    final result = await repository.reverseJournalEntry(
      'company-1',
      entryId: 'entry-9',
      reversalEntryNumber: ' JE-REV-10 ',
      reason: ' Correcting duplicate posting ',
    );

    expect(result['reversal_of_id'], 'entry-9');
    expect(result['total_debit_minor'], result['total_credit_minor']);
    api.close();
  });

  test('AccountingRepository loads journal entry lines and totals', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/accounting/journal/entry-12',
      );
      return http.Response(
        jsonEncode({
          'id': 'entry-12',
          'entry_number': 'JE-12',
          'description': 'Cash sale',
          'total_debit_minor': 1500,
          'total_credit_minor': 1500,
          'lines': [
            {
              'account_code': '1000',
              'account_name': 'Cash',
              'debit_minor': 1500,
              'credit_minor': 0,
            },
            {
              'account_code': '4000',
              'account_name': 'Sales',
              'debit_minor': 0,
              'credit_minor': 1500,
            },
          ],
        }),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = AccountingRepository(api);
    final result = await repository.journalEntryDetails('company-1', 'entry-12');
    expect(result['entry_number'], 'JE-12');
    expect(result['lines'], hasLength(2));
    expect(result['lines'][0]['account_code'], '1000');
    expect(result['total_debit_minor'], result['total_credit_minor']);
    api.close();
  });


  test('AccountingRepository closes period and lists closed periods', () async {
    var count = 0;
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        count++;
        if (request.method == 'POST') {
          expect(request.url.path, '/api/v1/companies/company-1/accounting/periods/close');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['starts_on'], '2026-12-01');
          expect(body['ends_on'], '2026-12-07');
          expect(body['reason'], 'Month end');
          return http.Response(jsonEncode({'id': 'period-1', 'status': 'closed'}), 201);
        }
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/companies/company-1/accounting/periods');
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'period-1', 'status': 'closed'},
            ],
          }),
          200,
        );
      }),
    );
    final repository = AccountingRepository(api);
    final closed = await repository.closeAccountingPeriod(
      'company-1',
      startsOn: '2026-12-01',
      endsOn: '2026-12-07',
      reason: ' Month end ',
    );
    expect(closed['status'], 'closed');
    final periods = await repository.accountingPeriods('company-1');
    expect(periods.single['id'], 'period-1');
    expect(count, 2);
    api.close();
  });

}
