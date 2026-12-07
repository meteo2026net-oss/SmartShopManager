// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/sync_queue_status_card.dart';

void main() {
  testWidgets('shows company sync queue counts and dead-letter warning', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SyncQueueStatusCard(
            companyId: 'company-1',
            onSync: () async {},
            loadSummary: (companyId) async {
              expect(companyId, 'company-1');
              return {
                'pending': 2,
                'sending': 1,
                'retry': 3,
                'dead': 3,
                'dead:sale': 2,
                'dead:expense': 1,
                'synced': 12,
              };
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('حالة المزامنة دون اتصال'), findsOneWidget);
    expect(find.text('بانتظار الإرسال: 2'), findsOneWidget);
    expect(find.text('قيد الإرسال: 1'), findsOneWidget);
    expect(find.text('إعادة محاولة: 3'), findsOneWidget);
    expect(find.text('مكتملة: 12'), findsOneWidget);
    expect(find.text('تحتاج مراجعة: 3'), findsOneWidget);
    expect(find.text('مبيعات: 2'), findsOneWidget);
    expect(find.text('مصروفات: 1'), findsOneWidget);
    expect(find.textContaining('استنفاد المحاولات'), findsOneWidget);
  });

  testWidgets('manual sync refreshes the displayed queue summary', (tester) async {
    var syncCalls = 0;
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SyncQueueStatusCard(
            companyId: 'company-2',
            onSync: () async {
              syncCalls++;
            },
            loadSummary: (companyId) async {
              loads++;
              return {
                'pending': loads == 1 ? 1 : 0,
                'sending': 0,
                'retry': 0,
                'dead': 0,
                'synced': loads == 1 ? 4 : 5,
              };
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('مزامنة الآن'));
    await tester.pumpAndSettle();

    expect(syncCalls, 1);
    expect(find.text('بانتظار الإرسال: 0'), findsOneWidget);
    expect(find.text('مكتملة: 5'), findsOneWidget);
  });
}
