import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:smart_shop_manager/core/network/api_client.dart';

void main() {
  test(
    'ApiClient sends bearer token and JSON request body',
    () async {
      var requestCount = 0;
      final mock = MockClient((request) async {
        requestCount++;
        expect(request.method, 'POST');
        expect(request.headers['authorization'], 'Bearer test-token');
        expect(
          jsonDecode(request.body),
          {'name': 'Main branch', 'code': 'MAIN'},
        );
        return http.Response(jsonEncode({'id': 'branch-1'}), 201);
      });
      final client = ApiClient(
        baseUrl: 'https://api.example.test/api/v1/',
        client: mock,
        tokenProvider: () async => 'test-token',
      );

      final result = await client.post(
        'companies/company-1/branches',
        body: {'name': 'Main branch', 'code': 'MAIN'},
      );

      expect(requestCount, 1);
      expect(result['id'], 'branch-1');
      client.close();
    },
  );

  test(
    'ApiClient converts non-success responses into ApiException',
    () async {
      final mock = MockClient(
        (_) async => http.Response(
          jsonEncode({'detail': 'Company not found'}),
          404,
        ),
      );
      final client = ApiClient(
        baseUrl: 'https://api.example.test/api/v1/',
        client: mock,
      );

      await expectLater(
        client.get('companies'),
        throwsA(
          isA<ApiException>()
              .having((error) => error.statusCode, 'statusCode', 404)
              .having(
                (error) => error.message,
                'message',
                'Company not found',
              ),
        ),
      );
      client.close();
    },
  );


  test('ApiClient maps non-JSON gateway errors to ApiException', () async {
    final mock = MockClient(
      (_) async => http.Response(
        '<html><body>Bad Gateway</body></html>',
        502,
        headers: {'content-type': 'text/html'},
      ),
    );
    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      client: mock,
    );

    await expectLater(
      client.get('/api/v1/companies'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.statusCode, 'statusCode', 502)
            .having(
              (error) => error.message,
              'message',
              'Server returned a non-JSON error response',
            ),
      ),
    );
    client.close();
  });

  test('ApiClient supports authenticated PATCH JSON requests', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/companies/company-1/members/member-1/role');
      expect(request.headers['authorization'], 'Bearer staff-token');
      expect(jsonDecode(request.body), {'role': 'manager'});
      return http.Response(jsonEncode({'membership_id': 'member-1', 'role': 'manager'}), 200);
    });
    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      client: mock,
      tokenProvider: () async => 'staff-token',
    );
    final result = await client.patch(
      '/api/v1/companies/company-1/members/member-1/role',
      body: {'role': 'manager'},
    );
    expect(result['role'], 'manager');
    client.close();
  });

  test('ApiClient forwards a stable idempotency key on POST retries', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.headers['idempotency-key'], 'operation-123');
      expect(jsonDecode(request.body), {'quantity': 2});
      return http.Response(jsonEncode({'accepted': true}), 201);
    });
    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      client: mock,
    );
    final result = await client.post(
      '/api/v1/companies/company-1/stock/adjustments',
      body: {'quantity': 2},
      idempotencyKey: 'operation-123',
    );
    expect(result['accepted'], isTrue);
    client.close();
  });

  test('ApiClient downloads authenticated CSV text responses', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/companies/company-1/reports/summary.csv');
      expect(request.headers['accept'], 'text/csv');
      expect(request.headers['authorization'], 'Bearer report-token');
      return http.Response.bytes(utf8.encode('\uFEFFالمؤشر,القيمة\nإجمالي المبيعات,2500'), 200, headers: {'content-type': 'text/csv; charset=utf-8'});
    });
    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      client: mock,
      tokenProvider: () async => 'report-token',
    );

    final csv = await client.getText(
      '/api/v1/companies/company-1/reports/summary.csv',
    );

    expect(csv, contains('إجمالي المبيعات'));
    expect(csv, contains('2500'));
    client.close();
  });

  test('ApiClient accepts readiness only when API and database are ready', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/health/ready');
      return http.Response(
        jsonEncode({'status': 'ready', 'database': 'reachable'}),
        200,
      );
    });
    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      client: mock,
    );

    await expectLater(client.verifyReadiness(), completes);
    client.close();
  });

  test(
    'ApiClient rejects a reachable API whose database is not ready',
    () async {
      final mock = MockClient(
        (_) async => http.Response(
          jsonEncode({'status': 'starting', 'database': 'unavailable'}),
          200,
        ),
      );
      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        client: mock,
      );

      await expectLater(
        client.verifyReadiness(),
        throwsA(
          isA<ApiException>().having(
            (error) => error.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
      client.close();
    },
  );


}
