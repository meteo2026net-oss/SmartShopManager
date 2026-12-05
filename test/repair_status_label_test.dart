import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/models/repair_order.dart';
import 'package:smart_shop_manager/features/repairs/repair_status_label.dart';

void main() {
  test('provides an Arabic label for every repair status', () {
    for (final status in RepairStatus.values) {
      expect(repairStatusLabel(status), isNotEmpty);
    }
  });

  test('distinguishes received and delivered states', () {
    expect(
      repairStatusLabel(RepairStatus.received),
      isNot(repairStatusLabel(RepairStatus.delivered)),
    );
  });
}
