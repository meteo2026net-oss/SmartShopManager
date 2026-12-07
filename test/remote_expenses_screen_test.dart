// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/database/local_expenses_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/expenses/expenses_repository.dart';
import 'package:smart_shop_manager/features/expenses/remote_expenses_screen.dart';

void main() {
  testWidgets('expense history loads another page and deduplicates overlapping rows', (tester) async {
    final repository = _FakeExpensesRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteExpensesScreen(
        companyId: 'company-1',
        currencyCode: 'USD',
        repository: repository,
        loadBranches: () async => [
          {'id': 'branch-a', 'name': 'فرع أ'},
        ],
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('تحميل المزيد من المصروفات'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تحميل المزيد من المصروفات'));
    await tester.pumpAndSettle();

    expect(find.textContaining('EXP-50'), findsOneWidget);
    expect(find.textContaining('EXP-49'), findsOneWidget);
    expect(repository.requests, contains((limit: 50, offset: 50)));
  });

  testWidgets('expense history refresh restarts from the first page', (tester) async {
    final repository = _FakeExpensesRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteExpensesScreen(
        companyId: 'company-1',
        currencyCode: 'USD',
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

class _FakeExpensesRepository extends ExpensesRepository {
  _FakeExpensesRepository()
      : super(
          ApiClient(
            baseUrl: 'https://api.example.test',
            client: MockClient((_) async => http.Response('{}', 200)),
          ),
          local: _EmptyExpensesStore(),
        );

  final requests = <({int limit, int offset})>[];

  @override
  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    requests.add((limit: limit, offset: offset));
    if (offset == 0) {
      return List.generate(50, (index) => _expense(index));
    }
    if (offset == 50) {
      return [_expense(49), _expense(50)];
    }
    return [];
  }

  Map<String, dynamic> _expense(int index) => {
        'id': 'expense-$index',
        'category': 'EXP-$index',
        'description': 'Expense $index',
        'amount_minor': 1250,
        'payment_method': 'cash',
        'sync_state': 'synced',
        'created_at': '2026-12-07T10:00:00Z',
      };
}

class _EmptyExpensesStore implements ExpensesLocalStore {
  @override
  Future<Map<String, dynamic>> create({
    required String companyId,
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) async => throw UnimplementedError();

  @override
  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 500,
    int offset = 0,
  }) async => [];

  @override
  Future<void> cacheRemote(Map<String, dynamic> expense, String companyId) async {}
}
