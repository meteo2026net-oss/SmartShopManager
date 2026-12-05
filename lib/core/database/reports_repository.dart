import 'package:sqflite/sqflite.dart';
import 'app_database.dart';

class ReportsRepository {
  ReportsRepository({AppDatabase? database}) : _database = database ?? AppDatabase.instance;
  final AppDatabase _database;

  Future<Map<String, int>> loadSummary(String companyId) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    Future<int> scalar(String sql, List<Object?> args) async {
      final rows = await db.rawQuery(sql, args);
      return (rows.first.values.first as num?)?.toInt() ?? 0;
    }
    final sales = await db.rawQuery(
      'SELECT COUNT(*) AS count, COALESCE(SUM(total_minor), 0) AS total, COALESCE(SUM(paid_minor), 0) AS paid '
      'FROM sales WHERE company_id = ?',
      [companyId],
    );
    final row = sales.first;
    return {
      'salesCount': (row['count'] as num).toInt(),
      'salesTotal': (row['total'] as num).toInt(),
      'salesPaid': (row['paid'] as num).toInt(),
      'salesDue': ((row['total'] as num) - (row['paid'] as num)).toInt(),
      'productsCount': await scalar('SELECT COUNT(*) FROM products WHERE company_id = ? AND is_active = 1', [companyId]),
      'customersCount': await scalar('SELECT COUNT(*) FROM customers WHERE company_id = ? AND is_active = 1', [companyId]),
      'suppliersCount': await scalar('SELECT COUNT(*) FROM suppliers WHERE company_id = ? AND is_active = 1', [companyId]),
      'repairsActive': await scalar("SELECT COUNT(*) FROM repair_orders WHERE company_id = ? AND status NOT IN ('delivered', 'cancelled')", [companyId]),
      'stockUnits': await scalar('SELECT COALESCE(SUM(quantity_delta), 0) FROM stock_movements WHERE company_id = ?', [companyId]),
      'purchaseOrders': await scalar('SELECT COUNT(*) FROM purchase_orders WHERE company_id = ?', [companyId]),
    };
  }
}
