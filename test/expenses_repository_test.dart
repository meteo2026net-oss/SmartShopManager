// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/database/local_expenses_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/expenses/expenses_repository.dart';

class _MemoryExpensesStore implements ExpensesLocalStore {
  final rows = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? lastCreated;

  @override
  Future<Map<String, dynamic>> create({
    required String companyId,
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) async {
    lastCreated = {
      'id': 'local-expense-1',
      'company_id': companyId,
      'branch_id': branchId,
      'category': category,
      'description': description,
      'amount_minor': amountMinor,
      'payment_method': paymentMethod,
      'sync_state': 'pending',
    };
    rows['local-expense-1'] = lastCreated!;
    return lastCreated!;
  }

  @override
  Future<List<Map<String, dynamic>>> list(String companyId, {int limit = 500, int offset = 0}) async =>
      rows.values.where((row) => row['company_id'] == companyId).skip(offset).take(limit).toList();

  @override
  Future<void> cacheRemote(Map<String, dynamic> expense, String companyId) async {
    final id = expense['id'] as String?;
    if (id == null) return;
    rows.putIfAbsent(id, () => {
      ...expense,
      'company_id': companyId,
      'sync_state': 'synced',
    });
  }
}

void main() {
  test('ExpensesRepository caches server expenses in the local ledger', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/companies/company-1/expenses');
      expect(request.url.queryParameters, {'limit': '250', 'offset': '0'});
      return http.Response(
        jsonEncode([
          {
            'id': 'expense-1',
            'category': 'Rent',
            'description': 'Monthly shop rent',
            'amount_minor': 125000,
            'payment_method': 'bank_transfer',
          }
        ]),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final local = _MemoryExpensesStore();
    final repository = ExpensesRepository(api, local: local);

    final rows = await repository.list('company-1');

    expect(rows, hasLength(1));
    expect(rows.single['amount_minor'], 125000);
    expect(rows.single['sync_state'], 'synced');
    api.close();
  });


  test('ExpensesRepository requests validated pages', () async {
    final mock = MockClient((request) async {
      expect(request.url.queryParameters, {'limit': '25', 'offset': '50'});
      return http.Response(jsonEncode([
        {
          'id': 'expense-page-51',
          'category': 'Rent',
          'description': 'Paged expense',
          'amount_minor': 9000,
          'payment_method': 'cash',
        }
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final local = _MemoryExpensesStore();
    final repository = ExpensesRepository(api, local: local);

    final rows = await repository.list('company-1', limit: 25, offset: 50);

    expect(rows, hasLength(1));
    expect(rows.single['id'], 'expense-page-51');
    await expectLater(
      repository.list('company-1', limit: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.list('company-1', limit: 251),
      throwsArgumentError,
    );
    await expectLater(
      repository.list('company-1', offset: -1),
      throwsArgumentError,
    );
    api.close();
  });

  test('ExpensesRepository shifts later server pages by pending local expenses', () async {
    final local = _MemoryExpensesStore();
    await local.create(
      companyId: 'company-1',
      category: 'Utilities',
      description: 'Offline expense',
      amountMinor: 1200,
      paymentMethod: 'cash',
    );
    final mock = MockClient((request) async {
      expect(request.url.queryParameters, {'limit': '25', 'offset': '49'});
      return http.Response(jsonEncode([
        {
          'id': 'expense-page-50',
          'category': 'Rent',
          'description': 'Next server row',
          'amount_minor': 9000,
          'payment_method': 'cash',
        }
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = ExpensesRepository(api, local: local);

    final rows = await repository.list('company-1', limit: 25, offset: 50);

    expect(rows.single['id'], 'expense-page-50');
    api.close();
  });

  test('ExpensesRepository reserves page slots for pending rows before remote rows', () async {
    final local = _MemoryExpensesStore();
    local.rows['pending-a'] = {
      'id': 'pending-a',
      'company_id': 'company-1',
      'category': 'Offline',
      'description': 'First pending expense',
      'amount_minor': 100,
      'payment_method': 'cash',
      'sync_state': 'pending',
      'created_at': '2026-12-07T12:00:00Z',
    };
    local.rows['pending-b'] = {
      'id': 'pending-b',
      'company_id': 'company-1',
      'category': 'Offline',
      'description': 'Second pending expense',
      'amount_minor': 200,
      'payment_method': 'cash',
      'sync_state': 'pending',
      'created_at': '2026-12-07T11:00:00Z',
    };
    final mock = MockClient((request) async {
      expect(request.url.queryParameters, {'limit': '1', 'offset': '0'});
      return http.Response(jsonEncode([
        {
          'id': 'remote-a',
          'category': 'Rent',
          'description': 'First remote expense',
          'amount_minor': 9000,
          'payment_method': 'cash',
          'created_at': '2026-12-06T10:00:00Z',
        }
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = ExpensesRepository(api, local: local);

    final rows = await repository.list('company-1', limit: 3, offset: 0);

    expect(rows.map((row) => row['id']), [
      'pending-a',
      'pending-b',
      'remote-a',
    ]);
    api.close();
  });

  test('ExpensesRepository starts remote pagination after pending prefix', () async {
    final local = _MemoryExpensesStore();
    local.rows['pending-a'] = {
      'id': 'pending-a',
      'company_id': 'company-1',
      'category': 'Offline',
      'description': 'First pending expense',
      'amount_minor': 100,
      'payment_method': 'cash',
      'sync_state': 'pending',
      'created_at': '2026-12-07T12:00:00Z',
    };
    local.rows['pending-b'] = {
      'id': 'pending-b',
      'company_id': 'company-1',
      'category': 'Offline',
      'description': 'Second pending expense',
      'amount_minor': 200,
      'payment_method': 'cash',
      'sync_state': 'pending',
      'created_at': '2026-12-07T11:00:00Z',
    };
    final mock = MockClient((request) async {
      expect(request.url.queryParameters, {'limit': '3', 'offset': '0'});
      return http.Response(jsonEncode([
        {
          'id': 'remote-a',
          'category': 'Rent',
          'description': 'First remote expense',
          'amount_minor': 9000,
          'payment_method': 'cash',
        },
        {
          'id': 'remote-b',
          'category': 'Rent',
          'description': 'Second remote expense',
          'amount_minor': 9100,
          'payment_method': 'cash',
        },
        {
          'id': 'remote-c',
          'category': 'Rent',
          'description': 'Third remote expense',
          'amount_minor': 9200,
          'payment_method': 'cash',
        },
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = ExpensesRepository(api, local: local);

    final rows = await repository.list('company-1', limit: 3, offset: 2);

    expect(rows.map((row) => row['id']), ['remote-a', 'remote-b', 'remote-c']);
    api.close();
  });

  test('ExpensesRepository creates locally without requiring network access', () async {
    final mock = MockClient((request) async {
      fail('Local expense creation must not require an immediate network request');
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final local = _MemoryExpensesStore();
    final repository = ExpensesRepository(api, local: local);

    final result = await repository.create(
      'company-1',
      category: 'Utilities',
      description: 'Electricity',
      amountMinor: 4500,
      paymentMethod: 'cash',
      branchId: 'branch-1',
      idempotencyKey: 'expense-create-123',
    );

    expect(result['id'], 'local-expense-1');
    expect(result['sync_state'], 'pending');
    expect(local.lastCreated?['branch_id'], 'branch-1');
    expect(local.lastCreated?['amount_minor'], 4500);
    api.close();
  });
}
