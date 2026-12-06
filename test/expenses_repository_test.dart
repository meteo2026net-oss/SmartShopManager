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
  Future<List<Map<String, dynamic>>> list(String companyId) async =>
      rows.values.where((row) => row['company_id'] == companyId).toList();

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
