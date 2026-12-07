// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:smart_shop_manager/core/database/app_database.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class CatalogRepository {
  static const _uuid = Uuid();
  CatalogRepository(
    this._api, {
    Future<void> Function(String companyId, String key, Object payload)? cacheWriter,
    Future<Object?> Function(String key)? cacheReader,
  })  : _cacheWriter = cacheWriter,
        _cacheReader = cacheReader;

  final ApiClient _api;
  final Future<void> Function(String companyId, String key, Object payload)? _cacheWriter;
  final Future<Object?> Function(String key)? _cacheReader;

  Future<List<Map<String, dynamic>>> products(String companyId) async {
    final path = '/api/v1/companies/$companyId/products';
    final key = '$companyId|$path';
    try {
      final response = await _api.get(path);
      final items = response['items'];
      final result = items is! List
          ? const <Map<String, dynamic>>[]
          : items.whereType<Map<String, dynamic>>().toList(growable: false);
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
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Object?> _readCache(String key) async {
    final reader = _cacheReader;
    if (reader != null) return reader(key);
    final db = await AppDatabase.instance.database;
    final rows = await db.query('api_response_cache',
      columns: ['payload_json'], where: 'cache_key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['payload_json']! as String) as Object;
  }


  Future<Map<String, dynamic>> archiveProduct(
    String companyId, {
    required String productId,
  }) async {
    final response = await _api.patch(
      '/api/v1/companies/$companyId/products/$productId',
      idempotencyKey: _uuid.v4(),
      body: {'is_active': false},
    );
    final path = '/api/v1/companies/$companyId/products';
    final key = '$companyId|$path';
    try {
      final cached = await _readCache(key);
      if (cached is List) {
        final remaining = cached
            .whereType<Map>()
            .where((item) => item['id'] != productId)
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
        await _storeCache(companyId, key, remaining);
      }
    } catch (_) {
      // A cache maintenance failure must not undo a successful server update.
    }
    return response;
  }

  Future<Map<String, dynamic>> createProduct(
    String companyId, {
    required String sku,
    required String name,
    String? barcode,
    required int unitPriceMinor,
    required int costPriceMinor,
  }) => _api.post('/api/v1/companies/$companyId/products', body: {
        'sku': sku,
        'name': name,
        'barcode': barcode,
        'unit_price_minor': unitPriceMinor,
        'cost_price_minor': costPriceMinor,
      });
}
