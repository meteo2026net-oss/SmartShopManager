import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../features/purchases/purchase_order_policy.dart';
import 'app_database.dart';

class PurchaseOrderLineDraft {
  const PurchaseOrderLineDraft({
    this.id,
    required this.productId,
    required this.quantity,
    required this.unitCostMinor,
  });

  final String? id;
  final String productId;
  final int quantity;
  final int unitCostMinor;
}

/// Local-first purchase orders. Goods enter stock only when physically received.
class PurchaseOrdersRepository {
  PurchaseOrdersRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<void> createPurchaseOrder({
    required String id,
    required String companyId,
    required String branchId,
    required String warehouseId,
    required String supplierId,
    required String orderNumber,
    required String currencyCode,
    required List<PurchaseOrderLineDraft> lines,
    String? notes,
    String? createdBy,
  }) async {
    if ([id, companyId, branchId, warehouseId, supplierId, orderNumber]
            .any((value) => value.trim().isEmpty) ||
        currencyCode.trim().length != 3 ||
        lines.isEmpty) {
      throw ArgumentError('Order identity, currency, and at least one line are required.');
    }
    final productIds = lines.map((line) => line.productId).toSet();
    if (productIds.length != lines.length ||
        lines.any(
          (line) =>
              line.productId.trim().isEmpty ||
              line.quantity <= 0 ||
              line.unitCostMinor < 0,
        )) {
      throw ArgumentError('Order lines must have unique products, positive quantities, and non-negative costs.');
    }

    final subtotalMinor = lines.fold<int>(
      0,
      (sum, line) => sum + line.quantity * line.unitCostMinor,
    );
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final validContext = await txn.rawQuery(
        'SELECT w.id FROM warehouses w '
        'JOIN branches b ON b.id = w.branch_id '
        'JOIN suppliers s ON s.id = ? AND s.company_id = w.company_id AND s.is_active = 1 '
        'WHERE w.id = ? AND w.company_id = ? AND w.branch_id = ? AND b.is_active = 1',
        [supplierId, warehouseId, companyId, branchId],
      );
      if (validContext.isEmpty) {
        throw StateError('Supplier, branch, and warehouse must belong to the same active company.');
      }
      final supplierRows = await txn.query(
        'suppliers',
        columns: ['name'],
        where: 'id = ? AND company_id = ? AND is_active = 1',
        whereArgs: [supplierId, companyId],
        limit: 1,
      );
      if (supplierRows.isEmpty) {
        throw StateError('Supplier name is unavailable for purchase synchronization.');
      }
      final supplierName = supplierRows.first['name'] as String;
      final persistedLines = <Map<String, dynamic>>[];

      for (final line in lines) {
        final product = await txn.query(
          'products',
          columns: ['id'],
          where: 'id = ? AND company_id = ? AND is_active = 1',
          whereArgs: [line.productId, companyId],
          limit: 1,
        );
        if (product.isEmpty) {
          throw StateError('Product does not belong to this active company: ${line.productId}');
        }
      }

      await txn.insert('purchase_orders', {
        'id': id.trim(),
        'company_id': companyId,
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'supplier_id': supplierId,
        'order_number': orderNumber.trim(),
        'status': 'ordered',
        'currency_code': currencyCode.trim().toUpperCase(),
        'subtotal_minor': subtotalMinor,
        'notes': _clean(notes),
        'created_at': now,
        'created_by': _clean(createdBy),
      });

      for (final line in lines) {
        final lineId = line.id?.trim().isNotEmpty == true ? line.id!.trim() : _uuid.v4();
        await txn.insert('purchase_order_lines', {
          'id': lineId,
          'purchase_order_id': id.trim(),
          'product_id': line.productId.trim(),
          'quantity_ordered': line.quantity,
          'quantity_received': 0,
          'unit_cost_minor': line.unitCostMinor,
        });
        persistedLines.add({
          'id': lineId,
          'productId': line.productId.trim(),
          'quantity': line.quantity,
          'unitCostMinor': line.unitCostMinor,
        });
      }

      await _recordEvent(
        txn,
        orderId: id.trim(),
        nextStatus: 'ordered',
        note: 'Purchase order created',
        createdBy: createdBy,
        now: now,
      );
      await _enqueue(
        txn,
        companyId,
        id.trim(),
        'create',
        now,
        payload: {
          'id': id.trim(),
          'branchId': branchId,
          'warehouseId': warehouseId,
          'orderNumber': orderNumber.trim(),
          'supplierName': supplierName,
          'lines': persistedLines,
        },
      );
    });
  }

  Future<String> receivePurchaseOrder({
    required String companyId,
    required String purchaseOrderId,
    required Map<String, int> receivedNowByProduct,
    String? note,
    String? receivedBy,
  }) async {
    if (companyId.trim().isEmpty ||
        purchaseOrderId.trim().isEmpty ||
        receivedNowByProduct.isEmpty ||
        receivedNowByProduct.values.any((quantity) => quantity <= 0)) {
      throw ArgumentError('Company, order, and positive received quantities are required.');
    }

    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    late String resultingStatus;
    await db.transaction((txn) async {
      final orders = await txn.query(
        'purchase_orders',
        where: 'id = ? AND company_id = ?',
        whereArgs: [purchaseOrderId, companyId],
        limit: 1,
      );
      if (orders.isEmpty) throw StateError('Purchase order not found in this company.');
      final order = orders.first;
      final currentStatus = order['status'] as String;
      if (!canReceivePurchaseOrderStatus(currentStatus)) {
        throw StateError('This purchase order cannot receive more goods.');
      }

      final lines = await txn.query(
        'purchase_order_lines',
        where: 'purchase_order_id = ?',
        whereArgs: [purchaseOrderId],
      );
      final linesByProduct = {
        for (final line in lines) line['product_id'] as String: line,
      };

      final receiptLines = <Map<String, dynamic>>[];
      for (final entry in receivedNowByProduct.entries) {
        final line = linesByProduct[entry.key];
        if (line == null) {
          throw StateError('Received product is not part of this purchase order.');
        }
        final nextReceived =
            (line['quantity_received'] as int) + entry.value;
        if (!isValidPurchaseReceipt(
          quantityOrdered: line['quantity_ordered'] as int,
          quantityAlreadyReceived: line['quantity_received'] as int,
          quantityReceivedNow: entry.value,
        )) {
          throw StateError('Received quantity cannot exceed the ordered quantity.');
        }

        await txn.update(
          'purchase_order_lines',
          {'quantity_received': nextReceived},
          where: 'id = ?',
          whereArgs: [line['id']],
        );
        final movementId = _uuid.v4();
        await txn.insert('stock_movements', {
          'id': movementId,
          'company_id': companyId,
          'branch_id': order['branch_id'],
          'warehouse_id': order['warehouse_id'],
          'product_id': entry.key,
          'quantity_delta': entry.value,
          'movement_type': 'purchase_receipt',
          'reference_id': purchaseOrderId,
          'occurred_at': now,
          'created_by': _clean(receivedBy),
        });
        receiptLines.add({
          'orderLineId': line['id'] as String,
          'quantity': entry.value,
        });
      }

      await _enqueue(
        txn,
        companyId,
        purchaseOrderId,
        'create',
        now,
        entityType: 'purchase_receipt',
        payload: {
          'purchaseOrderId': purchaseOrderId,
          'reference': _clean(note),
          'lines': receiptLines,
        },
      );

      final refreshed = await txn.query(
        'purchase_order_lines',
        where: 'purchase_order_id = ?',
        whereArgs: [purchaseOrderId],
      );
      final allReceived = refreshed.every(
        (line) => line['quantity_received'] == line['quantity_ordered'],
      );
      final anyReceived = refreshed.any(
        (line) => (line['quantity_received'] as int) > 0,
      );
      resultingStatus = resolvePurchaseOrderStatus(
        allLinesReceived: allReceived,
        anyLineReceived: anyReceived,
        currentStatus: currentStatus,
      );

      if (resultingStatus != currentStatus) {
        await txn.update(
          'purchase_orders',
          {'status': resultingStatus},
          where: 'id = ? AND company_id = ?',
          whereArgs: [purchaseOrderId, companyId],
        );
        await _recordEvent(
          txn,
          orderId: purchaseOrderId,
          previousStatus: currentStatus,
          nextStatus: resultingStatus,
          note: note,
          createdBy: receivedBy,
          now: now,
        );
      }
    });
    return resultingStatus;
  }

  Future<List<Map<String, Object?>>> listPurchaseOrders({
    required String companyId,
    String? status,
  }) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    return db.query(
      'purchase_orders',
      where: status == null
          ? 'company_id = ?'
          : 'company_id = ? AND status = ?',
      whereArgs: status == null ? [companyId] : [companyId, status],
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, Object?>>> getPurchaseOrderLines({
    required String companyId,
    required String purchaseOrderId,
  }) async {
    final db = await _database.database;
    final order = await db.query(
      'purchase_orders',
      columns: ['id'],
      where: 'id = ? AND company_id = ?',
      whereArgs: [purchaseOrderId, companyId],
      limit: 1,
    );
    if (order.isEmpty) throw StateError('Purchase order not found in this company.');
    return db.query(
      'purchase_order_lines',
      where: 'purchase_order_id = ?',
      whereArgs: [purchaseOrderId],
      orderBy: 'product_id ASC',
    );
  }

  Future<void> _recordEvent(
    DatabaseExecutor txn, {
    required String orderId,
    String? previousStatus,
    required String nextStatus,
    String? note,
    String? createdBy,
    required String now,
  }) async {
    await txn.insert('purchase_order_events', {
      'id': _uuid.v4(),
      'purchase_order_id': orderId,
      'previous_status': previousStatus,
      'next_status': nextStatus,
      'note': _clean(note),
      'created_at': now,
      'created_by': _clean(createdBy),
    });
  }

  Future<void> _enqueue(
    DatabaseExecutor txn,
    String companyId,
    String orderId,
    String operation,
    String now, {
    String entityType = 'purchase_order_create',
    required Map<String, dynamic> payload,
  }) async {
    await txn.insert('sync_outbox', {
      'id': _uuid.v4(),
      'company_id': companyId,
      'entity_type': entityType,
      'entity_id': orderId,
      'operation': operation,
      'payload_json': jsonEncode(payload),
      'created_at': now,
    });
  }

  String? _clean(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }
}
