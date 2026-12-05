import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'app_database.dart';

class CashRepository {
  CashRepository({AppDatabase? database}) : _database = database ?? AppDatabase.instance;
  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<void> createAccount({
    required String id,
    required String companyId,
    required String branchId,
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
  }) async {
    if ([id, companyId, branchId, name, currencyCode].any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Account identity, branch, name and currency are required.');
    }
    if (!['cash', 'bank'].contains(accountType)) throw ArgumentError.value(accountType, 'accountType');
    if (openingBalanceMinor < 0) throw ArgumentError.value(openingBalanceMinor, 'openingBalanceMinor');
    if (!RegExp(r'^[A-Za-z]{3}
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final branch = await txn.query('branches', columns: ['id'], where: 'id = ? AND company_id = ? AND is_active = 1', whereArgs: [branchId, companyId], limit: 1);
      if (branch.isEmpty) throw StateError('Branch does not belong to this active company.');
      await txn.insert('cash_accounts', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId,
        'name': name.trim(), 'account_type': accountType, 'currency_code': currencyCode.toUpperCase(),
        'opening_balance_minor': openingBalanceMinor, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_account',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'name': name.trim(), 'accountType': accountType, 'currencyCode': currencyCode.toUpperCase(), 'openingBalanceMinor': openingBalanceMinor}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listBranches(String companyId) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    return db.query('branches', where: 'company_id = ? AND is_active = 1', whereArgs: [companyId], orderBy: 'name COLLATE NOCASE');
  }

  Future<List<Map<String, Object?>>> listAccounts({required String companyId, String? branchId}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    final where = branchId == null ? 'company_id = ? AND is_active = 1' : 'company_id = ? AND branch_id = ? AND is_active = 1';
    final args = branchId == null ? [companyId] : [companyId, branchId];
    return db.rawQuery(
      'SELECT a.*, b.name AS branch_name, a.opening_balance_minor + COALESCE((SELECT SUM(CASE WHEN t.direction = "in" THEN t.amount_minor ELSE -t.amount_minor END) FROM cash_transactions t WHERE t.account_id = a.id AND t.company_id = a.company_id), 0) AS balance_minor '
      'FROM cash_accounts a JOIN branches b ON b.id = a.branch_id WHERE $where ORDER BY a.name COLLATE NOCASE',
      args,
    );
  }

  Future<void> recordTransaction({
    required String id,
    required String companyId,
    required String branchId,
    required String accountId,
    required String direction,
    required String category,
    required int amountMinor,
    required String currencyCode,
    String? reference,
    String? notes,
  }) async {
    if ([id, companyId, branchId, accountId, category, currencyCode].any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Transaction fields are required.');
    }
    if (!['in', 'out'].contains(direction)) throw ArgumentError.value(direction, 'direction');
    if (amountMinor <= 0) throw ArgumentError.value(amountMinor, 'amountMinor');
    if (!RegExp(r'^[A-Za-z]{3}
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final accounts = await txn.query(
        'cash_accounts', columns: ['id', 'currency_code'],
        where: 'id = ? AND company_id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [accountId, companyId, branchId], limit: 1,
      );
      if (accounts.isEmpty) throw StateError('Cash account does not belong to this company and branch.');
      if (accounts.first['currency_code'] != currencyCode.toUpperCase()) throw StateError('Transaction currency must match the account currency.');
      await txn.insert('cash_transactions', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId, 'account_id': accountId,
        'direction': direction, 'category': category.trim(), 'amount_minor': amountMinor,
        'currency_code': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes),
        'occurred_at': now, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_transaction',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'accountId': accountId, 'direction': direction, 'category': category.trim(), 'amountMinor': amountMinor, 'currencyCode': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes), 'occurredAt': now}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listTransactions({required String companyId, String? branchId, int limit = 100}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    if (branchId == null) {
      return db.rawQuery(
        'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
        'WHERE t.company_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
        [companyId, limit.clamp(1, 500)],
      );
    }
    return db.rawQuery(
      'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
      'WHERE t.company_id = ? AND t.branch_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
      [companyId, branchId, limit.clamp(1, 500)],
    );
  }

  String? _clean(String? value) {
    final result = value?.trim();
    return result == null || result.isEmpty ? null : result;
  }
}
).hasMatch(currencyCode.trim())) throw ArgumentError.value(currencyCode, 'currencyCode');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final branch = await txn.query('branches', columns: ['id'], where: 'id = ? AND company_id = ? AND is_active = 1', whereArgs: [branchId, companyId], limit: 1);
      if (branch.isEmpty) throw StateError('Branch does not belong to this active company.');
      await txn.insert('cash_accounts', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId,
        'name': name.trim(), 'account_type': accountType, 'currency_code': currencyCode.toUpperCase(),
        'opening_balance_minor': openingBalanceMinor, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_account',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'name': name.trim(), 'accountType': accountType, 'currencyCode': currencyCode.toUpperCase(), 'openingBalanceMinor': openingBalanceMinor}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listAccounts({required String companyId, String? branchId}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    final where = branchId == null ? 'company_id = ? AND is_active = 1' : 'company_id = ? AND branch_id = ? AND is_active = 1';
    final args = branchId == null ? [companyId] : [companyId, branchId];
    return db.rawQuery(
      'SELECT a.*, a.opening_balance_minor + COALESCE((SELECT SUM(CASE WHEN t.direction = "in" THEN t.amount_minor ELSE -t.amount_minor END) FROM cash_transactions t WHERE t.account_id = a.id AND t.company_id = a.company_id), 0) AS balance_minor '
      'FROM cash_accounts a WHERE $where ORDER BY a.name COLLATE NOCASE',
      args,
    );
  }

  Future<void> recordTransaction({
    required String id,
    required String companyId,
    required String branchId,
    required String accountId,
    required String direction,
    required String category,
    required int amountMinor,
    required String currencyCode,
    String? reference,
    String? notes,
  }) async {
    if ([id, companyId, branchId, accountId, category, currencyCode].any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Transaction fields are required.');
    }
    if (!['in', 'out'].contains(direction)) throw ArgumentError.value(direction, 'direction');
    if (amountMinor <= 0) throw ArgumentError.value(amountMinor, 'amountMinor');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final accounts = await txn.query(
        'cash_accounts', columns: ['id', 'currency_code'],
        where: 'id = ? AND company_id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [accountId, companyId, branchId], limit: 1,
      );
      if (accounts.isEmpty) throw StateError('Cash account does not belong to this company and branch.');
      if (accounts.first['currency_code'] != currencyCode.toUpperCase()) throw StateError('Transaction currency must match the account currency.');
      await txn.insert('cash_transactions', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId, 'account_id': accountId,
        'direction': direction, 'category': category.trim(), 'amount_minor': amountMinor,
        'currency_code': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes),
        'occurred_at': now, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_transaction',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'accountId': accountId, 'direction': direction, 'category': category.trim(), 'amountMinor': amountMinor, 'currencyCode': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes), 'occurredAt': now}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listTransactions({required String companyId, String? branchId, int limit = 100}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    if (branchId == null) {
      return db.rawQuery(
        'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
        'WHERE t.company_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
        [companyId, limit.clamp(1, 500)],
      );
    }
    return db.rawQuery(
      'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
      'WHERE t.company_id = ? AND t.branch_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
      [companyId, branchId, limit.clamp(1, 500)],
    );
  }

  String? _clean(String? value) {
    final result = value?.trim();
    return result == null || result.isEmpty ? null : result;
  }
}
).hasMatch(currencyCode.trim())) throw ArgumentError.value(currencyCode, 'currencyCode');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final accounts = await txn.query(
        'cash_accounts', columns: ['id', 'currency_code'],
        where: 'id = ? AND company_id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [accountId, companyId, branchId], limit: 1,
      );
      if (accounts.isEmpty) throw StateError('Cash account does not belong to this company and branch.');
      if (accounts.first['currency_code'] != currencyCode.toUpperCase()) throw StateError('Transaction currency must match the account currency.');
      await txn.insert('cash_transactions', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId, 'account_id': accountId,
        'direction': direction, 'category': category.trim(), 'amount_minor': amountMinor,
        'currency_code': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes),
        'occurred_at': now, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_transaction',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'accountId': accountId, 'direction': direction, 'category': category.trim(), 'amountMinor': amountMinor, 'currencyCode': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes), 'occurredAt': now}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listTransactions({required String companyId, String? branchId, int limit = 100}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    if (branchId == null) {
      return db.rawQuery(
        'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
        'WHERE t.company_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
        [companyId, limit.clamp(1, 500)],
      );
    }
    return db.rawQuery(
      'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
      'WHERE t.company_id = ? AND t.branch_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
      [companyId, branchId, limit.clamp(1, 500)],
    );
  }

  String? _clean(String? value) {
    final result = value?.trim();
    return result == null || result.isEmpty ? null : result;
  }
}
).hasMatch(currencyCode.trim())) throw ArgumentError.value(currencyCode, 'currencyCode');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final branch = await txn.query('branches', columns: ['id'], where: 'id = ? AND company_id = ? AND is_active = 1', whereArgs: [branchId, companyId], limit: 1);
      if (branch.isEmpty) throw StateError('Branch does not belong to this active company.');
      await txn.insert('cash_accounts', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId,
        'name': name.trim(), 'account_type': accountType, 'currency_code': currencyCode.toUpperCase(),
        'opening_balance_minor': openingBalanceMinor, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_account',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'name': name.trim(), 'accountType': accountType, 'currencyCode': currencyCode.toUpperCase(), 'openingBalanceMinor': openingBalanceMinor}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listAccounts({required String companyId, String? branchId}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    final where = branchId == null ? 'company_id = ? AND is_active = 1' : 'company_id = ? AND branch_id = ? AND is_active = 1';
    final args = branchId == null ? [companyId] : [companyId, branchId];
    return db.rawQuery(
      'SELECT a.*, a.opening_balance_minor + COALESCE((SELECT SUM(CASE WHEN t.direction = "in" THEN t.amount_minor ELSE -t.amount_minor END) FROM cash_transactions t WHERE t.account_id = a.id AND t.company_id = a.company_id), 0) AS balance_minor '
      'FROM cash_accounts a WHERE $where ORDER BY a.name COLLATE NOCASE',
      args,
    );
  }

  Future<void> recordTransaction({
    required String id,
    required String companyId,
    required String branchId,
    required String accountId,
    required String direction,
    required String category,
    required int amountMinor,
    required String currencyCode,
    String? reference,
    String? notes,
  }) async {
    if ([id, companyId, branchId, accountId, category, currencyCode].any((v) => v.trim().isEmpty)) {
      throw ArgumentError('Transaction fields are required.');
    }
    if (!['in', 'out'].contains(direction)) throw ArgumentError.value(direction, 'direction');
    if (amountMinor <= 0) throw ArgumentError.value(amountMinor, 'amountMinor');
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final accounts = await txn.query(
        'cash_accounts', columns: ['id', 'currency_code'],
        where: 'id = ? AND company_id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [accountId, companyId, branchId], limit: 1,
      );
      if (accounts.isEmpty) throw StateError('Cash account does not belong to this company and branch.');
      if (accounts.first['currency_code'] != currencyCode.toUpperCase()) throw StateError('Transaction currency must match the account currency.');
      await txn.insert('cash_transactions', {
        'id': id.trim(), 'company_id': companyId, 'branch_id': branchId, 'account_id': accountId,
        'direction': direction, 'category': category.trim(), 'amount_minor': amountMinor,
        'currency_code': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes),
        'occurred_at': now, 'created_at': now,
      });
      await txn.insert('sync_outbox', {
        'id': _uuid.v4(), 'company_id': companyId, 'entity_type': 'cash_transaction',
        'entity_id': id.trim(), 'operation': 'create',
        'payload_json': jsonEncode({'branchId': branchId, 'accountId': accountId, 'direction': direction, 'category': category.trim(), 'amountMinor': amountMinor, 'currencyCode': currencyCode.toUpperCase(), 'reference': _clean(reference), 'notes': _clean(notes), 'occurredAt': now}),
        'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> listTransactions({required String companyId, String? branchId, int limit = 100}) async {
    if (companyId.trim().isEmpty) throw ArgumentError.value(companyId, 'companyId');
    final db = await _database.database;
    if (branchId == null) {
      return db.rawQuery(
        'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
        'WHERE t.company_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
        [companyId, limit.clamp(1, 500)],
      );
    }
    return db.rawQuery(
      'SELECT t.*, a.name AS account_name FROM cash_transactions t JOIN cash_accounts a ON a.id = t.account_id '
      'WHERE t.company_id = ? AND t.branch_id = ? ORDER BY t.occurred_at DESC LIMIT ?',
      [companyId, branchId, limit.clamp(1, 500)],
    );
  }

  String? _clean(String? value) {
    final result = value?.trim();
    return result == null || result.isEmpty ? null : result;
  }
}
