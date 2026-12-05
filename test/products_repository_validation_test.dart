import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/products_repository.dart';

void main() {
  group('product input validation', () {
    test('rejects a blank SKU before accessing the database', () async {
      final repository = ProductsRepository();
      await expectLater(
        repository.create(const ProductDraft(
          id: 'product-1',
          companyId: 'company-1',
          sku: ' ',
          name: 'Phone',
          unitPriceMinor: 100,
          costPriceMinor: 50,
        )),
        throwsArgumentError,
      );
    });

    test('rejects negative prices before accessing the database', () async {
      final repository = ProductsRepository();
      await expectLater(
        repository.create(const ProductDraft(
          id: 'product-2',
          companyId: 'company-1',
          sku: 'PHONE-2',
          name: 'Phone',
          unitPriceMinor: -1,
          costPriceMinor: 50,
        )),
        throwsArgumentError,
      );
    });
  });
}
