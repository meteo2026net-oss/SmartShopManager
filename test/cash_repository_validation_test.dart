import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/cash_repository.dart';

void main() {
  group('cash repository validation', () {
    final repository = CashRepository();

    test('rejects unsupported account types before database access', () async {
      await expectLater(
        repository.createAccount(
          id: 'account-1', companyId: 'company-1', branchId: 'branch-1',
          name: 'Till', accountType: 'crypto', currencyCode: 'USD',
        ),
        throwsArgumentError,
      );
    });

    test('rejects malformed currency codes before database access', () async {
      await expectLater(
        repository.createAccount(
          id: 'account-1', companyId: 'company-1', branchId: 'branch-1',
          name: 'Till', accountType: 'cash', currencyCode: 'US',
        ),
        throwsArgumentError,
      );
    });

    test('rejects negative opening balance before database access', () async {
      await expectLater(
        repository.createAccount(
          id: 'account-1', companyId: 'company-1', branchId: 'branch-1',
          name: 'Till', accountType: 'cash', currencyCode: 'USD',
          openingBalanceMinor: -1,
        ),
        throwsArgumentError,
      );
    });

    test('rejects zero or negative transaction amounts before database access', () async {
      await expectLater(
        repository.recordTransaction(
          id: 'tx-1', companyId: 'company-1', branchId: 'branch-1',
          accountId: 'account-1', direction: 'in', category: 'Sale',
          amountMinor: 0, currencyCode: 'USD',
        ),
        throwsArgumentError,
      );
    });

    test('rejects unsupported transaction directions before database access', () async {
      await expectLater(
        repository.recordTransaction(
          id: 'tx-1', companyId: 'company-1', branchId: 'branch-1',
          accountId: 'account-1', direction: 'sideways', category: 'Sale',
          amountMinor: 100, currencyCode: 'USD',
        ),
        throwsArgumentError,
      );
    });
  });
}
