// ignore_for_file: deprecated_member_use, require_trailing_commas

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/features/commerce/remote_operations_repository.dart';
import 'package:smart_shop_manager/features/commerce/remote_operations_screen.dart';

void main() {
  testWidgets('inventory movement history loads the next page', (tester) async {
    final repository = _FakeRemoteOperationsRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteOperationsScreen(
        companyId: 'company-1',
        currencyCode: 'USD',
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('المخزون').first);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.textContaining('حركة 49'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('حركة 49'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('تحميل المزيد من الحركات'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تحميل المزيد من الحركات'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.textContaining('حركة 50'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('حركة 50'), findsOneWidget);
    expect(repository.movementRequests, contains(
      (limit: 50, offset: 50, warehouseId: null, productId: null),
    ));
  });

  testWidgets('sales history loads another page on demand', (tester) async {
    final repository = _FakeRemoteOperationsRepository();
    await tester.pumpWidget(MaterialApp(home: RemoteOperationsScreen(
      companyId: 'company-1',
      currencyCode: 'USD',
      repository: repository,
    )));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('تحميل المزيد من المبيعات'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تحميل المزيد من المبيعات'));
    await tester.pumpAndSettle();

    expect(find.text('INV-50'), findsOneWidget);
    expect(repository.salesRequests, contains((limit: 50, offset: 50)));
  });

  testWidgets('purchase history loads another page on demand', (tester) async {
    final repository = _FakeRemoteOperationsRepository();
    await tester.pumpWidget(MaterialApp(home: RemoteOperationsScreen(
      companyId: 'company-1',
      currencyCode: 'USD',
      repository: repository,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('المشتريات').first);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('تحميل المزيد من المشتريات'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('تحميل المزيد من المشتريات'));
    await tester.pumpAndSettle();

    expect(find.text('PO-50'), findsOneWidget);
    expect(repository.purchaseRequests, contains((limit: 50, offset: 50)));
  });

  testWidgets('inventory movement filters restart pagination with selected warehouse', (tester) async {
    final repository = _FakeRemoteOperationsRepository();
    await tester.pumpWidget(MaterialApp(
      home: RemoteOperationsScreen(
        companyId: 'company-1',
        currencyCode: 'USD',
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('المخزون').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('كل المستودعات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مستودع أ').last);
    await tester.pumpAndSettle();

    expect(repository.movementRequests.last, (
      limit: 50,
      offset: 0,
      warehouseId: 'warehouse-a',
      productId: null,
    ));
  });
}

class _FakeRemoteOperationsRepository extends RemoteOperationsRepository {
  _FakeRemoteOperationsRepository()
      : super(ApiClient(
          baseUrl: 'https://api.example.test',
          client: MockClient((_) async => http.Response('{}', 200)),
        ));

  final movementRequests = <
      ({int limit, int offset, String? warehouseId, String? productId})>[];
  final salesRequests = <({int limit, int offset})>[];
  final purchaseRequests = <({int limit, int offset})>[];

  @override
  Future<List<Map<String, dynamic>>> branches(String companyId) async => [
        {'id': 'branch-a', 'name': 'فرع أ'},
      ];

  @override
  Future<List<Map<String, dynamic>>> products(String companyId) async => [
        {'id': 'product-a', 'name': 'منتج أ'},
      ];

  @override
  Future<List<Map<String, dynamic>>> sales(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    salesRequests.add((limit: limit, offset: offset));
    return List.generate(50, (index) {
      final number = offset + index;
      return {
        'id': 'sale-$number',
        'invoice_number': 'INV-$number',
        'status': 'paid',
        'paid_minor': 100,
        'total_minor': 100,
      };
    });
  }

  @override
  Future<List<Map<String, dynamic>>> purchases(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    purchaseRequests.add((limit: limit, offset: offset));
    return List.generate(50, (index) {
      final number = offset + index;
      return {
        'id': 'purchase-$number',
        'order_number': 'PO-$number',
        'supplier_name': 'Supplier',
        'status': 'received',
      };
    });
  }

  @override
  Future<List<Map<String, dynamic>>> stock(String companyId) async => [];

  @override
  Future<List<Map<String, dynamic>>> allWarehouses(String companyId) async => [
        {'id': 'warehouse-a', 'name': 'مستودع أ', 'branch_id': 'branch-a'},
      ];

  @override
  Future<Map<String, int>> pendingPaymentTotals(String companyId) async => {};

  @override
  Future<List<Map<String, dynamic>>> stockMovements(
    String companyId, {
    String? warehouseId,
    String? productId,
    int limit = 100,
    int offset = 0,
  }) async {
    movementRequests.add((
      limit: limit,
      offset: offset,
      warehouseId: warehouseId,
      productId: productId,
    ));
    if (offset == 0) {
      return List.generate(
        50,
        (index) => {
          'id': 'movement-$index',
          'product_name': 'حركة $index',
          'sku': 'SKU-$index',
          'warehouse_name': 'مستودع أ',
          'movement_type': 'receipt',
          'quantity_delta': 1,
          'created_at': '2026-12-07T00:00:00Z',
        },
      );
    }
    if (offset == 50) {
      return [
        {
          'id': 'movement-49',
          'product_name': 'حركة 49',
          'sku': 'SKU-49',
          'warehouse_name': 'مستودع أ',
          'movement_type': 'receipt',
          'quantity_delta': 1,
          'created_at': '2026-12-07T00:00:00Z',
        },
        {
          'id': 'movement-50',
          'product_name': 'حركة 50',
          'sku': 'SKU-50',
          'warehouse_name': 'مستودع أ',
          'movement_type': 'receipt',
          'quantity_delta': 1,
          'created_at': '2026-12-07T00:01:00Z',
        },
      ];
    }
    return [];
  }
}
