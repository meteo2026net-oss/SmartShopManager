// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/repairs/remote_repairs_repository.dart';
import 'package:smart_shop_manager/features/repairs/remote_repairs_screen.dart';

void main() {
  testWidgets('repair history loads another page and deduplicates overlapping rows', (tester) async {
    final repository = _FakeRemoteRepairsRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteRepairsScreen(
        companyId: 'company-1',
        repository: repository,
        loadBranches: () async => [
          {'id': 'branch-a', 'name': 'فرع أ'},
        ],
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('تحميل المزيد من طلبات الصيانة'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تحميل المزيد من طلبات الصيانة'));
    await tester.pumpAndSettle();

    expect(find.textContaining('REP-50'), findsOneWidget);
    expect(find.textContaining('REP-49'), findsOneWidget);
    expect(repository.requests, contains((limit: 50, offset: 50)));
  });

  testWidgets('repair history refresh restarts from the first page', (tester) async {
    final repository = _FakeRemoteRepairsRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteRepairsScreen(
        companyId: 'company-1',
        repository: repository,
        loadBranches: () async => [],
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();

    expect(repository.requests.take(2), [
      (limit: 50, offset: 0),
      (limit: 50, offset: 0),
    ]);
  });
}

class _FakeRemoteRepairsRepository extends RemoteRepairsRepository {
  _FakeRemoteRepairsRepository() : super(ApiClient(
    baseUrl: 'https://api.example.test',
    client: MockClient((_) async => http.Response('{}', 200)),
  ));

  final requests = <({int limit, int offset})>[];

  @override
  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    requests.add((limit: limit, offset: offset));
    if (offset == 0) {
      return List.generate(50, (index) => _repair(index));
    }
    if (offset == 50) {
      return [_repair(49), _repair(50)];
    }
    return [];
  }

  Map<String, dynamic> _repair(int index) => {
        'id': 'repair-$index',
        'ticket_number': 'REP-$index',
        'device_description': 'Device $index',
        'customer_name': 'Customer',
        'status': 'received',
      };
}

