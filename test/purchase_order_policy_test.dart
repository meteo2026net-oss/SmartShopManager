import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/features/purchases/purchase_order_policy.dart';

void main() {
  group('purchase order receiving policy', () {
    test('only ordered and partially received orders accept receipts', () {
      expect(canReceivePurchaseOrderStatus('ordered'), isTrue);
      expect(canReceivePurchaseOrderStatus('partially_received'), isTrue);
      expect(canReceivePurchaseOrderStatus('received'), isFalse);
      expect(canReceivePurchaseOrderStatus('cancelled'), isFalse);
    });

    test('rejects zero, negative, and over-receipt quantities', () {
      expect(
        isValidPurchaseReceipt(
          quantityOrdered: 5,
          quantityAlreadyReceived: 2,
          quantityReceivedNow: 3,
        ),
        isTrue,
      );
      expect(
        isValidPurchaseReceipt(
          quantityOrdered: 5,
          quantityAlreadyReceived: 2,
          quantityReceivedNow: 4,
        ),
        isFalse,
      );
      expect(
        isValidPurchaseReceipt(
          quantityOrdered: 5,
          quantityAlreadyReceived: 0,
          quantityReceivedNow: 0,
        ),
        isFalse,
      );
    });

    test('moves order to partial then fully received', () {
      expect(
        resolvePurchaseOrderStatus(
          allLinesReceived: false,
          anyLineReceived: true,
          currentStatus: 'ordered',
        ),
        'partially_received',
      );
      expect(
        resolvePurchaseOrderStatus(
          allLinesReceived: true,
          anyLineReceived: true,
          currentStatus: 'partially_received',
        ),
        'received',
      );
    });
  });
}
