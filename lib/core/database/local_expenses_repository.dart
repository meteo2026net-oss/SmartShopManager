import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';

abstract class ExpensesLocalStore {
  Future<Map<String, dynamic>> create({
    required String companyId,
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  });
  Future<List<Map<String, dynamic>>> list(String companyId, {int limit = 500, int offset = 0});
  Future<void> cacheRemote(Map<String, dynamic> expense, String companyId);
}

/// Local-first operating expenses. The expense and its outbox operation are
/// committed atomically, then delivered by the connectivity-aware worker.
class LocalExpensesRepository implements ExpensesLocalStore {
  LocalExpensesRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  @override
  Future<Map<String, dynamic>> create({
    required String companyId,
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) async {
    if (companyId.trim().isEmpty ||
        category.trim().length < 2 ||
        description.trim().length < 2 ||
        amountMinor <= 0 ||
        !const {'cash', 'card', 'bank_transfer', 'other'}.contains(paymentMethod)) {
      throw ArgumentError('Valid company, category, description, amount and payment method are required.');
    }
    final id = _uuid.v4();
    final operationId = idempotencyKey?.trim().isNotEmpty == true
        ? idempotencyKey!.trim()
        : _uuid.v4();
    if (operationId.length > 128) throw ArgumentError('Idempotency key is too long.');
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await _database.database;
    final row = <String, dynamic>{
      'id': id,
      'company_id': companyId,
      'branch_id': branchId,
      'category': category.trim(),
      'description': description.trim(),
      'amount_minor': amountMinor,
      'payment_method': paymentMethod,
      'created_at': now,
      'sync_state': 'pending',
    };
    await db.transaction((txn) async {
      final prior = await txn.query(
        'sync_outbox',
        columns: ['entity_id', 'entity_type', 'company_id'],
        where: 'idempotency_key = ?',
        whereArgs: [operationId],
        limit: 1,
      );
      if (prior.isNotEmpty) {
        if (prior.first['entity_type'] != 'expense' ||
            prior.first['company_id'] != companyId) {
          throw StateError('Expense idempotency key is already assigned to another operation.');
        }
        final existing = await txn.query(
          'operating_expenses_local',
          where: 'id = ? AND company_id = ?',
          whereArgs: [prior.first['entity_id'], companyId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final priorExpense = existing.first;
          final samePayload = priorExpense['category'] == category.trim() &&
              priorExpense['description'] == description.trim() &&
              priorExpense['amount_minor'] == amountMinor &&
              priorExpense['payment_method'] == paymentMethod &&
              priorExpense['branch_id'] == branchId;
          if (!samePayload) {
            throw StateError('Expense idempotency key was reused with different data.');
          }
          row
            ..clear()
            ..addAll(priorExpense);
          return;
        }
        throw StateError('Expense idempotency key is already assigned to another operation.');
      }
      await txn.insert('operating_expenses_local', row);
      await txn.insert('sync_outbox', {
        'id': operationId,
        'company_id': companyId,
        'entity_type': 'expense',
        'entity_id': id,
        'operation': 'create',
        'payload_json': jsonEncode({
          'id': id,
          'category': category.trim(),
          'description': description.trim(),
          'amountMinor': amountMinor,
          'paymentMethod': paymentMethod,
          'branchId': branchId,
        }),
        'created_at': now,
      });
    });
    return row;
  }

  @override
  Future<List<Map<String, dynamic>>> list(String companyId, {int limit = 500, int offset = 0}) async {
    final db = await _database.database;
    final rows = await db.query(
      'operating_expenses_local',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map((row) => Map<String, dynamic>.from(row)).toList(growable: false);
  }

  @override
  @override
  Future<void> cacheRemote(Map<String, dynamic> expense, String companyId) async {
    final id = expense['id'];
    if (id is! String || id.isEmpty) return;
    final db = await _database.database;
    await db.insert(
      'operating_expenses_local',
      {
        'id': id,
        'company_id': companyId,
        'branch_id': expense['branch_id'],
        'category': expense['category'] ?? '',
        'description': expense['description'] ?? '',
        'amount_minor': (expense['amount_minor'] as num?)?.toInt() ?? 0,
        'payment_method': expense['payment_method'] ?? 'other',
        'created_at': expense['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'sync_state': 'synced',
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> markSynced(String expenseId) async {
    final db = await _database.database;
    await db.update(
      'operating_expenses_local',
      {'sync_state': 'synced'},
      where: 'id = ?',
      whereArgs: [expenseId],
    );
  }
}
