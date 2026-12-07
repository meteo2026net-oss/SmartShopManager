// ignore_for_file: require_trailing_commas

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/core/security/session_store.dart';
import 'package:smart_shop_manager/features/auth/auth_repository.dart';

class MemorySessionStore implements SessionStore {
  String? token;

  @override
  Future<String?> readAccessToken() async => token;

  @override
  Future<void> saveAccessToken(String value) async => token = value;

  @override
  Future<void> clear() async => token = null;
}

void main() {
  test('login persists the access token and logout clears it', () async {
    final session = MemorySessionStore();
    final mock = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/auth/token');
      expect(
        jsonDecode(request.body),
        {
          'email': 'owner@example.com',
          'password': 'correct-password',
        },
      );
      return http.Response(
        jsonEncode({
          'access_token': 'signed-access-token',
          'token_type': 'bearer',
          'expires_in': 1800,
        }),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final auth = AuthRepository(api: api, sessionStore: session);

    await auth.login(email: ' Owner@Example.com ', password: 'correct-password');
    expect(await auth.hasSession(), isTrue);
    expect(await session.readAccessToken(), 'signed-access-token');

    await auth.logout();
    expect(await auth.hasSession(), isFalse);
    api.close();
  });

  test('registration sends workspace details and persists returned token', () async {
    final session = MemorySessionStore();
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/auth/register');
      expect(
        jsonDecode(request.body),
        {
          'display_name': 'Store Owner',
          'email': 'owner@example.com',
          'password': 'correct-password',
          'company_name': 'Main Store',
          'base_currency': 'GBP',
          'organization_type': 'company',
          'business_activity': 'general',
        },
      );
      return http.Response(
        jsonEncode({'access_token': 'new-token'}),
        201,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final auth = AuthRepository(api: api, sessionStore: session);

    await auth.register(
      displayName: ' Store Owner ',
      email: 'Owner@Example.com',
      password: 'correct-password',
      companyName: ' Main Store ',
      organizationType: 'company',
      businessActivity: 'general',
    );
    expect(await session.readAccessToken(), 'new-token');
    api.close();
  });

  test('revokeAllSessions calls the API before clearing the local token', () async {
  final session = MemorySessionStore()..token = 'current-token';
  final mock = MockClient((request) async {
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/auth/revoke-sessions');
    expect(request.headers['Authorization'], 'Bearer current-token');
    return http.Response('', 204);
  });
  final api = ApiClient(
    baseUrl: 'https://api.example.test',
    client: mock,
    tokenProvider: session.readAccessToken,
  );
  final auth = AuthRepository(api: api, sessionStore: session);

  await auth.revokeAllSessions();

  expect(await session.readAccessToken(), isNull);
  api.close();
});

  test('revokeAllSessions preserves local session when server rejects request', () async {
  final session = MemorySessionStore()..token = 'current-token';
  final mock = MockClient((request) async => http.Response(
    jsonEncode({'detail': 'Session expired'}),
    401,
  ));
  final api = ApiClient(
    baseUrl: 'https://api.example.test',
    client: mock,
    tokenProvider: session.readAccessToken,
  );
  final auth = AuthRepository(api: api, sessionStore: session);

  await expectLater(auth.revokeAllSessions(), throwsA(isA<Exception>()));
  expect(await session.readAccessToken(), 'current-token');
  api.close();
});


  test('changePassword sends current credentials and replaces the stored token', () async {
  final session = MemorySessionStore()..token = 'old-token';
  final mock = MockClient((request) async {
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/auth/password/change');
    expect(request.headers['Authorization'], 'Bearer old-token');
    expect(
      jsonDecode(request.body),
      {
        'current_password': 'old-password',
        'new_password': 'new-password-2026',
      },
    );
    return http.Response(
      jsonEncode({'access_token': 'rotated-token', 'expires_in': 1800}),
      200,
    );
  });
  final api = ApiClient(
    baseUrl: 'https://api.example.test',
    client: mock,
    tokenProvider: session.readAccessToken,
  );
  final auth = AuthRepository(api: api, sessionStore: session);

  await auth.changePassword(
    currentPassword: 'old-password',
    newPassword: 'new-password-2026',
  );

  expect(await session.readAccessToken(), 'rotated-token');
  api.close();
});
}
