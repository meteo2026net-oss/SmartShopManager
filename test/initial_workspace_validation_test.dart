import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/store_repository.dart';

void main() {
  group('initial workspace validation', () {
    test('rejects a blank company name before opening the database', () async {
      await expectLater(
        StoreRepository().createInitialWorkspace(
          companyName: ' ',
          branchName: 'Main',
          branchCode: 'MAIN',
          warehouseName: 'Main warehouse',
          warehouseCode: 'MAIN-WH',
          currencyCode: 'USD',
        ),
        throwsArgumentError,
      );
    });

    test('rejects a currency code that is not three characters', () async {
      await expectLater(
        StoreRepository().createInitialWorkspace(
          companyName: 'Example Shop',
          branchName: 'Main',
          branchCode: 'MAIN',
          warehouseName: 'Main warehouse',
          warehouseCode: 'MAIN-WH',
          currencyCode: 'US',
        ),
        throwsArgumentError,
      );
    });
  });
}
