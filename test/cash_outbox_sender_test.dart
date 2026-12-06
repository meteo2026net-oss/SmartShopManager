import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:smart_shop_manager/core/database/cash_outbox_sender.dart';
import 'package:smart_shop_manager/core/database/sync_outbox_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

SyncOutboxEntry entry({
  required String entityType,
  required Map<String, dynamic> payload,
}) => SyncOutboxEntry(
  id: 'local-op-1',
  companyId: 'company-1',
  entityType: entityType,
  entityId: 'entity-1',
  operation: 'create',
  payload: payload,
  idempotencyKey: 'stable-key-1',
  attemptCount: 0,
  state: 'sending',
  createdAt: DateTime.utc(2026),
);

void main() {

  test('invoice payment sender forwards stable key and payment details', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/sales/invoice-1/payments',
      );
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'amount_minor': 3500,
        'method': 'bank_transfer',
        'reference': 'BANK-REF-9',
      });
      return http.Response(
        jsonEncode({'invoice_id': 'invoice-1', 'outstanding_minor': 1500}),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'sale_payment',
        payload: {
          'invoiceId': 'invoice-1',
          'amountMinor': 3500,
          'method': 'bank_transfer',
          'reference': 'BANK-REF-9',
        },
      ),
    );
    expect(result['outstanding_minor'], 1500);
    api.close();
  });

  test('sale sender maps full invoice and preserves client IDs', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/sales');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'id': 'local-sale-1',
        'branch_id': 'branch-1',
        'warehouse_id': 'warehouse-1',
        'invoice_number': 'INV-LOCAL-1',
        'discount_minor': 100,
        'initial_payment_minor': 500,
        'payment_method': 'cash',
        'lines': [
          {
            'id': 'local-sale-line-1',
            'product_id': 'local-product-1',
            'quantity': 2,
            'unit_price_minor': 600,
          },
        ],
      });
      return http.Response(jsonEncode({'id': 'local-sale-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'sale',
        payload: {
          'id': 'local-sale-1',
          'branchId': 'branch-1',
          'warehouseId': 'warehouse-1',
          'invoiceNumber': 'INV-LOCAL-1',
          'discountMinor': 100,
          'initialPaymentMinor': 500,
          'paymentMethod': 'cash',
          'lines': [
            {
              'id': 'local-sale-line-1',
              'productId': 'local-product-1',
              'quantity': 2,
              'unitPriceMinor': 600,
            },
          ],
        },
      ),
    );
    expect(result['id'], 'local-sale-1');
    api.close();
  });

  test('cash account sender maps local payload and forwards idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/cash/accounts');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(
        jsonDecode(request.body),
        {
          'id': 'local-account-1',
          'branch_id': 'branch-1',
          'name': 'Main till',
          'account_type': 'cash',
          'currency_code': 'GBP',
          'opening_balance_minor': 0,
        },
      );
      return http.Response(jsonEncode({'id': 'remote-account-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'cash_account',
      payload: {
        'id': 'local-account-1',
        'branchId': 'branch-1',
        'name': 'Main till',
        'accountType': 'cash',
        'currencyCode': 'GBP',
        'openingBalanceMinor': 0,
        },
      ),
    );
    expect(result['id'], 'remote-account-1');
    api.close();
  },);

  test('product sender preserves local ID and forwards idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/products');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'id': 'local-product-1',
        'sku': 'SKU-1',
        'name': 'Sample item',
        'barcode': '123456',
        'unit_price_minor': 1200,
        'cost_price_minor': 700,
      });
      return http.Response(jsonEncode({'id': 'local-product-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'product',
        payload: {
          'id': 'local-product-1',
          'sku': 'SKU-1',
          'name': 'Sample item',
          'barcode': '123456',
          'unitPriceMinor': 1200,
          'costPriceMinor': 700,
        },
      ),
    );
    expect(result['id'], 'local-product-1');
    api.close();
  });

  test('cash transaction sender maps transaction and forwards stable key', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/companies/company-1/cash/transactions');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(
        jsonDecode(request.body),
        {
          'id': 'local-tx-1',
          'account_id': 'account-1',
          'direction': 'in',
          'category': 'Sale',
          'amount_minor': 1250,
          'currency_code': 'GBP',
          'reference': 'INV-1',
          'notes': null,
        },
      );
      return http.Response(jsonEncode({'id': 'remote-tx-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'cash_transaction',
      payload: {
        'id': 'local-tx-1',
        'accountId': 'account-1',
        'direction': 'in',
        'category': 'Sale',
        'amountMinor': 1250,
        'currencyCode': 'GBP',
        'reference': 'INV-1',
        'notes': null,
        },
      ),
    );
    expect(result['id'], 'remote-tx-1');
    api.close();
  },);

  test('purchase receipt sender preserves order-line IDs and idempotency', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/purchases/purchase-1/receipts',
      );
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'reference': 'delivery-note-9',
        'lines': [
          {'order_line_id': 'purchase-line-1', 'quantity': 2},
        ],
      });
      return http.Response(
        jsonEncode({'order_id': 'purchase-1', 'status': 'partially_received'}),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'purchase_receipt',
        payload: {
          'purchaseOrderId': 'purchase-1',
          'reference': 'delivery-note-9',
          'lines': [
            {'orderLineId': 'purchase-line-1', 'quantity': 2},
          ],
        },
      ),
    );
    expect(result['status'], 'partially_received');
    api.close();
  });

  test('purchase order sender preserves local order and line IDs', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/purchases');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'id': 'local-purchase-1',
        'branch_id': 'branch-1',
        'warehouse_id': 'warehouse-1',
        'order_number': 'PO-LOCAL-1',
        'supplier_name': 'Supplier One',
        'lines': [
          {
            'id': 'local-purchase-line-1',
            'product_id': 'local-product-1',
            'quantity': 3,
            'unit_cost_minor': 450,
          },
        ],
      });
      return http.Response(jsonEncode({'id': 'local-purchase-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'purchase_order_create',
        payload: {
          'id': 'local-purchase-1',
          'branchId': 'branch-1',
          'warehouseId': 'warehouse-1',
          'orderNumber': 'PO-LOCAL-1',
          'supplierName': 'Supplier One',
          'lines': [
            {
              'id': 'local-purchase-line-1',
              'productId': 'local-product-1',
              'quantity': 3,
              'unitCostMinor': 450,
            },
          ],
        },
      ),
    );
    expect(result['id'], 'local-purchase-1');
    api.close();
  });

  test('expense sender preserves local ID and idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/expenses');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'id': 'local-expense-1',
        'branch_id': 'branch-1',
        'category': 'rent',
        'description': 'Monthly shop rent',
        'amount_minor': 85000,
        'payment_method': 'bank_transfer',
      });
      return http.Response(
        jsonEncode({'id': 'local-expense-1', 'amount_minor': 85000}),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'expense',
        payload: {
          'id': 'local-expense-1',
          'branchId': 'branch-1',
          'category': 'rent',
          'description': 'Monthly shop rent',
          'amountMinor': 85000,
          'paymentMethod': 'bank_transfer',
        },
      ),
    );
    expect(result['id'], 'local-expense-1');
    api.close();
  });

  test('unsupported local entities fail explicitly instead of false sync', () async {
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final sender = CashOutboxSender(api);
    expect(
      () => sender(entry(entityType: 'stock_transfer', payload: {'transferId': 't1'})),
      throwsUnsupportedError,
    );
    api.close();
  },);
}
