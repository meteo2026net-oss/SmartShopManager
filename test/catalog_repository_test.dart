// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/catalog/catalog_repository.dart';

void main() {
  test('CatalogRepository serves the last product snapshot while offline', () async {
    final mock = MockClient((request) async => http.Response(
      jsonEncode({'items': [
        {'id': 'product-cached', 'name': 'Cached product'}
      ]}), 200));
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    String? savedKey;
    Object? savedPayload;
    final repository = CatalogRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        expect(companyId, 'company-1');
        savedKey = key;
        savedPayload = payload;
      },
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );

    final live = await repository.products('company-1');
    expect(live.single['id'], 'product-cached');
    expect(savedPayload, isA<List<Map<String, dynamic>>>());
    api.close();

    final offlineApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => throw Exception('offline')),
    );
    final offlineRepository = CatalogRepository(
      offlineApi,
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );
    final cached = await offlineRepository.products('company-1');
    expect(cached.single['name'], 'Cached product');
    offlineApi.close();
  });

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
  test('CatalogRepository returns live products when cache storage fails', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({'items': [{'id': 'product-live', 'name': 'Live product'}]}),
        200,
      )),
    );
    final repository = CatalogRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        throw StateError('local database unavailable');
      },
    );

    final products = await repository.products('company-1');

    expect(products.single['id'], 'product-live');
    api.close();
  });


  test('CatalogRepository archives product and removes it from cached list', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/companies/company-1/products/product-1');
      expect(request.headers['idempotency-key'], isNotEmpty);
      expect(jsonDecode(request.body), {'is_active': false});
      return http.Response(jsonEncode({'id': 'product-1', 'is_active': false}), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    Object? cache;
    final repository = CatalogRepository(
      api,
      cacheReader: (_) async => cache,
      cacheWriter: (companyId, key, payload) async { cache = payload; },
    );
    cache = [
      {'id': 'product-1', 'name': 'Archived item'},
      {'id': 'product-2', 'name': 'Active item'},
    ];

    final result = await repository.archiveProduct('company-1', productId: 'product-1');

    expect(result['is_active'], false);
    expect((cache as List).single['id'], 'product-2');
    api.close();
  });

}
