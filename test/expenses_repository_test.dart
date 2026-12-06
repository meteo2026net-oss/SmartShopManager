// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/expenses/expenses_repository.dart';

void main() {
  test('ExpensesRepository reads expense records', () async {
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
    final repository = ExpensesRepository(api);

    final rows = await repository.list('company-1');

    expect(rows, hasLength(1));
    expect(rows.single['amount_minor'], 125000);
    api.close();
  });

  test('ExpensesRepository sends optional branch and payment fields', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/expenses');
      expect(request.headers['idempotency-key'], 'expense-create-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['category'], 'Utilities');
      expect(body['amount_minor'], 4500);
      expect(body['payment_method'], 'cash');
      expect(body['branch_id'], 'branch-1');
      return http.Response(jsonEncode({'id': 'expense-2'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = ExpensesRepository(api);

    final result = await repository.create(
      'company-1',
      category: 'Utilities',
      description: 'Electricity',
      amountMinor: 4500,
      paymentMethod: 'cash',
      branchId: 'branch-1',
      idempotencyKey: 'expense-create-123',
    );

    expect(result['id'], 'expense-2');
    api.close();
  });
}
