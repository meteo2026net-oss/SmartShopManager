// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/catalog/catalog_repository.dart';

void main() {
  test('CatalogRepository creates product with price and barcode fields', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/companies/company-1/products');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['sku'], 'SKU-100');
      expect(body['barcode'], '5012345678900');
      expect(body['unit_price_minor'], 1299);
      expect(body['cost_price_minor'], 800);
      return http.Response(
        jsonEncode({
          'id': 'product-1',
          'sku': 'SKU-100',
          'name': 'Sample product',
        }),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = CatalogRepository(api);

    final result = await repository.createProduct(
      'company-1',
      sku: 'SKU-100',
      name: 'Sample product',
      barcode: '5012345678900',
      unitPriceMinor: 1299,
      costPriceMinor: 800,
    );

    expect(result['id'], 'product-1');
    api.close();
  });
}
