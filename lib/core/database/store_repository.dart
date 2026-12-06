import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'app_database.dart';

class SaleLineDraft {
  const SaleLineDraft({
    required this.productId,
    required this.quantity,
    required this.unitPriceMinor,
  });

  final String productId;
  final int quantity;
  final int unitPriceMinor;
}

class StoreRepository {
  StoreRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  /// Creates the first company, branch, and warehouse atomically.
  /// The setup events are written to the local outbox in the same transaction.
  Future<Map<String, String>> createInitialWorkspace({
    required String companyName,
    required String branchName,
    required String branchCode,
    required String warehouseName,
    required String warehouseCode,
    required String currencyCode,
  }) async {
    final values = [companyName, branchName, branchCode, warehouseName, warehouseCode, currencyCode];
    if (values.any((value) => value.trim().isEmpty) || currencyCode.trim().length != 3) {
      throw ArgumentError('Company, branch, warehouse, and currency fields are required.');
    }
    final companyId = _uuid.v4();
    final branchId = _uuid.v4();
    final warehouseId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      await txn.insert('companies', {
        'id': companyId,
        'name': companyName.trim(),
        'base_currency': currencyCode.trim().toUpperCase(),
        'created_at': now,
      });
      await txn.insert('branches', {
        'id': branchId,
        'company_id': companyId,
        'name': branchName.trim(),
        'code': branchCode.trim().toUpperCase(),
        'created_at': now,
      });
      await txn.insert('warehouses', {
        'id': warehouseId,
        'company_id': companyId,
        'branch_id': branchId,
        'name': warehouseName.trim(),
        'code': warehouseCode.trim().toUpperCase(),
      });
      for (final event in [
        {'type': 'company', 'id': companyId, 'payload': {'name': companyName.trim(), 'currency': currencyCode.trim().toUpperCase()}},
        {'type': 'branch', 'id': branchId, 'payload': {'name': branchName.trim(), 'code': branchCode.trim().toUpperCase()}},
        {'type': 'warehouse', 'id': warehouseId, 'payload': {'name': warehouseName.trim(), 'code': warehouseCode.trim().toUpperCase(), 'branchId': branchId}},
      ]) {
        await txn.insert('sync_outbox', {
          'id': _uuid.v4(),
          'company_id': companyId,
          'entity_type': event['type'],
          'entity_id': event['id'],
          'operation': 'create',
          'payload_json': jsonEncode(event['payload']),
          'created_at': now,
        });
      }
    });
    return {'companyId': companyId, 'branchId': branchId, 'warehouseId': warehouseId};
  }

  Future<void> createCompany({
    required String id,
    required String name,
    required String baseCurrency,
  }) async {
    final db = await _database.database;
    await db.insert('companies', {
      'id': id,
      'name': name.trim(),
      'base_currency': baseCurrency.toUpperCase(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> createBranch({
    required String id,
    required String companyId,
    required String name,
    required String code,
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.insert('branches', {
        'id': id,
        'company_id': companyId,
        'name': name.trim(),
        'code': code.trim().toUpperCase(),
        'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'branch',
        'entity_id': id,
        'operation': 'create',
        'payload_json': jsonEncode({'name': name.trim(), 'code': code.trim().toUpperCase()}),
        'created_at': now,
      });
    });
  }

  Future<void> createWarehouse({
    required String id,
    required String companyId,
    required String branchId,
    required String name,
    required String code,
  }) async {
    if (id.trim().isEmpty ||
        companyId.trim().isEmpty ||
        branchId.trim().isEmpty ||
        name.trim().isEmpty ||
        code.trim().isEmpty) {
      throw ArgumentError('Warehouse identity, branch, name, and code are required.');
    }
    final db = await _database.database;
    await db.transaction((txn) async {
      final branch = await txn.query(
        'branches',
        columns: ['id'],
        where: 'id = ? AND company_id = ? AND is_active = 1',
        whereArgs: [branchId, companyId],
        limit: 1,
      );
      if (branch.isEmpty) throw StateError('Warehouse branch is not active in this company.');
      await txn.insert('warehouses', {
        'id': id.trim(),
        'company_id': companyId,
        'branch_id': branchId,
        'name': name.trim(),
        'code': code.trim().toUpperCase(),
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'warehouse',
        'entity_id': id.trim(),
        'operation': 'create',
        'payload_json': jsonEncode({
          'branchId': branchId,
          'name': name.trim(),
          'code': code.trim().toUpperCase(),
        }),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<List<Map<String, Object?>>> listWarehouses({
    required String companyId,
    String? branchId,
  }) async {
    final db = await _database.database;
    return db.query(
      'warehouses',
      where: branchId == null
          ? 'company_id = ?'
          : 'company_id = ? AND branch_id = ?',
      whereArgs: branchId == null ? [companyId] : [companyId, branchId],
      orderBy: 'name COLLATE NOCASE',
    );
  }

  Future<List<Map<String, Object?>>> listStockBalances({
    required String companyId,
    String? warehouseId,
  }) async {
    final db = await _database.database;
    final filters = <String>['m.company_id = ?'];
    final args = <Object?>[companyId];
    if (warehouseId != null) {
      filters.add('m.warehouse_id = ?');
      args.add(warehouseId);
    }
    return db.rawQuery(
      'SELECT p.id AS product_id, p.sku, p.name AS product_name, '
      'w.id AS warehouse_id, w.name AS warehouse_name, '
      'COALESCE(SUM(m.quantity_delta), 0) AS quantity '
      'FROM stock_movements m '
      'JOIN products p ON p.id = m.product_id AND p.company_id = m.company_id '
      'JOIN warehouses w ON w.id = m.warehouse_id AND w.company_id = m.company_id '
      'WHERE ${filters.join(' AND ')} '
      'GROUP BY p.id, p.sku, p.name, w.id, w.name '
      'ORDER BY p.name COLLATE NOCASE',
      args,
    );
  }

  Future<void> createProduct({
    required String id,
    required String companyId,
    required String sku,
    required String name,
    required int unitPriceMinor,
    int costPriceMinor = 0,
    String? barcode,
    bool trackSerial = false,
  }) async {
    if (unitPriceMinor < 0 || costPriceMinor < 0) {
      throw ArgumentError('Prices cannot be negative.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.insert('products', {
        'id': id,
        'company_id': companyId,
        'sku': sku.trim(),
        'name': name.trim(),
        'barcode': barcode?.trim(),
        'unit_price_minor': unitPriceMinor,
        'cost_price_minor': costPriceMinor,
        'track_serial': trackSerial ? 1 : 0,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'product',
        'entity_id': id,
        'operation': 'create',
        'payload_json': jsonEncode({
          'sku': sku.trim(),
          'name': name.trim(),
          'barcode': barcode?.trim(),
          'unitPriceMinor': unitPriceMinor,
          'costPriceMinor': costPriceMinor,
        }),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listProducts(String companyId) async {
    final db = await _database.database;
    return db.query(
      'products',
      where: 'company_id = ? AND is_active = 1',
      whereArgs: [companyId],
      orderBy: 'name COLLATE NOCASE',
    );
  }

  Future<String> createSale({
    required String companyId,
    required String branchId,
    required String warehouseId,
    required String invoiceNumber,
    required String currencyCode,
    required List<SaleLineDraft> lines,
    required int discountMinor,
    required int paidMinor,
  }) async {
    if (lines.isEmpty) throw ArgumentError('A sale needs at least one line.');
    if (invoiceNumber.trim().isEmpty || currencyCode.trim().length != 3) {
      throw ArgumentError('Invoice number and a three-letter currency are required.');
    }
    if (discountMinor < 0 || paidMinor < 0) {
      throw ArgumentError('Discount and payment cannot be negative.');
    }

    final db = await _database.database;
    final saleId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final branch = await txn.query(
        'branches',
        where: 'id = ? AND company_id = ? AND is_active = 1',
        whereArgs: [branchId, companyId],
        limit: 1,
      );
      if (branch.isEmpty) throw StateError('Branch is not available.');

      final warehouse = await txn.query(
        'warehouses',
        where: 'id = ? AND company_id = ? AND branch_id = ?',
        whereArgs: [warehouseId, companyId, branchId],
        limit: 1,
      );
      if (warehouse.isEmpty) throw StateError('Warehouse does not belong to branch.');

      final quantitiesByProduct = <String, int>{};
      for (final line in lines) {
        quantitiesByProduct.update(
          line.productId,
          (quantity) => quantity + line.quantity,
          ifAbsent: () => line.quantity,
        );
      }
      for (final entry in quantitiesByProduct.entries) {
        final stockRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(quantity_delta), 0) AS quantity '
          'FROM stock_movements WHERE warehouse_id = ? AND product_id = ?',
          [warehouseId, entry.key],
        );
        final available = (stockRows.first['quantity'] as int?) ?? 0;
        if (available < entry.value) {
          throw StateError('Insufficient stock for product: ${entry.key}');
        }
      }

      var subtotalMinor = 0;
      for (final line in lines) {
        if (line.quantity <= 0 || line.unitPriceMinor < 0) {
          throw ArgumentError('Invalid sale line quantity or price.');
        }
        final product = await txn.query(
          'products',
          columns: ['id', 'unit_price_minor'],
          where: 'id = ? AND company_id = ? AND is_active = 1',
          whereArgs: [line.productId, companyId],
          limit: 1,
        );
        if (product.isEmpty) throw StateError('Product is not available in company.');
        final catalogPrice = product.first['unit_price_minor'] as int;
        if (line.unitPriceMinor != catalogPrice) {
          throw StateError('Sale price differs from the company catalog price.');
        }

        subtotalMinor += line.quantity * line.unitPriceMinor;
      }

      if (discountMinor > subtotalMinor) {
        throw ArgumentError('Discount cannot exceed subtotal.');
      }
      final totalMinor = subtotalMinor - discountMinor;
      if (paidMinor > totalMinor) {
        throw ArgumentError('Payment cannot exceed the invoice total.');
      }

      await txn.insert('sales', {
        'id': saleId,
        'company_id': companyId,
        'branch_id': branchId,
        'invoice_number': invoiceNumber.trim(),
        'status': paidMinor == totalMinor ? 'paid' : 'partially_paid',
        'subtotal_minor': subtotalMinor,
        'discount_minor': discountMinor,
        'total_minor': totalMinor,
        'paid_minor': paidMinor,
        'currency_code': currencyCode.toUpperCase(),
        'created_at': now,
      });

      for (final line in lines) {
        final lineTotal = line.quantity * line.unitPriceMinor;
        await txn.insert('sale_lines', {
          'id': _uuid.v4(),
          'sale_id': saleId,
          'product_id': line.productId,
          'quantity': line.quantity,
          'unit_price_minor': line.unitPriceMinor,
          'line_total_minor': lineTotal,
        });
        await txn.insert('stock_movements', {
          'id': _uuid.v4(),
          'company_id': companyId,
          'branch_id': branchId,
          'warehouse_id': warehouseId,
          'product_id': line.productId,
          'quantity_delta': -line.quantity,
          'movement_type': 'sale',
          'reference_id': saleId,
          'occurred_at': now,
        });
      }

      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'sale',
        'entity_id': saleId,
        'operation': 'create',
        'payload_json': jsonEncode({
          'saleId': saleId,
          'invoiceNumber': invoiceNumber.trim(),
          'branchId': branchId,
          'warehouseId': warehouseId,
          'currencyCode': currencyCode.toUpperCase(),
          'discountMinor': discountMinor,
          'paidMinor': paidMinor,
          'lines': lines.map((line) => {
            'productId': line.productId,
            'quantity': line.quantity,
            'unitPriceMinor': line.unitPriceMinor,
          },).toList(),
        }),
        'created_at': now,
      });
    });

    return saleId;
  }

  Future<void> recordStockReceipt({
    required String companyId,
    required String branchId,
    required String warehouseId,
    required String productId,
    required int quantity,
    required String referenceId,
  }) async {
    if (quantity <= 0 || referenceId.trim().isEmpty) {
      throw ArgumentError('A positive quantity and reference are required.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT w.id FROM warehouses w '
        'JOIN products p ON p.company_id = w.company_id '
        'JOIN branches b ON b.id = w.branch_id '
        'WHERE w.id = ? AND w.company_id = ? AND w.branch_id = ? '
        'AND p.id = ? AND p.company_id = ? AND b.is_active = 1',
        [warehouseId, companyId, branchId, productId, companyId],
      );
      if (rows.isEmpty) throw StateError('Warehouse, branch, or product mismatch.');
      final movementId = _uuid.v4();
      await txn.insert('stock_movements', {
        'id': movementId,
        'company_id': companyId,
        'branch_id': branchId,
        'warehouse_id': warehouseId,
        'product_id': productId,
        'quantity_delta': quantity,
        'movement_type': 'receipt',
        'reference_id': referenceId,
        'occurred_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'stock_movement',
        'entity_id': movementId,
        'operation': 'create',
        'payload_json': jsonEncode({
          'referenceId': referenceId,
          'branchId': branchId,
          'warehouseId': warehouseId,
          'productId': productId,
          'quantity': quantity,
          'movementType': 'receipt',
        }),
        'created_at': now,
      });
    });
  }

  Future<String> createRepairOrder({
    required String companyId,
    required String intakeBranchId,
    required String ticketNumber,
    required String customerName,
    required String deviceDescription,
    required String reportedIssue,
    String? customerPhone,
  }) async {
    if (ticketNumber.trim().isEmpty || customerName.trim().isEmpty ||
        deviceDescription.trim().isEmpty || reportedIssue.trim().isEmpty) {
      throw ArgumentError('Ticket, customer, device, and issue are required.');
    }
    final db = await _database.database;
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final branch = await txn.query(
        'branches',
        columns: ['id'],
        where: 'id = ? AND company_id = ? AND is_active = 1',
        whereArgs: [intakeBranchId, companyId],
        limit: 1,
      );
      if (branch.isEmpty) throw StateError('Intake branch is not available.');
      await txn.insert('repair_orders', {
        'id': id,
        'company_id': companyId,
        'intake_branch_id': intakeBranchId,
        'ticket_number': ticketNumber.trim(),
        'customer_name': customerName.trim(),
        'customer_phone': customerPhone?.trim(),
        'device_description': deviceDescription.trim(),
        'reported_issue': reportedIssue.trim(),
        'status': 'received',
        'created_at': now,
      });
      await txn.insert('repair_events', {
        'id': _uuid.v4(),
        'repair_order_id': id,
        'next_status': 'received',
        'note': 'تم تسجيل الجهاز للاستلام',
        'created_at': now,
      });
      final warehouseRows = await txn.query(
        'warehouses',
        columns: ['id'],
        where: 'company_id = ? AND branch_id = ?',
        whereArgs: [companyId, intakeBranchId],
        orderBy: 'name COLLATE NOCASE',
        limit: 1,
      );
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'repair_order',
        'entity_id': id,
        'operation': 'create',
        'payload_json': jsonEncode({
          'repairOrderId': id,
          'ticketNumber': ticketNumber.trim(),
          'branchId': intakeBranchId,
          'warehouseId': warehouseRows.isEmpty ? null : warehouseRows.first['id'],
          'deviceType': deviceDescription.trim(),
          'issueDescription': reportedIssue.trim(),
          'customerName': customerName.trim(),
          'customerPhone': customerPhone?.trim(),
        }),
        'created_at': now,
      });
    });
    return id;
  }

  Future<void> transitionRepairOrder({
    required String companyId,
    required String repairOrderId,
    required String nextStatus,
    String? note,
    bool customerApproved = false,
    String? changedBy,
  }) async {
    const transitions = <String, Set<String>>{
      'received': {'diagnosing', 'cancelled'},
      'diagnosing': {'waitingForApproval', 'waitingForParts', 'inProgress', 'cancelled'},
      'waitingForApproval': {'inProgress', 'waitingForParts', 'cancelled'},
      'waitingForParts': {'inProgress', 'cancelled'},
      'inProgress': {'qualityCheck'},
      'qualityCheck': {'inProgress', 'readyForPickup'},
      'readyForPickup': {'delivered'},
      'delivered': {},
      'cancelled': {},
    };
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final rows = await txn.query(
        'repair_orders',
        columns: ['status'],
        where: 'id = ? AND company_id = ?',
        whereArgs: [repairOrderId, companyId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Repair order not found.');
      final current = rows.first['status'] as String;
      if (!(transitions[current]?.contains(nextStatus) ?? false)) {
        throw StateError('Invalid repair status transition: $current -> $nextStatus');
      }
      if (current == 'waitingForApproval' &&
          nextStatus == 'inProgress' &&
          !customerApproved) {
        throw StateError('Customer approval is required before repair work.');
      }
      await txn.update(
        'repair_orders',
        {'status': nextStatus, if (customerApproved) 'approved_at': now},
        where: 'id = ? AND company_id = ?',
        whereArgs: [repairOrderId, companyId],
      );
      await txn.insert('repair_events', {
        'id': _uuid.v4(),
        'repair_order_id': repairOrderId,
        'previous_status': current,
        'next_status': nextStatus,
        'note': note,
        'created_by': changedBy,
        'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(),
        'company_id': companyId,
        'entity_type': 'repair_order',
        'entity_id': repairOrderId,
        'operation': 'update',
        'payload_json': jsonEncode({
          'repairOrderId': repairOrderId,
          'previousStatus': current,
          'nextStatus': nextStatus,
          'customerApproved': customerApproved,
          'note': note,
        }),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listRepairOrders({required String companyId}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    return db.query(
      'repair_orders',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, Object?>>> listCompanies() async {
    final db = await _database.database;
    return db.query('companies', orderBy: 'name COLLATE NOCASE');
  }

  Future<List<Map<String, Object?>>> pendingSyncEvents({
    required String companyId,
    int limit = 50,
  }) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    if (limit < 1 || limit > 500) {
      throw ArgumentError.value(limit, 'limit', 'Must be between 1 and 500.');
    }
    final db = await _database.database;
    return db.query(
      'sync_outbox',
      where: 'company_id = ? AND synced_at IS NULL',
      whereArgs: [companyId],
      orderBy: 'created_at ASC, rowid ASC',
      limit: limit,
    );
  }

  Future<void> markSyncEventCompleted(String eventId) async {
    final db = await _database.database;
    await db.update(
      'sync_outbox',
      {'synced_at': DateTime.now().toUtc().toIso8601String(), 'last_error': null},
      where: 'id = ?',
      whereArgs: [eventId],
    );
  }

  Future<void> markSyncEventFailed(String eventId, String error) async {
    final db = await _database.database;
    await db.rawUpdate(
      'UPDATE sync_outbox SET attempt_count = attempt_count + 1, last_error = ? '
      'WHERE id = ? AND synced_at IS NULL',
      [error, eventId],
    );
  }

  Future<int> stockQuantity({
    required String warehouseId,
    required String productId,
  }) async {
    final db = await _database.database;
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(quantity_delta), 0) AS quantity '
      'FROM stock_movements WHERE warehouse_id = ? AND product_id = ?',
      [warehouseId, productId],
    );
    return (rows.first['quantity'] as int?) ?? 0;
  }
}
