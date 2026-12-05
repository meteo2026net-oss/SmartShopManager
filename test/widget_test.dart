// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/main.dart';

void main() {
  testWidgets('shows the first-run workspace setup form in Arabic', (tester) async {
    await tester.pumpWidget(MaterialApp(home: OnboardingScreen(onCreated: () {})));

    expect(find.text('إعداد المتجر لأول مرة'), findsOneWidget);
    expect(find.text('اسم الشركة أو المتجر'), findsOneWidget);
    expect(find.text('اسم الفرع الأول'), findsOneWidget);
    expect(find.text('اسم المستودع الأول'), findsOneWidget);
    expect(find.text('رمز العملة (3 أحرف)'), findsOneWidget);
  });

  testWidgets('requires the workspace setup fields', (tester) async {
    await tester.pumpWidget(MaterialApp(home: OnboardingScreen(onCreated: () {})));

    expect(find.byType(TextFormField), findsNWidgets(6));
    await tester.scrollUntilVisible(
      find.text('إنشاء مساحة العمل'),
      200,
      scrollable: find.byWidgetPredicate(
        (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ).first,
    );
    await tester.tap(find.text('إنشاء مساحة العمل'));
    await tester.pumpAndSettle();

    expect(find.text('هذا الحقل مطلوب'), findsAtLeastNWidgets(1));
  });
}
