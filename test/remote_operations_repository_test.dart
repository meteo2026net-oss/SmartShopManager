// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/database/sync_outbox_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/commerce/remote_operations_repository.dart';

void main() {
  test('RemoteOperationsRepository requests paginated sales history', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/sales',
      );
      expect(request.url.queryParameters, {'limit': '25', 'offset': '50'});
      return http.Response(
        '[{"id":"sale-51","invoice_number":"INV-51"}]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final repository = RemoteOperationsRepository(
      ApiClient(baseUrl: 'https://example.test', client: client),
    );

    final rows = await repository.sales('company-1', limit: 25, offset: 50);

    expect(rows.single['id'], 'sale-51');
  });

  test('RemoteOperationsRepository validates sales pagination bounds', () async {
    final repository = RemoteOperationsRepository(
      ApiClient(
        baseUrl: 'https://example.test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
    );

    await expectLater(
      repository.sales('company-1', limit: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.sales('company-1', limit: 251),
      throwsArgumentError,
    );
    await expectLater(
      repository.sales('company-1', offset: -1),
      throwsArgumentError,
    );
  });

  test('RemoteOperationsRepository requests paginated purchase history', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/purchases',
      );
      expect(request.url.queryParameters, {'limit': '30', 'offset': '60'});
      return http.Response(
        '[{"id":"purchase-61","order_number":"PO-61"}]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final repository = RemoteOperationsRepository(
      ApiClient(baseUrl: 'https://example.test', client: client),
    );

    final rows = await repository.purchases('company-1', limit: 30, offset: 60);

    expect(rows.single['id'], 'purchase-61');
  });

  test('RemoteOperationsRepository validates purchase pagination bounds', () async {
    final repository = RemoteOperationsRepository(
      ApiClient(
        baseUrl: 'https://example.test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
    );

    await expectLater(
      repository.purchases('company-1', limit: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.purchases('company-1', limit: 251),
      throwsArgumentError,
    );
    await expectLater(
      repository.purchases('company-1', offset: -1),
      throwsArgumentError,
    );
  });

  test('RemoteOperationsRepository queues sales returns for offline sync', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async { syncCalls += 1; },
    );
    final operationId = await repository.queueSalesReturn(
      'company-1',
      'invoice-9',
      returnNumber: 'RET-9',
      reason: 'Unopened item',
      refundMethod: 'cash',
      invoiceLineId: 'line-9',
      quantity: 1,
    );
    expect(outbox.calls, 1);
    expect(outbox.companyId, 'company-1');
    expect(outbox.entityType, 'sale_return');
    expect(outbox.entityId, operationId);
    expect(outbox.operation, 'create');
    expect(outbox.idempotencyKey, operationId);
    expect(outbox.payload, {
      'invoiceId': 'invoice-9',
      'returnNumber': 'RET-9',
      'reason': 'Unopened item',
      'refundMethod': 'cash',
      'lines': [
        {'invoiceLineId': 'line-9', 'quantity': 1},
      ],
    });
    expect(syncCalls, 1);
    api.close();
  });

  test('RemoteOperationsRepository collects a partial invoice payment', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/sales/invoice-1/payments',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['amount_minor'], 3500);
      expect(body['method'], 'bank_transfer');
      expect(body['reference'], 'BANK-REF-9');
      return http.Response(
        jsonEncode({
          'invoice_id': 'invoice-1',
          'paid_minor': 8500,
          'outstanding_minor': 1500,
          'status': 'partial',
        }),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);

    final result = await repository.addPayment(
      'company-1',
      'invoice-1',
      amountMinor: 3500,
      method: 'bank_transfer',
      reference: 'BANK-REF-9',
    );

    expect(result['outstanding_minor'], 1500);
    expect(result['status'], 'partial');
    api.close();
  });

  test('RemoteOperationsRepository creates a branch-scoped warehouse', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/warehouses');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['branch_id'], 'branch-2');
      expect(body['name'], 'Overflow store');
      expect(body['code'], 'OVERFLOW');
      return http.Response(jsonEncode({'id': 'warehouse-2'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.createWarehouse(
      'company-1',
      branchId: 'branch-2',
      name: 'Overflow store',
      code: 'OVERFLOW',
    );
    expect(result['id'], 'warehouse-2');
    api.close();
  });

  test('RemoteOperationsRepository queues stock adjustments for offline sync', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async { syncCalls += 1; },
    );
    final operationId = await repository.queueStockAdjustment(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      productId: 'product-1',
      quantityDelta: -2,
      reason: 'Damaged goods',
    );
    expect(outbox.entityType, 'stock_adjustment');
    expect(outbox.entityId, operationId);
    expect(outbox.idempotencyKey, operationId);
    expect(outbox.payload, {
      'branchId': 'branch-1',
      'warehouseId': 'warehouse-1',
      'productId': 'product-1',
      'quantityDelta': -2,
      'reason': 'Damaged goods',
    });
    expect(syncCalls, 1);
    api.close();
  });

  test('RemoteOperationsRepository creates a company branch', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/branches');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['name'], 'North branch');
      expect(body['code'], 'NORTH');
      expect(body['address'], 'Main street');
      return http.Response(jsonEncode({'id': 'branch-2'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.createBranch(
      'company-1',
      name: 'North branch',
      code: 'NORTH',
      address: 'Main street',
    );
    expect(result['id'], 'branch-2');
    api.close();
  });

  test('RemoteOperationsRepository sends signed stock adjustment', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/stock/adjustments');
      expect(request.headers['idempotency-key'], 'adjustment-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['quantity_delta'], -2);
      expect(body['reason'], 'Damaged goods');
      return http.Response(jsonEncode({'balance': 5}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.adjustStock(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      productId: 'product-1',
      quantityDelta: -2,
      reason: 'Damaged goods',
      idempotencyKey: 'adjustment-123',
    );
    expect(result['balance'], 5);
    api.close();
  });

  test('RemoteOperationsRepository generates an idempotency key for stock adjustments', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/stock/adjustments');
      expect(request.headers['idempotency-key'], isNotEmpty);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['quantity_delta'], 3);
      expect(body['reason'], 'Count correction');
      return http.Response(jsonEncode({'balance': 8}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.adjustStock(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      productId: 'product-1',
      quantityDelta: 3,
      reason: 'Count correction',
    );
    expect(result['balance'], 8);
    api.close();
  });

  test('commerce writes generate idempotency keys when callers omit them', () async {
    final paths = <String>[];
    final mock = MockClient((request) async {
      paths.add(request.url.path);
      expect(request.headers['idempotency-key'], isNotEmpty);
      return http.Response(jsonEncode({'id': 'created'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);

    await repository.createSale(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      invoiceNumber: 'INV-IDEMPOTENT',
      productId: 'product-1',
      quantity: 1,
      unitPriceMinor: 1000,
      initialPaymentMinor: 0,
      paymentMethod: 'cash',
    );
    await repository.createPurchase(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      orderNumber: 'PO-IDEMPOTENT',
      supplierName: 'Supplier',
      productId: 'product-1',
      quantity: 1,
      unitCostMinor: 500,
    );
    await repository.receivePurchase(
      'company-1',
      'order-1',
      orderLineId: 'line-1',
      quantity: 1,
    );
    await repository.addPayment(
      'company-1',
      'invoice-1',
      amountMinor: 500,
      method: 'cash',
    );

    expect(paths, [
      '/api/v1/companies/company-1/sales',
      '/api/v1/companies/company-1/purchases',
      '/api/v1/companies/company-1/purchases/order-1/receipts',
      '/api/v1/companies/company-1/sales/invoice-1/payments',
    ]);
    api.close();
  });

  test('RemoteOperationsRepository sends atomic warehouse transfer request', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/stock/transfers');
      expect(request.headers['idempotency-key'], 'transfer-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['source_warehouse_id'], 'warehouse-1');
      expect(body['destination_warehouse_id'], 'warehouse-2');
      expect(body['quantity'], 4);
      return http.Response(jsonEncode({'quantity': 4}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.transferStock(
      'company-1',
      branchId: 'branch-1',
      sourceWarehouseId: 'warehouse-1',
      destinationWarehouseId: 'warehouse-2',
      productId: 'product-1',
      quantity: 4,
      idempotencyKey: 'transfer-123',
    );
    expect(result['quantity'], 4);
    api.close();
  });


  test('RemoteOperationsRepository loads inventory movement history', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/stock/movements',
      );
      expect(request.url.queryParameters['limit'], '100');
      return http.Response(
        jsonEncode([
          {
            'id': 'movement-1',
            'movement_type': 'transfer_out',
            'quantity_delta': -3,
          }
        ]),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    String? cachedCompanyId;
    String? cachedKey;
    Object? cachedPayload;
    final repository = RemoteOperationsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        cachedCompanyId = companyId;
        cachedKey = key;
        cachedPayload = payload;
      },
      cacheReader: (key) async => cachedKey == key ? cachedPayload : null,
    );
    final rows = await repository.stockMovements('company-1');
    expect(rows.single['movement_type'], 'transfer_out');
    expect(cachedCompanyId, 'company-1');
    expect(cachedKey, contains('company-1|/api/v1/companies/company-1/stock/movements'));
    expect(cachedPayload, isA<List<Map<String, dynamic>>>());
    api.close();
  });


  test('RemoteOperationsRepository falls back to the company cache when offline', () async {
    final mock = MockClient((request) async {
      throw Exception('network unavailable');
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final cachedRows = [
      {'id': 'movement-cached', 'movement_type': 'sale', 'quantity_delta': -2},
    ];
    final repository = RemoteOperationsRepository(
      api,
      cacheReader: (key) async {
        expect(key, contains('company-1|/api/v1/companies/company-1/stock/movements'));
        return cachedRows;
      },
    );

    final rows = await repository.stockMovements('company-1');

    expect(rows, hasLength(1));
    expect(rows.single['id'], 'movement-cached');
    expect(rows.single['quantity_delta'], -2);
    api.close();
  });


  test('RemoteOperationsRepository sends idempotent purchase receipt requests', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/purchases/order-1/receipts',
      );
      expect(request.headers['idempotency-key'], 'receipt-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['lines'], [
        {'order_line_id': 'line-1', 'quantity': 2}
      ]);
      return http.Response(jsonEncode({'received_now': 2}), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.receivePurchase(
      'company-1',
      'order-1',
      orderLineId: 'line-1',
      quantity: 2,
      idempotencyKey: 'receipt-123',
    );
    expect(result['received_now'], 2);
    api.close();
  });


  test('RemoteOperationsRepository creates an idempotent purchase order', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/purchases');
      expect(request.headers['idempotency-key'], 'purchase-create-123');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['order_number'], 'PO-100');
      expect(body['lines'], [
        {'product_id': 'product-1', 'quantity': 5, 'unit_cost_minor': 400}
      ]);
      return http.Response(jsonEncode({'id': 'order-1'}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);
    final result = await repository.createPurchase(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      orderNumber: 'PO-100',
      supplierName: 'Supplier',
      productId: 'product-1',
      quantity: 5,
      unitCostMinor: 400,
      idempotencyKey: 'purchase-create-123',
    );
    expect(result['id'], 'order-1');
    api.close();
  });

  test('RemoteOperationsRepository queues invoice payments with a stable key', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async {
        syncCalls += 1;
      },
    );

    final operationId = await repository.queuePayment(
      'company-1',
      'invoice-1',
      amountMinor: 2750,
      method: 'bank_transfer',
      reference: 'REF-22',
    );
    await Future<void>.delayed(Duration.zero);

    expect(outbox.calls, 1);
    expect(outbox.companyId, 'company-1');
    expect(outbox.entityType, 'sale_payment');
    expect(outbox.entityId, operationId);
    expect(outbox.operation, 'create');
    expect(outbox.idempotencyKey, operationId);
    expect(outbox.payload, {
      'invoiceId': 'invoice-1',
      'amountMinor': 2750,
      'method': 'bank_transfer',
      'reference': 'REF-22',
    });
    expect(syncCalls, 1);
    expect(await repository.pendingPaymentTotals('company-1'), {'invoice-1': 2750});
    api.close();
  });

  test('RemoteOperationsRepository rejects invalid offline payments', () async {
    final outbox = _RecordingOutbox();
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    final repository = RemoteOperationsRepository(api, outbox: outbox);

    expect(
      () => repository.queuePayment(
        'company-1',
        'invoice-1',
        amountMinor: 0,
        method: 'cash',
      ),
      throwsArgumentError,
    );
    expect(outbox.calls, 0);
    api.close();
  });
  test('RemoteOperationsRepository queues purchase receipts with stable keys', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async { syncCalls += 1; },
    );

    final operationId = await repository.queuePurchaseReceipt(
      'company-1',
      'purchase-7',
      orderLineId: 'line-3',
      quantity: 2,
      reference: 'DELIVERY-7',
    );

    expect(outbox.calls, 1);
    expect(outbox.companyId, 'company-1');
    expect(outbox.entityType, 'purchase_receipt');
    expect(outbox.entityId, operationId);
    expect(outbox.operation, 'create');
    expect(outbox.idempotencyKey, operationId);
    expect(outbox.payload, {
      'purchaseOrderId': 'purchase-7',
      'reference': 'DELIVERY-7',
      'lines': [
        {'orderLineId': 'line-3', 'quantity': 2},
      ],
    });
    expect(syncCalls, 1);
    api.close();
  });


  test('RemoteOperationsRepository queues purchase order with stable IDs', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async { syncCalls += 1; },
    );

    final orderId = await repository.queuePurchaseOrder(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      orderNumber: 'PO-LOCAL-8',
      supplierName: 'Supplier One',
      productId: 'product-4',
      quantity: 3,
      unitCostMinor: 450,
    );

    expect(outbox.calls, 1);
    expect(outbox.companyId, 'company-1');
    expect(outbox.entityType, 'purchase_order_create');
    expect(outbox.entityId, orderId);
    expect(outbox.operation, 'create');
    expect(outbox.idempotencyKey, orderId);
    expect(outbox.payload, {
      'id': orderId,
      'branchId': 'branch-1',
      'warehouseId': 'warehouse-1',
      'orderNumber': 'PO-LOCAL-8',
      'supplierName': 'Supplier One',
      'lines': [
        {
          'id': (outbox.payload!['lines'] as List).first['id'],
          'productId': 'product-4',
          'quantity': 3,
          'unitCostMinor': 450,
        },
      ],
    });
    expect(syncCalls, 1);
    api.close();
  });


  test('RemoteOperationsRepository queues sales with stable invoice and line IDs', () async {
    final outbox = _RecordingOutbox();
    var syncCalls = 0;
    final api = ApiClient(baseUrl: 'https://api.example.test');
    final repository = RemoteOperationsRepository(
      api,
      outbox: outbox,
      syncNow: () async { syncCalls += 1; },
    );

    final saleId = await repository.queueSale(
      'company-1',
      branchId: 'branch-1',
      warehouseId: 'warehouse-1',
      invoiceNumber: 'INV-OFFLINE-9',
      productId: 'product-8',
      quantity: 2,
      unitPriceMinor: 1200,
      initialPaymentMinor: 500,
      paymentMethod: 'cash',
    );

    expect(outbox.calls, 1);
    expect(outbox.companyId, 'company-1');
    expect(outbox.entityType, 'sale');
    expect(outbox.entityId, saleId);
    expect(outbox.idempotencyKey, saleId);
    expect(outbox.payload?['id'], saleId);
    expect(outbox.payload?['invoiceNumber'], 'INV-OFFLINE-9');
    expect(outbox.payload?['initialPaymentMinor'], 500);
    expect(outbox.payload?['paymentMethod'], 'cash');
    final lines = outbox.payload?['lines'] as List;
    expect(lines, hasLength(1));
    expect(lines.single['id'], isNotEmpty);
    expect(lines.single['productId'], 'product-8');
    expect(lines.single['quantity'], 2);
    expect(lines.single['unitPriceMinor'], 1200);
    expect(syncCalls, 1);
    api.close();
  });


  test('RemoteOperationsRepository rejects invalid stock transfers before network calls', () async {
    var requests = 0;
    final mock = MockClient((request) async {
      requests += 1;
      return http.Response(jsonEncode({'quantity': 1}), 201);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteOperationsRepository(api);

    expect(
      () => repository.transferStock(
        'company-1',
        branchId: 'branch-1',
        sourceWarehouseId: 'warehouse-1',
        destinationWarehouseId: 'warehouse-1',
        productId: 'product-1',
        quantity: 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => repository.transferStock(
        'company-1',
        branchId: 'branch-1',
        sourceWarehouseId: 'warehouse-1',
        destinationWarehouseId: 'warehouse-2',
        productId: 'product-1',
        quantity: 0,
      ),
      throwsArgumentError,
    );
    expect(requests, 0);
    api.close();
  });

  test('RemoteOperationsRepository returns live branches when cache storage fails', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({'items': [{'id': 'branch-live', 'name': 'Live branch'}]}),
        200,
      )),
    );
    final repository = RemoteOperationsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        throw StateError('local database unavailable');
      },
    );

    final branches = await repository.branches('company-1');

    expect(branches.single['id'], 'branch-live');
    api.close();
  });



  test('RemoteOperationsRepository requests stock movement pages and validates bounds', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.queryParameters['limit'], '40');
      expect(request.url.queryParameters['offset'], '80');
      expect(request.url.queryParameters['warehouse_id'], 'warehouse-7');
      expect(request.url.queryParameters['product_id'], 'product-9');
      return http.Response(jsonEncode([
        {'id': 'movement-page-1', 'movement_type': 'receipt'},
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    String? savedCacheKey;
    final repository = RemoteOperationsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        expect(companyId, 'company-1');
        savedCacheKey = key;
      },
    );
    final rows = await repository.stockMovements(
      'company-1',
      warehouseId: 'warehouse-7',
      productId: 'product-9',
      limit: 40,
      offset: 80,
    );
    expect(rows.single['id'], 'movement-page-1');
    expect(savedCacheKey, contains('warehouse_id=warehouse-7'));
    expect(savedCacheKey, contains('product_id=product-9'));
    expect(savedCacheKey, contains('limit=40'));
    expect(savedCacheKey, contains('offset=80'));
    await expectLater(
      repository.stockMovements('company-1', limit: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.stockMovements('company-1', offset: -1),
      throwsArgumentError,
    );
    api.close();
  });

}

class _RecordingOutbox implements SyncOutboxRepository {
  int calls = 0;
  String? companyId;
  String? entityType;
  String? entityId;
  String? operation;
  String? idempotencyKey;
  Map<String, dynamic>? payload;

  @override
  Future<String> enqueue({
    required String companyId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    String? idempotencyKey,
  }) async {
    calls += 1;
    this.companyId = companyId;
    this.entityType = entityType;
    this.entityId = entityId;
    this.operation = operation;
    this.idempotencyKey = idempotencyKey;
    this.payload = payload;
    return 'outbox-row-1';
  }

  @override
  Future<Map<String, int>> pendingPaymentTotals(String companyId) async {
    if (companyId != this.companyId || payload == null) return {};
    return {
      payload!['invoiceId'] as String: payload!['amountMinor'] as int,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
