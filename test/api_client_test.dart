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
}
