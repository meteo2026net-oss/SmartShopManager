// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/inventory/remote_stock_transfers_screen.dart';

void main() {
  testWidgets('remote stock transfers screen loads the empty state', (tester) async {
    final client = MockClient((request) async {
      expect(
        request.url.path,
        '/api/v1/companies/company-1/stock/transfers/lifecycle',
      );
      return http.Response('{"items":[]}', 200);
    });
    final api = ApiClient(
      baseUrl: 'https://api.example.test',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(
      home: RemoteStockTransfersScreen(
        companyId: 'company-1',
        api: api,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('تحويلات المخزون بين الفروع'), findsOneWidget);
    expect(find.text('لا توجد تحويلات مخزون حتى الآن'), findsOneWidget);
    expect(find.text('تحويل جديد'), findsOneWidget);
    api.close();
  });
}
