// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/core/security/session_store.dart';
import 'package:smart_shop_manager/features/auth/auth_repository.dart';
import 'package:smart_shop_manager/features/auth/auth_screen.dart';

class TestSessionStore implements SessionStore {
  String? token;

  @override
  Future<String?> readAccessToken() async => token;

  @override
  Future<void> saveAccessToken(String value) async => token = value;

  @override
  Future<void> clear() async => token = null;
}

void main() {
  testWidgets('login form validates required fields', (tester) async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final auth = AuthRepository(api: api, sessionStore: TestSessionStore());
    await tester.pumpWidget(
      MaterialApp(home: AuthScreen(auth: auth, onAuthenticated: () {})),
    );

    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();

    expect(find.text('هذا الحقل مطلوب'), findsNWidgets(2));
    api.close();
  });

  testWidgets('login form stores token and invokes authenticated callback', (tester) async {
    final session = TestSessionStore();
    final mock = MockClient((request) async {
      expect(request.url.path, '/api/v1/auth/token');
      return http.Response(
        jsonEncode({'access_token': 'screen-token'}),
        200,
      );
    });
    final api = ApiClient(baseUrl: 'https://api.example.test', client: mock);
    final auth = AuthRepository(api: api, sessionStore: session);
    var authenticated = false;

    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(
          auth: auth,
          onAuthenticated: () => authenticated = true,
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).at(0), 'owner@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'correct-password');
    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();

    expect(authenticated, isTrue);
    expect(session.token, 'screen-token');
    api.close();
  });

  testWidgets('registration mode exposes company and owner fields', (tester) async {
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final auth = AuthRepository(api: api, sessionStore: TestSessionStore());
    await tester.pumpWidget(
      MaterialApp(home: AuthScreen(auth: auth, onAuthenticated: () {})),
    );

    await tester.tap(find.text('ليس لديك حساب؟ إنشاء حساب جديد'));
    await tester.pumpAndSettle();

    expect(find.text('اسم صاحب الحساب'), findsOneWidget);
    expect(find.text('اسم المتجر أو الشركة'), findsOneWidget);
    expect(find.text('إنشاء الحساب'), findsOneWidget);
    api.close();
  });
}
