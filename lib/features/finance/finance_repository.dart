import 'dart:convert';

import 'package:smart_shop_manager/core/database/app_database.dart';
import 'package:sqflite/sqflite.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:uuid/uuid.dart';

/// Central cash accounts and transaction history. All amounts are minor units.
class FinanceRepository {
  FinanceRepository(
    this._api, {
    Future<void> Function(String companyId, String key, Object payload)? cacheWriter,
    Future<Object?> Function(String key)? cacheReader,
  })  : _cacheWriter = cacheWriter,
        _cacheReader = cacheReader;

  static const _uuid = Uuid();

  final ApiClient _api;
  final Future<void> Function(String companyId, String key, Object payload)? _cacheWriter;
  final Future<Object?> Function(String key)? _cacheReader;

  Future<List<Map<String, dynamic>>> accounts(String companyId) =>
      _cachedList(companyId, '/api/v1/companies/$companyId/cash/accounts');

  Future<List<Map<String, dynamic>>> ledgerAccounts(String companyId) =>
      _cachedList(companyId, '/api/v1/companies/$companyId/accounting/accounts');

  Future<Map<String, dynamic>> reconcileTransaction(
    String companyId, {
    required String transactionId,
    required String targetAccountId,
    required String reason,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/cash/transactions/$transactionId/reconcile',
      body: {
        'target_account_id': targetAccountId,
        'reason': reason.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> createAccount(
    String companyId, {
    required String branchId,
    required String name,
    required String accountType,
    required String currencyCode,
    int openingBalanceMinor = 0,
    String? idempotencyKey,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/cash/accounts',
      idempotencyKey: idempotencyKey ?? _uuid.v4(),
      body: {
      'branch_id': branchId,
      'name': name,
      'account_type': accountType,
      'currency_code': currencyCode,
      'opening_balance_minor': openingBalanceMinor,
      },
    );
  }

  Future<List<Map<String, dynamic>>> transactions(
    String companyId, {
    String? accountId,
    String? direction,
    int limit = 500,
    int offset = 0,
  }) {
    final query = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
      if (accountId != null) 'account_id': accountId,
      if (direction != null) 'direction': direction,
    };
    final path = '/api/v1/companies/$companyId/cash/transactions?'
        '${Uri(queryParameters: query).query}';
    return _cachedList(companyId, path);
  }

  Future<List<Map<String, dynamic>>> _cachedList(String companyId, String path) async {
    final key = '$companyId|$path';
    try {
      final result = _items(await _api.get(path));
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
    },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Object?> _readCache(String key) async {
    final reader = _cacheReader;
    if (reader != null) return reader(key);
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      'api_response_cache',
      columns: ['payload_json'],
      where: 'cache_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['payload_json']! as String) as Object;
  }

  Future<Map<String, dynamic>> recordTransaction(
    String companyId, {
    required String accountId,
    required String direction,
    required String category,
    required int amountMinor,
    required String currencyCode,
    String? reference,
    String? notes,
    String? idempotencyKey,
  }) {
    return _api.post('/api/v1/companies/$companyId/cash/transactions',
      idempotencyKey: idempotencyKey, body: {
      'account_id': accountId,
      'direction': direction,
      'category': category,
      'amount_minor': amountMinor,
      'currency_code': currencyCode,
      'reference': reference,
      'notes': notes,
    },);
  }

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
