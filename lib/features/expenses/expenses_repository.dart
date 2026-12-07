import 'dart:async';

// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/database/local_expenses_repository.dart';
import 'package:smart_shop_manager/core/network/api_client.dart';

class ExpensesRepository {
  ExpensesRepository(
    this._api, {
    ExpensesLocalStore? local,
    Future<void> Function()? syncNow,
  })  : _local = local ?? LocalExpensesRepository(),
        _syncNow = syncNow;

  final ApiClient _api;
  final ExpensesLocalStore _local;
  final Future<void> Function()? _syncNow;

  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Expense page requires limit 1..250 and non-negative offset');
    }
    try {
      final localRows = await _local.list(companyId, limit: 10000, offset: 0);
      final pendingRows = localRows
          .where((row) => row['sync_state'] == 'pending')
          .toList(growable: false)
        ..sort((a, b) {
          final aDate = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0);
          final bDate = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0);
          final byDate = bDate.compareTo(aDate);
          if (byDate != 0) return byDate;
          return (b['id']?.toString() ?? '').compareTo(a['id']?.toString() ?? '');
        });

      // Pending offline rows form a stable prefix of the combined history.
      // Calculate both the local slice and the remaining remote page from the
      // caller's combined offset, rather than fetching a full remote page and
      // trimming it after the merge.
      final pendingPage = offset < pendingRows.length
          ? pendingRows.skip(offset).take(limit).toList(growable: true)
          : <Map<String, dynamic>>[];
      final remoteOffset = (offset - pendingRows.length).clamp(0, offset);
      final remoteLimit = limit - pendingPage.length;
      if (remoteLimit == 0) return pendingPage;

      final response = await _api.get(
        '/api/v1/companies/$companyId/expenses?limit=$remoteLimit&offset=$remoteOffset',
      );
      final items = response['items'];
      if (items is List) {
        final remoteRows = items
            .whereType<Map<String, dynamic>>()
            .map((item) => {
                  ...Map<String, dynamic>.from(item),
                  'sync_state': item['sync_state'] ?? 'synced',
                })
            .toList(growable: true);
        for (final item in remoteRows) {
          await _local.cacheRemote(item, companyId);
        }
        final pendingIds = pendingRows.map((row) => row['id']).toSet();
        pendingPage.addAll(
          remoteRows.where((row) => !pendingIds.contains(row['id'])),
        );
        return pendingPage;
      }
    } catch (_) {
      // The local ledger remains available while offline or during API outages.
    }
    return _local.list(companyId, limit: limit, offset: offset);
  }

  Future<Map<String, dynamic>> create(
    String companyId, {
    required String category,
    required String description,
    required int amountMinor,
    required String paymentMethod,
    String? branchId,
    String? idempotencyKey,
  }) async {
    final created = await _local.create(
      companyId: companyId,
      category: category,
      description: description,
      amountMinor: amountMinor,
      paymentMethod: paymentMethod,
      branchId: branchId,
      idempotencyKey: idempotencyKey,
    );
    final sync = _syncNow;
    if (sync != null) unawaited(sync());
    return created;
  }
}
