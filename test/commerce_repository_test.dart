import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/commerce/commerce_repository.dart';

void main() {
  test('createSale forwards a stable idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/sales');
      expect(request.headers['idempotency-key'], 'sale-create-001');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['invoice_number'], 'INV-001');
      expect(body['lines'], [
        {'product_id': 'product-1', 'quantity': 2, 'unit_price_minor': 500},
      ]);
      return http.Response(jsonEncode({'id': 'sale-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = CommerceRepository(api);
    final result = await repository.createSale(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      invoiceNumber: 'INV-001',
      lines: [
        {'product_id': 'product-1', 'quantity': 2, 'unit_price_minor': 500},
      ],
      idempotencyKey: 'sale-create-001',
    );
    expect(result['id'], 'sale-1');
    api.close();
  });

  test('addPayment forwards a stable idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/sales/sale-1/payments');
      expect(request.headers['idempotency-key'], 'payment-001');
      expect(jsonDecode(request.body)['amount_minor'], 250);
      return http.Response(jsonEncode({'paid_minor': 250}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = CommerceRepository(api);
    final result = await repository.addPayment(
      'company-1',
      'sale-1',
      amountMinor: 250,
      method: 'cash',
      idempotencyKey: 'payment-001',
    );
    expect(result['paid_minor'], 250);
    api.close();
  });

  test('createPurchase forwards a stable idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/purchases');
      expect(request.headers['idempotency-key'], 'purchase-001');
      expect(jsonDecode(request.body)['order_number'], 'PO-001');
      return http.Response(jsonEncode({'id': 'purchase-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = CommerceRepository(api);
    final result = await repository.createPurchase(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      orderNumber: 'PO-001',
      supplierName: 'Supplier',
      lines: [
        {'product_id': 'product-1', 'quantity': 3, 'unit_cost_minor': 100},
      ],
      idempotencyKey: 'purchase-001',
    );
    expect(result['id'], 'purchase-1');
    api.close();
  });

  test('createExpense forwards a stable idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/expenses');
      expect(request.headers['idempotency-key'], 'expense-001');
      expect(jsonDecode(request.body)['amount_minor'], 1200);
      return http.Response(jsonEncode({'id': 'expense-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = CommerceRepository(api);
    final result = await repository.createExpense(
      'company-1',
      category: 'rent',
      description: 'Monthly rent',
      amountMinor: 1200,
      paymentMethod: 'bank_transfer',
      idempotencyKey: 'expense-001',
    );
    expect(result['id'], 'expense-1');
    api.close();
  });
}
