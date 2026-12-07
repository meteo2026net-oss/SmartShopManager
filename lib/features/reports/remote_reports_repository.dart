import 'dart:convert';

import 'package:smart_shop_manager/core/database/app_database.dart';
import 'package:sqflite/sqflite.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class RemoteReportsRepository {
  RemoteReportsRepository(
    this._api, {
    Future<void> Function(String companyId, String key, Object payload)? cacheWriter,
    Future<Object?> Function(String key)? cacheReader,
  })  : _cacheWriter = cacheWriter,
        _cacheReader = cacheReader;

  final ApiClient _api;
  final Future<void> Function(String companyId, String key, Object payload)? _cacheWriter;
  final Future<Object?> Function(String key)? _cacheReader;

  Future<Map<String, dynamic>> summary(
    String companyId, {
    String? branchId,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final queryParameters = <String, String>{};
    if (branchId != null) queryParameters['branch_id'] = branchId;
    String dateOnly(DateTime value) =>
        '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
    if (dateFrom != null) queryParameters['date_from'] = dateOnly(dateFrom);
    if (dateTo != null) queryParameters['date_to'] = dateOnly(dateTo);
    final query = queryParameters.isEmpty
        ? ''
        : '?${Uri(queryParameters: queryParameters).query}';
    final path = '/api/v1/companies/$companyId/reports/summary$query';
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

  Future<String> exportSummaryCsv(
    String companyId, {
    String? branchId,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final queryParameters = <String, String>{};
    if (branchId != null) queryParameters['branch_id'] = branchId;
    String dateOnly(DateTime value) =>
        '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
    if (dateFrom != null) queryParameters['date_from'] = dateOnly(dateFrom);
    if (dateTo != null) queryParameters['date_to'] = dateOnly(dateTo);
    final query = queryParameters.isEmpty
        ? ''
        : '?\${Uri(queryParameters: queryParameters).query}';
    return _api.getText(
      '/api/v1/companies/$companyId/reports/summary.csv$query',
    );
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
}
