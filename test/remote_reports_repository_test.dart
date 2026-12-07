// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/reports/remote_reports_repository.dart';

void main() {
  test('RemoteReportsRepository caches summaries and serves them offline', () async {
    final mock = MockClient((request) async =>
        http.Response(jsonEncode({'sales_count': 7, 'sales_due_minor': 4500}), 200));
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    String? savedKey;
    Object? savedPayload;
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        expect(companyId, 'company-1');
        savedKey = key;
        savedPayload = payload;
      },
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );

    final live = await repository.summary('company-1');
    expect(live['sales_count'], 7);
    expect(savedPayload, isA<Map<String, dynamic>>());
    api.close();

    final offlineApi = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => throw Exception('offline')),
    );
    final offlineRepository = RemoteReportsRepository(
      offlineApi,
      cacheReader: (key) async => key == savedKey ? savedPayload : null,
    );
    final cached = await offlineRepository.summary('company-1');
    expect(cached['sales_due_minor'], 4500);
    offlineApi.close();
  });

  test('RemoteReportsRepository loads company-wide live summary', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/companies/company-1/reports/summary');
      return http.Response(jsonEncode({
        'sales_count': 3,
        'sales_total_minor': 12000,
        'sales_paid_minor': 9000,
        'sales_due_minor': 3000,
        'expenses_count': 2,
        'expenses_total_minor': 2500,
        'purchase_orders_count': 1,
        'stock_units_net': 14,
        'active_repairs_count': 2,
      }), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {},
      cacheReader: (key) async => null,
    );
    final summary = await repository.summary('company-1');
    expect(summary['sales_due_minor'], 3000);
    expect(summary['expenses_total_minor'], 2500);
    api.close();
  });

  test('RemoteReportsRepository scopes summary to requested branch', () async {
    final mock = MockClient((request) async {
      expect(request.url.queryParameters['branch_id'], 'branch-1');
      return http.Response(jsonEncode({'sales_count': 1}), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {},
      cacheReader: (key) async => null,
    );
    final summary = await repository.summary('company-1', branchId: 'branch-1');
    expect(summary['sales_count'], 1);
    api.close();
  });
  test('RemoteReportsRepository returns live summary when cache storage fails', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({'sales_count': 12}),
        200,
      )),
    );
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        throw StateError('local database unavailable');
      },
    );

    final summary = await repository.summary('company-1');

    expect(summary['sales_count'], 12);
    api.close();
  });

  test('RemoteReportsRepository keeps branch summaries in separate cache entries', () async {
    final saved = <String, Object>{};
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async => http.Response(
        jsonEncode({
          'branch_id': request.url.queryParameters['branch_id'],
          'sales_count': request.url.queryParameters['branch_id'] == 'branch-a' ? 4 : 9,
        }),
        200,
      )),
    );
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {
        saved[key] = payload;
      },
      cacheReader: (key) async => saved[key],
    );

    final first = await repository.summary('company-1', branchId: 'branch-a');
    final second = await repository.summary('company-1', branchId: 'branch-b');

    expect(first['sales_count'], 4);
    expect(second['sales_count'], 9);
    expect(saved.keys, hasLength(2));
    expect(saved.keys.any((key) => key.contains('branch-a')), isTrue);
    expect(saved.keys.any((key) => key.contains('branch-b')), isTrue);
    api.close();
  });


  test('RemoteReportsRepository sends inclusive date range filters', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        expect(request.url.queryParameters['branch_id'], 'branch-1');
        expect(request.url.queryParameters['date_from'], '2026-12-01');
        expect(request.url.queryParameters['date_to'], '2026-12-07');
        return http.Response(jsonEncode({'sales_count': 2}), 200);
      }),
    );
    final repository = RemoteReportsRepository(
      api,
      cacheWriter: (companyId, key, payload) async {},
      cacheReader: (key) async => null,
    );

    final summary = await repository.summary(
      'company-1',
      branchId: 'branch-1',
      dateFrom: DateTime(2026, 12, 1),
      dateTo: DateTime(2026, 12, 7),
    );

    expect(summary['sales_count'], 2);
    api.close();
  });

  test('RemoteReportsRepository exports CSV using the selected date range', () async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      tokenProvider: () async => 'csv-token',
      client: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer csv-token');
        expect(request.headers['accept'], 'text/csv');
        expect(request.url.path, '/api/v1/companies/company-1/reports/summary.csv');
        expect(request.url.queryParameters['branch_id'], 'branch-1');
        expect(request.url.queryParameters['date_from'], '2026-12-01');
        expect(request.url.queryParameters['date_to'], '2026-12-07');
        return http.Response.bytes(utf8.encode('\uFEFFالمؤشر,القيمة\nإجمالي المبيعات,2500'), 200, headers: {'content-type': 'text/csv; charset=utf-8'});
      }),
    );
    final repository = RemoteReportsRepository(api);

    final csv = await repository.exportSummaryCsv(
      'company-1',
      branchId: 'branch-1',
      dateFrom: DateTime(2026, 12, 1),
      dateTo: DateTime(2026, 12, 7),
    );

    expect(csv, contains('إجمالي المبيعات'));
    expect(csv, contains('2500'));
    api.close();
  });

}
