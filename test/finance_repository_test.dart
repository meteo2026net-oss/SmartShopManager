import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/finance/finance_repository.dart';

void main() {
  test('FinanceRepository caches cash accounts and serves them offline', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/cash/accounts');
      return http.Response(
        jsonEncode({
          'items': [
            {'id': 'cash-account-1', 'name': 'Main till'},
          ],
        }),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    String? savedKey;
    Object? savedPayload;
    final repository = FinanceRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        expect(companyId, 'company-1');
        savedKey = key;
        savedPayload = payload;
      },
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );

    final live = await repository.accounts('company-1');
    expect(live.single['id'], 'cash-account-1');
    expect(savedPayload, isA<List<Map<String, dynamic>>>());
    api.close();

    final offlineApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => throw Exception('offline')),
    );
    final offlineRepository = FinanceRepository(
      offlineApi,
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );
    final cached = await offlineRepository.accounts('company-1');
    expect(cached.single['name'], 'Main till');
    offlineApi.close();
  });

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

  test('FinanceRepository sends an idempotency key when creating cash accounts', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/cash/accounts');
      expect(request.headers['idempotency-key'], 'account-create-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['branch_id'], 'branch-1');
      expect(body['opening_balance_minor'], 5000);
      return http.Response(
        jsonEncode({'id': 'account-1', 'name': 'Main till'}),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = FinanceRepository(api);

    final result = await repository.createAccount(
      'company-1',
      branchId: 'branch-1',
      name: 'Main till',
      accountType: 'cash',
      currencyCode: 'GBP',
      openingBalanceMinor: 5000,
      idempotencyKey: 'account-create-123',
    );

    expect(result['id'], 'account-1');
    api.close();
  });
  test('FinanceRepository returns live accounts when cache storage fails', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({'items': [{'id': 'account-live', 'name': 'Live till'}]}),
        200,
      ),),
    );
    final repository = FinanceRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        throw StateError('local database unavailable');
      },
    );

    final accounts = await repository.accounts('company-1');

    expect(accounts.single['id'], 'account-live');
    api.close();
  });

  test('FinanceRepository serves cached cash transactions while offline', () async {
    String? cacheKey;
    Object? cachePayload;
    final liveApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({'items': [{'id': 'tx-1', 'amount_minor': 2400}]}),
        200,
      ),),
    );
    final liveRepository = FinanceRepository(
      liveApi,
      cacheWriter: (companyId, key, payload) async {
        cacheKey = key;
        cachePayload = payload;
      },
    );

    final live = await liveRepository.transactions('company-1');
    expect(live.single['id'], 'tx-1');
    liveApi.close();

    final offlineApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => throw Exception('offline')),
    );
    final offlineRepository = FinanceRepository(
      offlineApi,
      cacheReader: (key) async => key == cacheKey ? cachePayload : null,
    );

    final cached = await offlineRepository.transactions('company-1');

    expect(cached.single['amount_minor'], 2400);
    offlineApi.close();
  });

  test('FinanceRepository isolates cached account snapshots by company', () async {
    final saved = <String, Object>{};
    final liveApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        final companyId = request.url.path.split('/')[4];
        return http.Response(
          jsonEncode({'items': [{'id': 'account-$companyId', 'name': companyId}]}),
          200,
        );
      }),
    );
    final liveRepository = FinanceRepository(
      liveApi,
      cacheWriter: (companyId, key, payload) async {
        saved[key] = payload;
      },
    );

    await liveRepository.accounts('company-a');
    await liveRepository.accounts('company-b');
    expect(saved, hasLength(2));
    liveApi.close();

    final offlineApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => throw Exception('offline')),
    );
    final offlineRepository = FinanceRepository(
      offlineApi,
      cacheReader: (key) async => saved[key],
    );

    final companyA = await offlineRepository.accounts('company-a');
    final companyB = await offlineRepository.accounts('company-b');

    expect(companyA.single['id'], 'account-company-a');
    expect(companyB.single['id'], 'account-company-b');
    offlineApi.close();
  });




  test('FinanceRepository sends cash history filters and isolates filtered cache', () async {
    String? storedKey;
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        expect(request.url.path, '/api/v1/companies/company-1/cash/transactions');
        expect(request.url.queryParameters['account_id'], 'account-7');
        expect(request.url.queryParameters['direction'], 'out');
        expect(request.url.queryParameters['limit'], '25');
        expect(request.url.queryParameters['offset'], '50');
        return http.Response(
          jsonEncode({'items': [{'id': 'filtered-tx', 'direction': 'out'}]}),
          200,
        );
      }),
    );
    final repository = FinanceRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        storedKey = key;
        expect(key, contains('direction=out'));
        expect(key, contains('account_id=account-7'));
      },
    );

    final rows = await repository.transactions(
      'company-1',
      accountId: 'account-7',
      direction: 'out',
      limit: 25,
      offset: 50,
    );

    expect(rows.single['id'], 'filtered-tx');
    expect(storedKey, isNotNull);
    api.close();
  });

  test(
    'FinanceRepository loads ledger accounts and posts bank reconciliation',
    () async {
      var requestCount = 0;
      final api = ApiClient(
        baseUrl: 'https://api.example.test',
        client: MockClient((request) async {
          requestCount++;
          if (request.method == 'GET') {
            expect(
              request.url.path,
              '/api/v1/companies/company-1/accounting/accounts',
            );
            return http.Response(
              jsonEncode({
                'items': [
                  {'id': 'ledger-1', 'code': 'SYS-SALES'},
                ],
              }),
              200,
            );
          }
          expect(request.method, 'POST');
          expect(
            request.url.path,
            '/api/v1/companies/company-1/cash/transactions/tx-1/reconcile',
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['target_account_id'], 'ledger-1');
          expect(body['reason'], 'Classify receipt');
          return http.Response(
            jsonEncode({
              'transaction_id': 'tx-1',
              'journal_entry_id': 'journal-1',
              'amount_minor': 1200,
            }),
            201,
          );
        }),
      );
      final repository = FinanceRepository(api);
      final accounts = await repository.ledgerAccounts('company-1');
      expect(accounts.single['code'], 'SYS-SALES');
      final result = await repository.reconcileTransaction(
        'company-1',
        transactionId: 'tx-1',
        targetAccountId: 'ledger-1',
        reason: '  Classify receipt  ',
      );
      expect(result['journal_entry_id'], 'journal-1');
      expect(requestCount, 2);
      api.close();
    },
  );
}
