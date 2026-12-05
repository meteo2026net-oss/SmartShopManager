import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/main.dart';

void main() {
  testWidgets('shows the Arabic store dashboard and core modules', (tester) async {
    await tester.pumpWidget(const SmartShopManagerApp());

    expect(find.text('إدارة المتجر'), findsOneWidget);
    expect(find.text('نقطة البيع'), findsOneWidget);
    expect(find.text('المخزون'), findsOneWidget);
    expect(find.text('الصيانة'), findsOneWidget);
    expect(find.text('الفروع'), findsOneWidget);
  });

  testWidgets('opens the inventory module from the dashboard', (tester) async {
    await tester.pumpWidget(const SmartShopManagerApp());

    await tester.tap(find.text('المخزون'));
    await tester.pumpAndSettle();

    expect(find.text('هاتف ذكي تجريبي'), findsOneWidget);
    expect(find.text('بيئة تجريبية'), findsOneWidget);
  });

  testWidgets('updates the point-of-sale cart counter', (tester) async {
    await tester.pumpWidget(const SmartShopManagerApp());

    await tester.tap(find.text('نقطة البيع'));
    await tester.pumpAndSettle();
    expect(find.text('السلة الحالية: 0 عنصر'), findsOneWidget);

    await tester.tap(find.text('إضافة عنصر تجريبي'));
    await tester.pump();

    expect(find.text('السلة الحالية: 1 عنصر'), findsOneWidget);
  });
}
