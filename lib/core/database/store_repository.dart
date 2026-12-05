import 'dart:convert';

import 'package:sqflite/sqflite.dart';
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
    await db.insert('branches', {
      'id': id,
      'company_id': companyId,
      'name': name.trim(),
      'code': code.trim().toUpperCase(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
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
    await db.insert('products', {
      'id': id,
      'company_id': companyId,
      'sku': sku.trim(),
      'name': name.trim(),
      'barcode': barcode?.trim(),
      'unit_price_minor': unitPriceMinor,
      'cost_price_minor': costPriceMinor,
      'track_serial': trackSerial ? 1 : 0,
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
          columns: ['id'],
          where: 'id = ? AND company_id = ? AND is_active = 1',
          whereArgs: [line.productId, companyId],
          limit: 1,
        );
        if (product.isEmpty) throw StateError('Product is not available in company.');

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
          'invoiceNumber': invoiceNumber,
        }),
        'created_at': now,
      });
    });

    return saleId;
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
