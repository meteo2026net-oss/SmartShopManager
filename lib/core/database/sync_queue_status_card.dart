// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import 'sync_outbox_repository.dart';

typedef SyncQueueSummaryLoader = Future<Map<String, int>> Function(String companyId);

class SyncQueueStatusCard extends StatefulWidget {
  const SyncQueueStatusCard({
    required this.companyId,
    required this.onSync,
    this.refreshToken = 0,
    this.loadSummary,
    super.key,
  });

  final String companyId;
  final Future<void> Function() onSync;
  final int refreshToken;
  final SyncQueueSummaryLoader? loadSummary;

  @override
  State<SyncQueueStatusCard> createState() => _SyncQueueStatusCardState();
}

class _SyncQueueStatusCardState extends State<SyncQueueStatusCard> {
  late Future<Map<String, int>> _summary;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _summary = _load();
  }

  @override
  void didUpdateWidget(covariant SyncQueueStatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.companyId != widget.companyId ||
        oldWidget.refreshToken != widget.refreshToken) {
      _summary = _load();
    }
  }

  Future<Map<String, int>> _load() =>
      (widget.loadSummary ?? SyncOutboxRepository().queueSummary)(widget.companyId);

  void _refresh() {
    setState(() => _summary = _load());
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await widget.onSync();
    } catch (_) {
      // The queue summary remains the source of truth if a network attempt fails.
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
          _summary = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FutureBuilder<Map<String, int>>(
            future: _summary,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Text('جارٍ تحميل حالة المزامنة المحلية'),
                  ],
                );
              }
              if (snapshot.hasError) {
                return Row(
                  children: [
                    const Expanded(child: Text('تعذر تحميل حالة المزامنة المحلية')),
                    IconButton(
                      tooltip: 'إعادة المحاولة',
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                );
              }
              final counts = snapshot.data ?? const <String, int>{};
              final pending = counts['pending'] ?? 0;
              final sending = counts['sending'] ?? 0;
              final retry = counts['retry'] ?? 0;
              final dead = counts['dead'] ?? 0;
              final synced = counts['synced'] ?? 0;
              final deadBreakdown = counts.entries
                  .where((entry) => entry.key.startsWith('dead:') && entry.value > 0)
                  .toList()
                ..sort((a, b) => a.key.compareTo(b.key));
              final waiting = pending + sending + retry;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.sync, color: Color(0xFF176B5B)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'حالة المزامنة دون اتصال',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'تحديث الحالة',
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _QueueCount(label: 'بانتظار الإرسال', count: pending),
                      _QueueCount(label: 'قيد الإرسال', count: sending),
                      _QueueCount(label: 'إعادة محاولة', count: retry),
                      _QueueCount(label: 'مكتملة', count: synced),
                      _QueueCount(label: 'تحتاج مراجعة', count: dead, warning: dead > 0),
                    ],
                  ),
                  if (dead > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'توجد عمليات لم تُرسل بعد استنفاد المحاولات. راجع سببها قبل إعادة تنفيذها.',
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                    if (deadBreakdown.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'توزيع العمليات التي تحتاج مراجعة',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: deadBreakdown.map((entry) {
                          final entityType = entry.key.substring('dead:'.length);
                          return Chip(
                            label: Text(
                              '${_entityLabel(entityType)}: ${entry.value}',
                            ),
                            visualDensity: VisualDensity.compact,
                          );
                        }).toList(growable: false),
                      ),
                    ],
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: OutlinedButton.icon(
                      onPressed: _syncing || waiting == 0 ? null : _syncNow,
                      icon: _syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cloud_sync_outlined),
                      label: Text(_syncing ? 'جارٍ الإرسال...' : 'مزامنة الآن'),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
}

class _QueueCount extends StatelessWidget {
  const _QueueCount({
    required this.label,
    required this.count,
    this.warning = false,
  });

  final String label;
  final int count;
  final bool warning;

  @override
  Widget build(BuildContext context) => Chip(
        avatar: warning
            ? const Icon(Icons.warning_amber_rounded, size: 18)
            : null,
        label: Text('$label: $count'),
        backgroundColor: warning
            ? Theme.of(context).colorScheme.errorContainer
            : null,
      );
}

String _entityLabel(String entityType) => switch (entityType) {
      'sale' => 'مبيعات',
      'sale_payment' => 'دفعات فواتير',
      'sale_return' => 'مرتجعات',
      'product' => 'منتجات',
      'purchase_order_create' => 'طلبات شراء',
      'purchase_receipt' => 'استلام مشتريات',
      'cash_account' => 'حسابات نقدية',
      'cash_transaction' => 'حركات نقدية',
      'expense' => 'مصروفات',
      'stock_transfer' => 'تحويلات مخزنية',
      'stock_adjustment' => 'تسويات مخزون',
      _ => 'عمليات أخرى',
    };
