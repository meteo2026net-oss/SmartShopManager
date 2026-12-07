// ignore_for_file: require_trailing_commas

import 'dart:async';
import 'dart:convert';

import 'package:smart_shop_manager/core/database/app_database.dart';
import 'package:sqflite/sqflite.dart';

import 'package:uuid/uuid.dart';
import 'package:smart_shop_manager/core/database/sync_outbox_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class RemoteOperationsRepository {
  RemoteOperationsRepository(
    this._api, {
    SyncOutboxRepository? outbox,
    Future<void> Function()? syncNow,
    Future<void> Function(String companyId, String key, Object payload)? cacheWriter,
    Future<Object?> Function(String key)? cacheReader,
  })  : _outbox = outbox ?? SyncOutboxRepository(),
        _syncNow = syncNow,
        _cacheWriter = cacheWriter,
        _cacheReader = cacheReader;

  final ApiClient _api;
  final SyncOutboxRepository _outbox;
  final Future<void> Function()? _syncNow;
  final Future<void> Function(String companyId, String key, Object payload)? _cacheWriter;
  final Future<Object?> Function(String key)? _cacheReader;
  static const _uuid = Uuid();

  Future<List<Map<String, dynamic>>> branches(String companyId) => _cachedList(companyId, '/api/v1/companies/$companyId/branches');

  Future<List<Map<String, dynamic>>> warehouses(
    String companyId, String branchId,
  ) => _cachedList(companyId, '/api/v1/companies/$companyId/warehouses?branch_id=$branchId');

  Future<List<Map<String, dynamic>>> products(String companyId) => _cachedList(companyId, '/api/v1/companies/$companyId/products');

  Future<List<Map<String, dynamic>>> allWarehouses(String companyId) => _cachedList(companyId, '/api/v1/companies/$companyId/warehouses');



  Future<Map<String, dynamic>> createBranch(
    String companyId, {
    required String name,
    required String code,
    String? address,
  }) => _api.post('/api/v1/companies/$companyId/branches', body: {
        'name': name,
        'code': code,
        if (address != null) 'address': address,
      });

  Future<Map<String, dynamic>> createWarehouse(
    String companyId, {
    required String branchId,
    required String name,
    required String code,
  }) => _api.post('/api/v1/companies/$companyId/warehouses', body: {
        'branch_id': branchId,
        'name': name,
        'code': code,
      });

  Future<List<Map<String, dynamic>>> stock(String companyId) => _cachedList(companyId, '/api/v1/companies/$companyId/stock');


  Future<Map<String, dynamic>> adjustStock(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String productId,
    required int quantityDelta,
    required String reason,
    String? idempotencyKey,
  }) => _api.post('/api/v1/companies/$companyId/stock/adjustments',
      idempotencyKey: idempotencyKey ?? _uuid.v4(), body: {
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'product_id': productId,
        'quantity_delta': quantityDelta,
        'reason': reason,
      });

  /// Persists inventory adjustments locally and retries them with the same
  /// server idempotency key when connectivity returns.
  Future<String> queueStockAdjustment(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String productId,
    required int quantityDelta,
    required String reason,
  }) async {
    if (companyId.trim().isEmpty || branchId.trim().isEmpty ||
        warehouseId.trim().isEmpty || productId.trim().isEmpty ||
        quantityDelta == 0 || reason.trim().length < 3) {
      throw ArgumentError('A valid product, warehouse, non-zero quantity, and reason are required');
    }
    final operationId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'stock_adjustment',
      entityId: operationId,
      operation: 'create',
      idempotencyKey: operationId,
      payload: {
        'branchId': branchId,
        'warehouseId': warehouseId,
        'productId': productId,
        'quantityDelta': quantityDelta,
        'reason': reason.trim(),
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return operationId;
  }

  Future<Map<String, dynamic>> transferStock(
    String companyId, {
    required String branchId,
    required String sourceWarehouseId,
    required String destinationWarehouseId,
    required String productId,
    required int quantity,
    String? idempotencyKey,
  }) {
    if (companyId.trim().isEmpty ||
        branchId.trim().isEmpty ||
        sourceWarehouseId.trim().isEmpty ||
        destinationWarehouseId.trim().isEmpty ||
        productId.trim().isEmpty ||
        sourceWarehouseId == destinationWarehouseId ||
        quantity <= 0) {
      throw ArgumentError(
        'A valid company, branch, product, distinct warehouses, and positive quantity are required',
      );
    }
    return _api.post('/api/v1/companies/$companyId/stock/transfers',
        idempotencyKey: idempotencyKey ?? _uuid.v4(), body: {
          'branch_id': branchId,
          'source_warehouse_id': sourceWarehouseId,
          'destination_warehouse_id': destinationWarehouseId,
          'product_id': productId,
          'quantity': quantity,
        });
  }


  Future<List<Map<String, dynamic>>> stockMovements(
    String companyId, {
    String? warehouseId,
    String? productId,
    int limit = 100,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Stock movement page requires limit 1..250 and non-negative offset');
    }
    final query = <String>['limit=$limit', 'offset=$offset'];
    if (warehouseId != null) query.add('warehouse_id=$warehouseId');
    if (productId != null) query.add('product_id=$productId');
    return _cachedList(companyId, '/api/v1/companies/$companyId/stock/movements?${query.join('&')}');
  }

  Future<List<Map<String, dynamic>>> sales(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Sales page requires limit 1..250 and non-negative offset');
    }
    return _cachedList(
      companyId,
      '/api/v1/companies/$companyId/sales?limit=$limit&offset=$offset',
    );
  }

  Future<Map<String, dynamic>> salesDetail(
    String companyId, String invoiceId,
  ) => _cachedMap(companyId, '/api/v1/companies/$companyId/sales/$invoiceId');

  /// Persists a return locally before network delivery. The stable operation
  /// UUID is reused as the server idempotency key on every retry.
  Future<String> queueSalesReturn(
    String companyId,
    String invoiceId, {
    required String returnNumber,
    required String reason,
    required String refundMethod,
    required String invoiceLineId,
    required int quantity,
  }) async {
    if (companyId.trim().isEmpty || invoiceId.trim().isEmpty ||
        returnNumber.trim().isEmpty || reason.trim().length < 3 ||
        quantity <= 0) {
      throw ArgumentError('A valid invoice, return number, reason, and quantity are required');
    }
    final operationId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'sale_return',
      entityId: operationId,
      operation: 'create',
      idempotencyKey: operationId,
      payload: {
        'invoiceId': invoiceId,
        'returnNumber': returnNumber,
        'reason': reason.trim(),
        'refundMethod': refundMethod,
        'lines': [
          {'invoiceLineId': invoiceLineId, 'quantity': quantity},
        ],
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return operationId;
  }

  Future<List<Map<String, dynamic>>> purchases(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Purchases page requires limit 1..250 and non-negative offset');
    }
    return _cachedList(
      companyId,
      '/api/v1/companies/$companyId/purchases?limit=$limit&offset=$offset',
    );
  }

  Future<Map<String, dynamic>> purchaseDetail(
    String companyId, String orderId,
  ) => _cachedMap(companyId, '/api/v1/companies/$companyId/purchases/$orderId');


  /// Persists a payment locally before attempting network delivery.
  /// The same UUID is retained as the server idempotency key for every retry.
  Future<String> queuePayment(
    String companyId,
    String invoiceId, {
    required int amountMinor,
    required String method,
    String? reference,
  }) async {
    if (amountMinor <= 0 || invoiceId.trim().isEmpty) {
      throw ArgumentError('Invoice and positive payment amount are required');
    }
    final operationId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'sale_payment',
      entityId: operationId,
      operation: 'create',
      idempotencyKey: operationId,
      payload: {
        'invoiceId': invoiceId,
        'amountMinor': amountMinor,
        'method': method,
        if (reference != null && reference.trim().isNotEmpty)
          'reference': reference.trim(),
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return operationId;
  }

  Future<Map<String, int>> pendingPaymentTotals(String companyId) =>
      _outbox.pendingPaymentTotals(companyId);

  Future<Map<String, dynamic>> addPayment(
    String companyId,
    String invoiceId, {
    required int amountMinor,
    required String method,
    String? reference,
    String? idempotencyKey,
  }) => _api.post(
        '/api/v1/companies/$companyId/sales/$invoiceId/payments',
        idempotencyKey: idempotencyKey ?? _uuid.v4(),
        body: {
          'amount_minor': amountMinor,
          'method': method,
          if (reference != null) 'reference': reference,
        },
      );

  /// Saves a sale locally first and retries it with stable sale/line IDs.
  Future<String> queueSale(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String invoiceNumber,
    required String productId,
    required int quantity,
    required int unitPriceMinor,
    required int initialPaymentMinor,
    required String paymentMethod,
    int discountMinor = 0,
  }) async {
    final total = quantity * unitPriceMinor - discountMinor;
    if (companyId.trim().isEmpty || branchId.trim().isEmpty ||
        warehouseId.trim().isEmpty || invoiceNumber.trim().isEmpty ||
        productId.trim().isEmpty || quantity <= 0 || unitPriceMinor < 0 ||
        discountMinor < 0 || total < 0 || initialPaymentMinor < 0 ||
        initialPaymentMinor > total ||
        !const {'cash', 'card', 'bank_transfer', 'other'}.contains(paymentMethod)) {
      throw ArgumentError('A valid sale, quantity, price, discount, and payment are required');
    }
    final saleId = _uuid.v4();
    final lineId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'sale',
      entityId: saleId,
      operation: 'create',
      idempotencyKey: saleId,
      payload: {
        'id': saleId,
        'branchId': branchId,
        'warehouseId': warehouseId,
        'invoiceNumber': invoiceNumber,
        'discountMinor': discountMinor,
        'initialPaymentMinor': initialPaymentMinor,
        'paymentMethod': paymentMethod,
        'lines': [
          {
            'id': lineId,
            'productId': productId,
            'quantity': quantity,
            'unitPriceMinor': unitPriceMinor,
          },
        ],
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return saleId;
  }

  Future<Map<String, dynamic>> createSale(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String invoiceNumber,
    required String productId,
    required int quantity,
    required int unitPriceMinor,
    required int initialPaymentMinor,
    required String paymentMethod,
    String? idempotencyKey,
  }) => _api.post('/api/v1/companies/$companyId/sales',
      idempotencyKey: idempotencyKey ?? _uuid.v4(), body: {
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'invoice_number': invoiceNumber,
        'lines': [
          {
            'product_id': productId,
            'quantity': quantity,
            'unit_price_minor': unitPriceMinor,
          }
        ],
        'initial_payment_minor': initialPaymentMinor,
        'payment_method': paymentMethod,
      });

  /// Queues purchase orders with stable order and line IDs. A later receipt
  /// can safely reference these IDs after the ordered outbox operation syncs.
  Future<String> queuePurchaseOrder(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String orderNumber,
    required String supplierName,
    required String productId,
    required int quantity,
    required int unitCostMinor,
  }) async {
    if (companyId.trim().isEmpty || branchId.trim().isEmpty ||
        warehouseId.trim().isEmpty || orderNumber.trim().isEmpty ||
        supplierName.trim().length < 2 || productId.trim().isEmpty ||
        quantity <= 0 || unitCostMinor < 0) {
      throw ArgumentError('A valid supplier, product, warehouse, quantity, and cost are required');
    }
    final orderId = _uuid.v4();
    final lineId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'purchase_order_create',
      entityId: orderId,
      operation: 'create',
      idempotencyKey: orderId,
      payload: {
        'id': orderId,
        'branchId': branchId,
        'warehouseId': warehouseId,
        'orderNumber': orderNumber,
        'supplierName': supplierName.trim(),
        'lines': [
          {
            'id': lineId,
            'productId': productId,
            'quantity': quantity,
            'unitCostMinor': unitCostMinor,
          },
        ],
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return orderId;
  }

  Future<Map<String, dynamic>> createPurchase(
    String companyId, {
    required String branchId,
    required String warehouseId,
    required String orderNumber,
    required String supplierName,
    required String productId,
    required int quantity,
    required int unitCostMinor,
    String? idempotencyKey,
  }) => _api.post('/api/v1/companies/$companyId/purchases',
      idempotencyKey: idempotencyKey ?? _uuid.v4(), body: {
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'order_number': orderNumber,
        'supplier_name': supplierName,
        'lines': [
          {
            'product_id': productId,
            'quantity': quantity,
            'unit_cost_minor': unitCostMinor,
          }
        ],
      });

  /// Persists a goods receipt before network delivery so receiving can be
  /// recorded during an outage without losing the server idempotency key.
  Future<String> queuePurchaseReceipt(
    String companyId,
    String orderId, {
    required String orderLineId,
    required int quantity,
    String? reference,
  }) async {
    if (companyId.trim().isEmpty || orderId.trim().isEmpty ||
        orderLineId.trim().isEmpty || quantity <= 0) {
      throw ArgumentError('A valid purchase order, line, and positive quantity are required');
    }
    final operationId = _uuid.v4();
    await _outbox.enqueue(
      companyId: companyId,
      entityType: 'purchase_receipt',
      entityId: operationId,
      operation: 'create',
      idempotencyKey: operationId,
      payload: {
        'purchaseOrderId': orderId,
        'reference': reference,
        'lines': [
          {'orderLineId': orderLineId, 'quantity': quantity},
        ],
      },
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync().catchError((Object _) {}));
    return operationId;
  }

  Future<Map<String, dynamic>> receivePurchase(
    String companyId,
    String orderId, {
    required String orderLineId,
    required int quantity,
    String? idempotencyKey,
  }) => _api.post(
        '/api/v1/companies/$companyId/purchases/$orderId/receipts',
        idempotencyKey: idempotencyKey ?? _uuid.v4(),
        body: {
          'lines': [
            {'order_line_id': orderLineId, 'quantity': quantity}
          ],
        },
      );

  /// Refreshes a company-scoped snapshot from the API; on network failure,
  /// returns the last successful snapshot for offline read-only access.
  Future<List<Map<String, dynamic>>> _cachedList(String companyId, String path) async {
    final key = '$companyId|$path';
    try {
      final result = _list(await _api.get(path));
      try {
        await _storeCache(companyId, key, result);
      } catch (_) {
        // A local cache failure must not hide a successful API response.
      }
      return result;
    } catch (_) {
      final cached = await _readCache(key);
      if (cached is! List) rethrow;
      return cached.whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item)).toList(growable: false);
    }
  }

  Future<Map<String, dynamic>> _cachedMap(String companyId, String path) async {
    final key = '$companyId|$path';
    try {
      final result = await _api.get(path);
      try {
        await _storeCache(companyId, key, result);
      } catch (_) {
        // A local cache failure must not hide a successful API response.
      }
      return result;
    } catch (_) {
      final cached = await _readCache(key);
      if (cached is Map) return Map<String, dynamic>.from(cached);
      rethrow;
    }
  }

  Future<void> _storeCache(String companyId, String key, Object payload) async {
    final writer = _cacheWriter;
    if (writer != null) {
      await writer(companyId, key, payload);
      return;
    }
    final db = await AppDatabase.instance.database;
    await db.insert('api_response_cache', {
      'cache_key': key,
      'company_id': companyId,
      'payload_json': jsonEncode(payload),
      'fetched_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Object?> _readCache(String key) async {
    final reader = _cacheReader;
    if (reader != null) return reader(key);
    final db = await AppDatabase.instance.database;
    final rows = await db.query('api_response_cache',
      columns: ['payload_json'], where: 'cache_key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['payload_json']! as String) as Object;
  }

  List<Map<String, dynamic>> _list(Map<String, dynamic> response) {
    final value = response['items'];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
