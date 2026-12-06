// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/network/api_client.dart';

class CatalogRepository {
  CatalogRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> products(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/products');
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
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
