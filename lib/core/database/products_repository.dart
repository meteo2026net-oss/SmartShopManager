// ignore_for_file: deprecated_member_use, require_trailing_commas, curly_braces_in_flow_control_structures

import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'app_database.dart';

class ProductDraft {
  const ProductDraft({required this.id, required this.companyId, required this.sku, required this.name, required this.unitPriceMinor, required this.costPriceMinor, this.barcode, this.trackSerial = false});
  final String id, companyId, sku, name;
  final int unitPriceMinor, costPriceMinor;
  final String? barcode;
  final bool trackSerial;
}

class ProductsRepository {
  ProductsRepository({AppDatabase? database}) : _database = database ?? AppDatabase.instance;
  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<void> create(ProductDraft product) async {
    if ([product.id, product.companyId, product.sku, product.name].any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Product id, company, SKU and name are required.');
    }
    if (product.unitPriceMinor < 0 || product.costPriceMinor < 0) throw ArgumentError('Prices cannot be negative.');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final company = await txn.query('companies', columns: ['id'], where: 'id = ? AND is_active = 1', whereArgs: [product.companyId], limit: 1);
      if (company.isEmpty) throw StateError('Company is not active.');
      await txn.insert('products', {
        'id': product.id.trim(), 'company_id': product.companyId, 'sku': product.sku.trim(),
        'name': product.name.trim(), 'barcode': _clean(product.barcode),
        'unit_price_minor': product.unitPriceMinor, 'cost_price_minor': product.costPriceMinor,
        'track_serial': product.trackSerial ? 1 : 0,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': product.companyId, 'entity_type': 'product',
        'entity_id': product.id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'id': product.id.trim(), 'sku': product.sku.trim(), 'name': product.name.trim(), 'barcode': _clean(product.barcode), 'unitPriceMinor': product.unitPriceMinor, 'costPriceMinor': product.costPriceMinor, 'trackSerial': product.trackSerial}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> list(String companyId) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    return db.rawQuery(
      'SELECT p.*, COALESCE((SELECT SUM(sm.quantity_delta) FROM stock_movements sm '
      'WHERE sm.product_id = p.id AND sm.company_id = p.company_id), 0) AS stock_quantity '
      'FROM products p WHERE p.company_id = ? AND p.is_active = 1 '
      'ORDER BY p.name COLLATE NOCASE ASC',
      [companyId],
    );
  }

  Future<void> archive({required String companyId, required String productId}) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final changed = await txn.update('products', {'is_active': 0}, where: 'id = ? AND company_id = ? AND is_active = 1', whereArgs: [productId, companyId]);
      if (changed != 1) throw StateError('Product not found in this company.');
      await txn.insert('sync_outbox', {'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'product', 'entity_id': productId, 'operation': 'update', 'payload_json': jsonEncode({'id': productId, 'isActive': false}), 'created_at': now});
    });
  }

  Future<List<Map<String, Object?>>> listBranches(String companyId) async {
    final db = await _database.database;
    return db.query('branches', where: 'company_id = ? AND is_active = 1', whereArgs: [companyId], orderBy: 'name COLLATE NOCASE ASC');
  }

  Future<List<Map<String, Object?>>> listWarehouses({required String companyId, required String branchId}) async {
    final db = await _database.database;
    return db.query('warehouses', where: 'company_id = ? AND branch_id = ?', whereArgs: [companyId, branchId], orderBy: 'name COLLATE NOCASE ASC');
  }

  String? _clean(String? value) {
    final cleaned = value?.trim();
    return cleaned == null || cleaned.isEmpty ? null : cleaned;
  }
}
