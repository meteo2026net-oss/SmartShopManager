import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/models/stock_transfer.dart';
import 'package:smart_shop_manager/features/inventory/stock_transfer_policy.dart';

void main() {
  group('stock transfer lifecycle', () {
    test('requires approval before dispatch', () {
      expect(
        canTransitionTransfer(
          StockTransferStatus.draft,
          StockTransferStatus.dispatched,
        ),
        isFalse,
      );
      expect(
        canTransitionTransfer(
          StockTransferStatus.approved,
          StockTransferStatus.dispatched,
        ),
        isTrue,
      );
    });

    test('received transfer is terminal', () {
      expect(
        canTransitionTransfer(
          StockTransferStatus.received,
          StockTransferStatus.cancelled,
        ),
        isFalse,
      );
    });

    test('validates received quantities against sent quantities', () {
      expect(
        isValidTransferLine(
          const StockTransferLine(productId: 'p1', quantitySent: 4, quantityReceived: 3),
        ),
        isTrue,
      );
      expect(
        isValidTransferLine(
          const StockTransferLine(productId: 'p1', quantitySent: 4, quantityReceived: 5),
        ),
        isFalse,
      );
    });
  });
}
