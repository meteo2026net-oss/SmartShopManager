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
}
