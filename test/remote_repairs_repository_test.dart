// ignore_for_file: require_trailing_commas

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/repairs/remote_repairs_repository.dart';

void main() {
  test('RemoteRepairsRepository requests a bounded repair history page', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/companies/company-1/repairs');
      expect(request.url.queryParameters, {'limit': '25', 'offset': '50'});
      return http.Response(
        '[{"id":"repair-51","ticket_number":"REP-51"}]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final repository = RemoteRepairsRepository(
      ApiClient(baseUrl: 'https://example.test', client: client),
    );

    final rows = await repository.list('company-1', limit: 25, offset: 50);

    expect(rows.single['id'], 'repair-51');
  });

  test('RemoteRepairsRepository rejects invalid pagination bounds', () async {
    final repository = RemoteRepairsRepository(
      ApiClient(
        baseUrl: 'https://example.test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
    );

    await expectLater(
      repository.list('company-1', limit: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.list('company-1', limit: 251),
      throwsArgumentError,
    );
    await expectLater(
      repository.list('company-1', offset: -1),
      throwsArgumentError,
    );
  });
}
