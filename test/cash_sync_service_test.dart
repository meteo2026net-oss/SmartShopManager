import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/cash_sync_service.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

void main() {
  group('isPermanentCashSyncFailure', () {
    test('treats malformed and unsupported local operations as permanent', () {
      expect(isPermanentCashSyncFailure(const FormatException('bad quantity')), isTrue);
      expect(isPermanentCashSyncFailure(UnsupportedError('unsupported operation')), isTrue);
    });

    test('treats rejected business and authorization responses as permanent', () {
      for (final status in [400, 403, 409, 422]) {
        expect(
          isPermanentCashSyncFailure(ApiException(status, 'rejected')),
          isTrue,
        );
      }
    });

    test('keeps transient server and network errors retryable', () {
      for (final status in [401, 408, 429, 500, 502, 503]) {
        expect(
          isPermanentCashSyncFailure(ApiException(status, 'temporary')),
          isFalse,
        );
      }
      expect(isPermanentCashSyncFailure(StateError('database temporarily busy')), isFalse);
    });
  });
}
