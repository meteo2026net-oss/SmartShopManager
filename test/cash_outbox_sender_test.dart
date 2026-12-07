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
  String operation = 'create',
}) => SyncOutboxEntry(
  id: 'local-op-1',
  companyId: 'company-1',
  entityType: entityType,
  entityId: 'entity-1',
  operation: operation,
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

  test(
    'stock transfer create sender preserves cross-branch payload and key',
    () async {
      final mock = MockClient((request) async {
        expect(
          request.url.path,
          '/api/v1/companies/company-1/stock/transfers/lifecycle',
        );
        expect(request.headers['idempotency-key'], 'stable-key-1');
        expect(jsonDecode(request.body), {
          'id': 'transfer-1',
          'source_branch_id': 'branch-a',
          'destination_branch_id': 'branch-b',
          'source_warehouse_id': 'warehouse-a',
          'destination_warehouse_id': 'warehouse-b',
          'notes': 'Replenishment',
          'lines': [
            {'product_id': 'product-1', 'quantity': 5},
          ],
        });
        return http.Response(
          jsonEncode({'id': 'transfer-1', 'status': 'pending_approval'}),
          201,
        );
      });
      final api = ApiClient(
        baseUrl: 'https://api.example.test',
        client: mock,
      );
      final result = await CashOutboxSender(api)(
        entry(
          entityType: 'stock_transfer',
          payload: {
            'id': 'transfer-1',
            'sourceBranchId': 'branch-a',
            'destinationBranchId': 'branch-b',
            'sourceWarehouseId': 'warehouse-a',
            'destinationWarehouseId': 'warehouse-b',
            'notes': 'Replenishment',
            'lines': [
              {'productId': 'product-1', 'quantity': 5},
            ],
          },
        ),
      );
      expect(result['status'], 'pending_approval');
      api.close();
    },
  );

  test(
    'stock transfer status and partial receipt events map to lifecycle endpoints',
    () async {
      var calls = 0;
      final mock = MockClient((request) async {
        calls++;
        expect(request.headers['idempotency-key'], 'stable-key-1');
        if (calls == 1) {
          expect(
            request.url.path,
            '/api/v1/companies/company-1/stock/transfers/lifecycle/transfer-1/status',
          );
          expect(jsonDecode(request.body), {
            'status': 'approved',
            'note': 'Approved',
          });
          return http.Response(jsonEncode({'status': 'approved'}), 200);
        }
        expect(
          request.url.path,
          '/api/v1/companies/company-1/stock/transfers/lifecycle/transfer-1/receive',
        );
        expect(jsonDecode(request.body), {
          'note': 'Partial delivery',
          'lines': [
            {'product_id': 'product-1', 'quantity': 2},
          ],
        });
        return http.Response(
          jsonEncode({'status': 'partially_received'}),
          200,
        );
      });
      final api = ApiClient(
        baseUrl: 'https://api.example.test',
        client: mock,
      );
      final sender = CashOutboxSender(api);
      await sender(
        entry(
          entityType: 'stock_transfer',
          operation: 'status',
          payload: {
            'transferId': 'transfer-1',
            'status': 'approved',
            'note': 'Approved',
          },
        ),
      );
      final received = await sender(
        entry(
          entityType: 'stock_transfer',
          operation: 'receive',
          payload: {
            'transferId': 'transfer-1',
            'note': 'Partial delivery',
            'lines': [
              {'productId': 'product-1', 'quantity': 2},
            ],
          },
        ),
      );
      expect(received['status'], 'partially_received');
      expect(calls, 2);
      api.close();
    },
  );

  test('stock adjustment sender maps signed quantity and stable key', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/stock/adjustments');
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'branch_id': 'branch-1',
        'warehouse_id': 'warehouse-1',
        'product_id': 'product-1',
        'quantity_delta': -2,
        'reason': 'Damaged goods',
      });
      return http.Response(jsonEncode({'balance': 3}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final result = await CashOutboxSender(api)(
      entry(
        entityType: 'stock_adjustment',
        payload: {
          'branchId': 'branch-1',
          'warehouseId': 'warehouse-1',
          'productId': 'product-1',
          'quantityDelta': -2,
          'reason': 'Damaged goods',
        },
      ),
    );
    expect(result['balance'], 3);
    api.close();
  });

  test('sales return sender forwards stable key and maps return lines', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/sales/invoice-1/returns',
      );
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'return_number': 'RET-1',
        'reason': 'Unopened item',
        'refund_method': 'cash',
        'lines': [
          {'invoice_line_id': 'line-1', 'quantity': 2},
        ],
      });
      return http.Response(
        jsonEncode({'id': 'return-1', 'refunded_minor': 2400}),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final result = await CashOutboxSender(api)(
      entry(
        entityType: 'sale_return',
        payload: {
          'invoiceId': 'invoice-1',
          'returnNumber': 'RET-1',
          'reason': 'Unopened item',
          'refundMethod': 'cash',
          'lines': [
            {'invoiceLineId': 'line-1', 'quantity': 2},
          ],
        },
      ),
    );
    expect(result['refunded_minor'], 2400);
    api.close();
  });

  test('sale sender rejects zero or negative quantities before network request', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        fail('Invalid local quantity must be rejected before HTTP');
      }),
    );
    final sender = CashOutboxSender(api);

    for (final quantity in [0, -1]) {
      expect(
        () => sender(
          entry(
            entityType: 'sale',
            payload: {
              'id': 'sale-invalid',
              'branchId': 'branch-1',
              'warehouseId': 'warehouse-1',
              'invoiceNumber': 'INV-INVALID',
              'discountMinor': 0,
              'initialPaymentMinor': 0,
              'paymentMethod': 'cash',
              'lines': [
                {
                  'id': 'line-1',
                  'productId': 'product-1',
                  'quantity': quantity,
                  'unitPriceMinor': 100,
                },
              ],
            },
          ),
        ),
        throwsFormatException,
      );
    }
    api.close();
  });

  test('required string fields are normalized before sending', () async {
    final mock = MockClient((request) async {
      expect(
        request.url.path,
        '/api/v1/companies/company-1/sales/invoice-1/payments',
      );
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {
        'amount_minor': 2500,
        'method': 'bank_transfer',
        'reference': 'BANK-REF-1',
      });
      return http.Response(jsonEncode({'invoice_id': 'invoice-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final result = await CashOutboxSender(api)(
      entry(
        entityType: 'sale_payment',
        payload: {
          'invoiceId': ' invoice-1 ',
          'amountMinor': 2500,
          'method': ' bank_transfer ',
          'reference': 'BANK-REF-1',
        },
      ),
    );
    expect(result['invoice_id'], 'invoice-1');
    api.close();
  });

  test('required string fields containing only whitespace are rejected', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        fail('Invalid local payload must be rejected before HTTP');
      }),
    );
    expect(
      () => CashOutboxSender(api)(
        entry(
          entityType: 'sale_payment',
          payload: {
            'invoiceId': '   ',
            'amountMinor': 100,
            'method': 'cash',
          },
        ),
      ),
      throwsFormatException,
    );
    api.close();
  });

  test('unsupported local entities fail explicitly instead of false sync', () async {
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final sender = CashOutboxSender(api);
    expect(
      () => sender(entry(entityType: 'stock_transfer', operation: 'delete', payload: {'transferId': 't1'})),
      throwsUnsupportedError,
    );
    api.close();
  },);
}


  test('product archive sender forwards update and idempotency key', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/products/local-product-1',
      );
      expect(request.headers['idempotency-key'], 'stable-key-1');
      expect(jsonDecode(request.body), {'is_active': false});
      return http.Response(
        jsonEncode({'id': 'local-product-1', 'is_active': false}),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final sender = CashOutboxSender(api);
    final result = await sender(
      entry(
        entityType: 'product',
        operation: 'update',
        payload: {'id': 'local-product-1', 'isActive': false},
      ),
    );
    expect(result['is_active'], false);
    api.close();
  });
