import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../network/api_client.dart';
import 'cash_outbox_sender.dart';
import 'sync_outbox_repository.dart';

/// Errors caused by invalid local payloads or rejected business rules cannot
/// succeed by retrying the same immutable outbox entry.
bool isPermanentCashSyncFailure(Object error) =>
    error is FormatException ||
    error is UnsupportedError ||
    (error is ApiException &&
        const {400, 403, 409, 422}.contains(error.statusCode));

/// Connectivity-aware synchronization for supported commerce, inventory, and cash operations currently
/// supported by the central API. Other outbox entity types remain queued.
class CashSyncService {
  CashSyncService({
    required ApiClient api,
    SyncOutboxRepository? repository,
    Connectivity? connectivity,
    this.onBatch,
  })  : _connectivity = connectivity ?? Connectivity(),
        _worker = SyncOutboxWorker(
          repository: repository ?? SyncOutboxRepository(),
          sender: CashOutboxSender(api).call,
          supportedEntityTypes: const {'sale', 'sale_payment', 'sale_return', 'product', 'purchase_order_create', 'purchase_receipt', 'cash_account', 'cash_transaction', 'expense', 'stock_transfer', 'stock_adjustment'},
          isPermanentFailure: isPermanentCashSyncFailure,
        );

  final Connectivity _connectivity;
  final SyncOutboxWorker _worker;
  final void Function(SyncBatchResult result)? onBatch;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Future<void>? _activeSync;

  /// Starts listening for network restoration and immediately checks current
  /// connectivity so queued cash work does not wait for the next network event.
  Future<void> start() async {
    if (_subscription != null) return;
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      if (_hasNetwork(results)) {
        unawaited(syncNow());
      }
    });
    final current = await _connectivity.checkConnectivity();
    if (_hasNetwork(current)) await syncNow();
  }

  Future<void> syncNow() {
    final active = _activeSync;
    if (active != null) return active;
    final task = _drainDueCashOperations();
    _activeSync = task;
    return task.whenComplete(() {
      if (identical(_activeSync, task)) _activeSync = null;
    });
  }

  Future<void> _drainDueCashOperations() async {
    // Send one operation at a time in creation order. This preserves local
    // dependency ordering (for example, a newly-created product before a sale
    // that references it) and stops the drain when an earlier item must retry.
    while (true) {
      final results = await _worker.runBatch(limit: 1);
      onBatch?.call(results);
      if (results.claimed == 0) return;
      // A failed batch is rescheduled with backoff. The next pass will stop
      // when no more cash operations are currently due.
      if (results.synced == 0) return;
    }
  }

  bool _hasNetwork(List<ConnectivityResult> results) =>
      results.any((result) => result != ConnectivityResult.none);

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
