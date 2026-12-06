import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/models/stock_transfer.dart';
import 'stock_transfer_policy.dart';

class StockTransferLineDraft {
  const StockTransferLineDraft({
    required this.productId,
    required this.quantity,
  });

  final String productId;
  final int quantity;
}

/// Persists the multi-branch stock-transfer lifecycle.
///
/// Stock is deducted only when a transfer is dispatched and credited only
/// when quantities are physically received at the destination.
class StockTransferRepository {
  StockTransferRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<String> createTransfer({
    required String companyId,
    required String sourceBranchId,
    required String destinationBranchId,
    required String sourceWarehouseId,
    required String destinationWarehouseId,
    required List<StockTransferLineDraft> lines,
    String? notes,
    String? createdBy,
  }) async {
    if (companyId.trim().isEmpty ||
        sourceBranchId.trim().isEmpty ||
        destinationBranchId.trim().isEmpty ||
        sourceWarehouseId.trim().isEmpty ||
        destinationWarehouseId.trim().isEmpty ||
        sourceBranchId == destinationBranchId ||
        lines.isEmpty) {
      throw ArgumentError('A valid cross-branch transfer and at least one line are required.');
    }
    final quantities = <String, int>{};
    for (final line in lines) {
      if (line.productId.trim().isEmpty || line.quantity <= 0) {
        throw ArgumentError('Transfer products and quantities must be valid.');
      }
      quantities.update(
        line.productId,
        (value) => value + line.quantity,
        ifAbsent: () => line.quantity,
      );
    }

    final db = await _database.database;
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final branches = await txn.query(
        'branches',
        columns: ['id'],
        where: 'company_id = ? AND is_active = 1 AND id IN (?, ?)',
        whereArgs: [companyId, sourceBranchId, destinationBranchId],
      );
      if (branches.length != 2) {
        throw StateError('Both branches must be active and belong to the company.');
      }
      final warehouses = await txn.query(
        'warehouses',
        columns: ['id', 'branch_id'],
        where: 'company_id = ? AND id IN (?, ?)',
        whereArgs: [companyId, sourceWarehouseId, destinationWarehouseId],
      );
      final sourceValid = warehouses.any(
        (row) => row['id'] == sourceWarehouseId && row['branch_id'] == sourceBranchId,
      );
      final destinationValid = warehouses.any(
        (row) => row['id'] == destinationWarehouseId &&
            row['branch_id'] == destinationBranchId,
      );
      if (!sourceValid || !destinationValid) {
        throw StateError('Each warehouse must belong to its selected branch.');
      }
      for (final productId in quantities.keys) {
        final product = await txn.query(
          'products',
          columns: ['id'],
          where: 'id = ? AND company_id = ? AND is_active = 1',
          whereArgs: [productId, companyId],
          limit: 1,
        );
        if (product.isEmpty) throw StateError('A transfer product is unavailable.');
      }

      await txn.insert('stock_transfers', {
        'id': id,
        'company_id': companyId,
        'source_branch_id': sourceBranchId,
        'destination_branch_id': destinationBranchId,
        'source_warehouse_id': sourceWarehouseId,
        'destination_warehouse_id': destinationWarehouseId,
        'status': StockTransferStatus.pendingApproval.name,
        'notes': notes?.trim(),
        'created_at': now,
        'created_by': createdBy,
      });
      for (final entry in quantities.entries) {
        await txn.insert('stock_transfer_lines', {
          'id': _uuid.v4(),
          'transfer_id': id,
          'product_id': entry.key,
          'quantity_sent': entry.value,
          'quantity_received': 0,
        });
      }
      await _recordEvent(
        txn,
        transferId: id,
        nextStatus: StockTransferStatus.pendingApproval,
        note: 'Transfer submitted for approval',
        createdBy: createdBy,
        now: now,
      );
      await _enqueue(
        txn,
        companyId,
        id,
        'create',
        now,
        payload: {
          'id': id,
          'sourceBranchId': sourceBranchId,
          'destinationBranchId': destinationBranchId,
          'sourceWarehouseId': sourceWarehouseId,
          'destinationWarehouseId': destinationWarehouseId,
          'notes': notes?.trim(),
          'lines': quantities.entries
              .map((entry) => {
                    'productId': entry.key,
                    'quantity': entry.value,
                  },)
              .toList(growable: false),
        },
      );
    });
    return id;
  }

  Future<void> transitionTransfer({
    required String companyId,
    required String transferId,
    required StockTransferStatus nextStatus,
    String? note,
    String? changedBy,
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final rows = await txn.query(
        'stock_transfers',
        where: 'id = ? AND company_id = ?',
        whereArgs: [transferId, companyId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Transfer not found.');
      final row = rows.first;
      final current = StockTransferStatus.values.byName(row['status'] as String);
      if (!canTransitionTransfer(current, nextStatus) ||
          nextStatus == StockTransferStatus.partiallyReceived ||
          nextStatus == StockTransferStatus.received) {
        throw StateError('Invalid transfer status transition.');
      }

      if (nextStatus == StockTransferStatus.dispatched) {
        final lines = await txn.query(
          'stock_transfer_lines',
          where: 'transfer_id = ?',
          whereArgs: [transferId],
        );
        for (final line in lines) {
          final productId = line['product_id'] as String;
          final quantity = line['quantity_sent'] as int;
          final stock = await txn.rawQuery(
            'SELECT COALESCE(SUM(quantity_delta), 0) AS quantity '
            'FROM stock_movements WHERE warehouse_id = ? AND product_id = ?',
            [row['source_warehouse_id'], productId],
          );
          final available = (stock.first['quantity'] as int?) ?? 0;
          if (available < quantity) {
            throw StateError('Insufficient source stock for product: $productId');
          }
          await txn.insert('stock_movements', {
            'id': _uuid.v4(),
            'company_id': companyId,
            'branch_id': row['source_branch_id'],
            'warehouse_id': row['source_warehouse_id'],
            'product_id': productId,
            'quantity_delta': -quantity,
            'movement_type': 'transfer_out',
            'reference_id': transferId,
            'occurred_at': now,
          });
        }
      }

      final updates = <String, Object?>{'status': nextStatus.name};
      if (nextStatus == StockTransferStatus.approved) updates['approved_at'] = now;
      if (nextStatus == StockTransferStatus.dispatched) updates['dispatched_at'] = now;
      await txn.update(
        'stock_transfers',
        updates,
        where: 'id = ? AND company_id = ?',
        whereArgs: [transferId, companyId],
      );
      await _recordEvent(
        txn,
        transferId: transferId,
        previousStatus: current,
        nextStatus: nextStatus,
        note: note,
        createdBy: changedBy,
        now: now,
      );
      await _enqueue(
        txn,
        companyId,
        transferId,
        'status',
        now,
        payload: {
          'transferId': transferId,
          'status': _apiStatus(nextStatus),
          'note': note,
        },
      );
    });
  }

  Future<StockTransferStatus> receiveQuantities({
    required String companyId,
    required String transferId,
    required Map<String, int> receivedNowByProduct,
    String? note,
    String? receivedBy,
  }) async {
    if (receivedNowByProduct.isEmpty ||
        receivedNowByProduct.values.any((quantity) => quantity <= 0)) {
      throw ArgumentError('Received quantities must be positive.');
    }
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    late StockTransferStatus resultingStatus;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'stock_transfers',
        where: 'id = ? AND company_id = ?',
        whereArgs: [transferId, companyId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Transfer not found.');
      final transfer = rows.first;
      final current = StockTransferStatus.values.byName(transfer['status'] as String);
      if (current != StockTransferStatus.dispatched &&
          current != StockTransferStatus.partiallyReceived) {
        throw StateError('Only dispatched transfers can be received.');
      }

      final lines = await txn.query(
        'stock_transfer_lines',
        where: 'transfer_id = ?',
        whereArgs: [transferId],
      );
      final byProduct = {for (final line in lines) line['product_id'] as String: line};
      for (final entry in receivedNowByProduct.entries) {
        final line = byProduct[entry.key];
        if (line == null) throw StateError('Received product is not part of this transfer.');
        final sent = line['quantity_sent'] as int;
        final received = line['quantity_received'] as int;
        final nextReceived = received + entry.value;
        if (nextReceived > sent) {
          throw StateError('Received quantity cannot exceed the dispatched quantity.');
        }
        await txn.update(
          'stock_transfer_lines',
          {'quantity_received': nextReceived},
          where: 'id = ?',
          whereArgs: [line['id']],
        );
        await txn.insert('stock_movements', {
          'id': _uuid.v4(),
          'company_id': companyId,
          'branch_id': transfer['destination_branch_id'],
          'warehouse_id': transfer['destination_warehouse_id'],
          'product_id': entry.key,
          'quantity_delta': entry.value,
          'movement_type': 'transfer_in',
          'reference_id': transferId,
          'occurred_at': now,
        });
      }

      final refreshed = await txn.query(
        'stock_transfer_lines',
        where: 'transfer_id = ?',
        whereArgs: [transferId],
      );
      final allReceived = refreshed.every(
        (line) => line['quantity_received'] == line['quantity_sent'],
      );
      final anyReceived = refreshed.any((line) => (line['quantity_received'] as int) > 0);
      resultingStatus = allReceived
          ? StockTransferStatus.received
          : anyReceived
              ? StockTransferStatus.partiallyReceived
              : current;
      if (resultingStatus != current) {
        await txn.update(
          'stock_transfers',
          {
            'status': resultingStatus.name,
            if (allReceived) 'completed_at': now,
          },
          where: 'id = ?',
          whereArgs: [transferId],
        );
        await _recordEvent(
          txn,
          transferId: transferId,
          previousStatus: current,
          nextStatus: resultingStatus,
          note: note,
          createdBy: receivedBy,
          now: now,
        );
      }
      await _enqueue(
        txn,
        companyId,
        transferId,
        'receive',
        now,
        payload: {
          'transferId': transferId,
          'note': note,
          'lines': receivedNowByProduct.entries
              .map((entry) => {
                    'productId': entry.key,
                    'quantity': entry.value,
                  },)
              .toList(growable: false),
        },
      );
    });
    return resultingStatus;
  }

  Future<void> _recordEvent(
    DatabaseExecutor txn, {
    required String transferId,
    StockTransferStatus? previousStatus,
    required StockTransferStatus nextStatus,
    String? note,
    String? createdBy,
    required String now,
  }) async {
    await txn.insert('stock_transfer_events', {
      'id': _uuid.v4(),
      'transfer_id': transferId,
      'previous_status': previousStatus?.name,
      'next_status': nextStatus.name,
      'note': note,
      'created_at': now,
      'created_by': createdBy,
    });
  }

  String _apiStatus(StockTransferStatus status) {
    switch (status) {
      case StockTransferStatus.pendingApproval:
        return 'pending_approval';
      case StockTransferStatus.partiallyReceived:
        return 'partially_received';
      case StockTransferStatus.received:
        return 'received';
      case StockTransferStatus.draft:
      case StockTransferStatus.approved:
      case StockTransferStatus.dispatched:
      case StockTransferStatus.cancelled:
        return status.name;
    }
  }

  Future<void> _enqueue(
    DatabaseExecutor txn,
    String companyId,
    String transferId,
    String operation,
    String now, {
    required Map<String, dynamic> payload,
  }) async {
    final operationId = _uuid.v4();
    await txn.insert('sync_outbox', {
      'id': operationId,
      'company_id': companyId,
      'entity_type': 'stock_transfer',
      'entity_id': transferId,
      'operation': operation,
      'payload_json': jsonEncode(payload),
      'created_at': now,
      'updated_at': now,
      'attempt_count': 0,
      'state': 'pending',
      'idempotency_key': operationId,
    });
  }
}
