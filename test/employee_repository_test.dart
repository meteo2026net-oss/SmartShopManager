// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/employees/employee_repository.dart';

void main() {
  test('EmployeeRepository reads the raw member list returned by API', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/companies/company-1/members');
      return http.Response(jsonEncode([
        {
          'membership_id': 'membership-1',
          'email': 'staff@example.com',
          'role': 'cashier',
          'is_active': true,
        },
      ]), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = EmployeeRepository(api);

    final members = await repository.list('company-1');

    expect(members, hasLength(1));
    expect(members.single['membership_id'], 'membership-1');
    expect(members.single['is_active'], isTrue);
    api.close();
  });

  test('EmployeeRepository sends activation changes to scoped endpoint', () async {
    final mock = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/api/v1/companies/company-1/members/membership-1/active',
      );
      expect(jsonDecode(request.body), {'is_active': false});
      return http.Response(jsonEncode({
        'membership_id': 'membership-1',
        'user_id': 'user-1',
        'is_active': false,
      }), 200);
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final repository = EmployeeRepository(api);

    final result = await repository.updateActive(
      'company-1',
      'membership-1',
      isActive: false,
    );

    expect(result['is_active'], isFalse);
    api.close();
  });
}
