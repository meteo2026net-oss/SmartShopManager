import 'package:smart_shop_manager/core/network/api_client.dart';

/// Company-scoped double-entry accounting operations. Amounts use minor units.
class AccountingRepository {
  AccountingRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> accounts(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/accounting/accounts');
    return _items(response);
  }

  Future<Map<String, dynamic>> createAccount(
    String companyId, {
    required String code,
    required String name,
    required String accountType,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/accounting/accounts',
      body: {
        'code': code.trim(),
        'name': name.trim(),
        'account_type': accountType,
      },
    );
  }

  Future<List<Map<String, dynamic>>> journalEntries(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/accounting/journal');
    return _items(response);
  }

  Future<Map<String, dynamic>> journalEntryDetails(
    String companyId,
    String entryId,
  ) {
    return _api.get(
      '/api/v1/companies/$companyId/accounting/journal/$entryId',
    );
  }

  Future<Map<String, dynamic>> postJournalEntry(
    String companyId, {
    required String entryNumber,
    required String description,
    required List<Map<String, dynamic>> lines,
    String? reference,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/accounting/journal',
      body: {
        'entry_number': entryNumber.trim(),
        'description': description.trim(),
        'reference': reference,
        'lines': lines,
      },
    );
  }

  Future<Map<String, dynamic>> reverseJournalEntry(
    String companyId, {
    required String entryId,
    required String reversalEntryNumber,
    required String reason,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/accounting/journal/$entryId/reverse',
      body: {
        'reversal_entry_number': reversalEntryNumber.trim(),
        'reason': reason.trim(),
      },
    );
  }

  Future<List<Map<String, dynamic>>> accountingPeriods(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/accounting/periods');
    return _items(response);
  }

  Future<Map<String, dynamic>> closeAccountingPeriod(
    String companyId, {
    required String startsOn,
    required String endsOn,
    required String reason,
  }) {
    return _api.post(
      '/api/v1/companies/$companyId/accounting/periods/close',
      body: {
        'starts_on': startsOn,
        'ends_on': endsOn,
        'reason': reason.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> trialBalance(String companyId) {
    return _api.get('/api/v1/companies/$companyId/accounting/trial-balance');
  }

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
