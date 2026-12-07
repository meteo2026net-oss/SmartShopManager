import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';
import 'outbox_payload.dart';

/// Durable local write queue. A claimed operation must be sent with its
/// idempotency key; the server must persist that key before retries are safe.
class SyncOutboxRepository {
  SyncOutboxRepository({AppDatabase? database})
      : _database = database ?? AppDatabase.instance;

  final AppDatabase _database;
  static const _uuid = Uuid();

  Future<String> enqueue({
    required String companyId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    String? idempotencyKey,
  }) async {
    final normalizedCompanyId = companyId.trim();
    final normalizedEntityType = entityType.trim();
    final normalizedEntityId = entityId.trim();
    final normalizedOperation = operation.trim();
    if (normalizedCompanyId.isEmpty ||
        normalizedEntityType.isEmpty ||
        normalizedEntityId.isEmpty ||
        normalizedOperation.isEmpty) {
      throw ArgumentError(
        'Company, entity, and operation identifiers are required',
      );
    }
    final key = normalizeOutboxIdempotencyKey(
      idempotencyKey ?? _uuid.v4(),
    );
    final db = await _database.database;
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    final payloadJson = canonicalOutboxPayloadJson(payload);
    await db.insert(
      'sync_outbox',
      {
        'id': id,
        'company_id': normalizedCompanyId,
        'entity_type': normalizedEntityType,
        'entity_id': normalizedEntityId,
        'operation': normalizedOperation,
        'payload_json': payloadJson,
        'created_at': now,
        'updated_at': now,
        'attempt_count': 0,
        'state': 'pending',
        'idempotency_key': key,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final existing = await db.query(
      'sync_outbox',
      columns: [
        'id',
        'company_id',
        'entity_type',
        'entity_id',
        'operation',
        'payload_json',
      ],
      where: 'idempotency_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (existing.isEmpty) {
      throw StateError('Could not persist the queued operation');
    }
    final prior = existing.first;
    final sameOperation = prior['company_id'] == normalizedCompanyId &&
        prior['entity_type'] == normalizedEntityType &&
        prior['entity_id'] == normalizedEntityId &&
        prior['operation'] == normalizedOperation &&
        prior['payload_json'] == payloadJson;
    if (!sameOperation) {
      throw StateError(
        'Idempotency key is already assigned to a different operation',
      );
    }
    return prior['id']! as String;
  }

  /// Returns the total amount of queued invoice payments per invoice.
  /// Only unsynchronized operations are included; successful deliveries are
  /// reflected by the next remote invoice refresh.
  Future<Map<String, int>> pendingPaymentTotals(String companyId) async {
    final db = await _database.database;
    final rows = await db.query(
      'sync_outbox',
      columns: ['payload_json'],
      where: "company_id = ? AND entity_type = 'sale_payment' "
          "AND state IN ('pending', 'sending', 'retry')",
      whereArgs: [companyId],
    );
    final totals = <String, int>{};
    for (final row in rows) {
      final decoded = jsonDecode(row['payload_json']! as String);
      if (decoded is! Map<String, dynamic>) continue;
      final invoiceId = decoded['invoiceId'];
      final amountMinor = decoded['amountMinor'];
      if (invoiceId is String && invoiceId.isNotEmpty &&
          amountMinor is int && amountMinor > 0) {
        totals.update(
          invoiceId,
          (current) => current + amountMinor,
          ifAbsent: () => amountMinor,
        );
      }
    }
    return totals;
  }

  /// Atomically claims due work so two workers on this device do not send
  /// the same queue row concurrently.
  Future<List<SyncOutboxEntry>> claimPending({
    int limit = 20,
    DateTime? now,
    Set<String>? entityTypes,
  }) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Must be between 1 and 100');
    }
    if (entityTypes != null && entityTypes.isEmpty) return const [];
    final db = await _database.database;
    final instant = (now ?? DateTime.now().toUtc()).toUtc();
    final timestamp = instant.toIso8601String();
    final typeClause = entityTypes == null
        ? ''
        : ' AND entity_type IN (${List.filled(entityTypes.length, '?').join(',')})';
    final queryArgs = <Object?>[
      timestamp,
      if (entityTypes != null) ...entityTypes,
    ];
    return db.transaction((txn) async {
      final rows = await txn.query(
        'sync_outbox',
        where: "state IN ('pending', 'retry') AND "
            "(next_attempt_at IS NULL OR next_attempt_at <= ?)$typeClause",
        whereArgs: queryArgs,
        orderBy: 'created_at ASC',
        limit: limit,
      );
      final claimed = <SyncOutboxEntry>[];
      for (final row in rows) {
        final changed = await txn.update(
          'sync_outbox',
          {'state': 'sending', 'updated_at': timestamp},
          where: "id = ? AND state IN ('pending', 'retry')",
          whereArgs: [row['id']],
        );
        if (changed == 1) {
          claimed.add(
            SyncOutboxEntry.fromMap({
              ...row,
              'state': 'sending',
            }),
          );
        }
      }
      return claimed;
    });
  }

  Future<void> markSynced(String id, {DateTime? now}) async {
    final timestamp = (now ?? DateTime.now().toUtc()).toIso8601String();
    final db = await _database.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_outbox',
        columns: ['entity_type', 'entity_id'],
        where: "id = ? AND state = 'sending'",
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Only a claimed operation can be marked as synced');
      }
      await txn.update(
        'sync_outbox',
        {
          'state': 'synced',
          'synced_at': timestamp,
          'updated_at': timestamp,
          'last_error': null,
          'next_attempt_at': null,
        },
        where: "id = ? AND state = 'sending'",
        whereArgs: [id],
      );
      if (rows.first['entity_type'] == 'expense') {
        await txn.update(
          'operating_expenses_local',
          {'sync_state': 'synced'},
          where: 'id = ?',
          whereArgs: [rows.first['entity_id']],
        );
      }
    });
  }

  Future<void> markRetryableFailure(
    String id,
    Object error, {
    DateTime? now,
    int maxAttempts = 8,
  }) async {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts');
    }
    final db = await _database.database;
    final instant = (now ?? DateTime.now().toUtc()).toUtc();
    final timestamp = instant.toIso8601String();
    final errorText = error.toString();
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_outbox',
        columns: ['attempt_count'],
        where: "id = ? AND state = 'sending'",
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Only a claimed operation can be failed');
      }
      final attempts = (rows.first['attempt_count'] as int) + 1;
      final dead = attempts >= maxAttempts;
      final delaySeconds = (1 << (attempts - 1)).clamp(2, 3600).toInt();
      final changed = await txn.update(
        'sync_outbox',
        {
          'attempt_count': attempts,
          'state': dead ? 'dead' : 'retry',
          'last_error': errorText.substring(0, errorText.length > 1000 ? 1000 : errorText.length),
          'next_attempt_at': dead
              ? null
              : instant.add(Duration(seconds: delaySeconds)).toIso8601String(),
          'updated_at': timestamp,
        },
        where: "id = ? AND state = 'sending'",
        whereArgs: [id],
      );
      if (changed != 1) {
        throw StateError('The claimed operation changed before its failure was recorded');
      }
    });
  }

  /// Requeues claims left behind by a process/device interruption.
  Future<int> recoverStaleClaims({
    Duration olderThan = const Duration(minutes: 5),
    DateTime? now,
  }) async {
    if (olderThan <= Duration.zero) {
      throw ArgumentError.value(
        olderThan,
        'olderThan',
        'Must be greater than zero',
      );
    }
    final instant = (now ?? DateTime.now().toUtc()).toUtc();
    final cutoff = instant.subtract(olderThan).toIso8601String();
    final timestamp = instant.toIso8601String();
    final db = await _database.database;
    return db.update(
      'sync_outbox',
      {
        'state': 'retry',
        'next_attempt_at': timestamp,
        'last_error': 'Recovered after interrupted sync attempt',
        'updated_at': timestamp,
      },
      where: "state = 'sending' AND updated_at < ?",
      whereArgs: [cutoff],
    );
  }

  /// Returns company-scoped operation counts for the sync status UI.
  /// No payload contents or error details are exposed to the presentation layer.
  Future<Map<String, int>> queueSummary(String companyId) async {
    if (companyId.trim().isEmpty) {
      throw ArgumentError.value(companyId, 'companyId', 'Must not be empty');
    }
    final db = await _database.database;
    final rows = await db.rawQuery(
      'SELECT state, entity_type, COUNT(*) AS total FROM sync_outbox '
      'WHERE company_id = ? GROUP BY state, entity_type',
      [companyId],
    );
    return summarizeOutboxStateRows(rows);
  }

  Future<int> countPending() async {
    final db = await _database.database;
    final result = await db.rawQuery(
      "SELECT COUNT(*) AS total FROM sync_outbox "
      "WHERE state IN ('pending', 'retry', 'sending')",
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }
}

class SyncOutboxEntry {
  const SyncOutboxEntry({
    required this.id,
    required this.companyId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    required this.idempotencyKey,
    required this.attemptCount,
    required this.state,
    required this.createdAt,
  });

  final String id;
  final String companyId;
  final String entityType;
  final String entityId;
  final String operation;
  final Map<String, dynamic> payload;
  final String idempotencyKey;
  final int attemptCount;
  final String state;
  final DateTime createdAt;

  factory SyncOutboxEntry.fromMap(Map<String, Object?> row) {
    final decoded = jsonDecode(row['payload_json']! as String);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Outbox payload must be a JSON object');
    }
    return SyncOutboxEntry(
      id: row['id']! as String,
      companyId: row['company_id']! as String,
      entityType: row['entity_type']! as String,
      entityId: row['entity_id']! as String,
      operation: row['operation']! as String,
      payload: decoded,
      idempotencyKey: row['idempotency_key']! as String,
      attemptCount: row['attempt_count']! as int,
      state: row['state']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
    );
  }
}


typedef SyncOutboxSender = Future<Map<String, dynamic>> Function(
  SyncOutboxEntry entry,
);

class SyncBatchResult {
  const SyncBatchResult({
    required this.claimed,
    required this.synced,
    required this.retryScheduled,
    required this.deadLettered,
  });

  final int claimed;
  final int synced;
  final int retryScheduled;
  final int deadLettered;
}

/// Executes a claimed batch sequentially. The sender maps an entry to the
/// correct authenticated API call and must forward entry.idempotencyKey.
class SyncOutboxWorker {
  SyncOutboxWorker({
    required SyncOutboxRepository repository,
    required SyncOutboxSender sender,
    this.maxAttempts = 8,
    this.supportedEntityTypes,
    this.isPermanentFailure,
  })  : _repository = repository,
        _sender = sender;

  final SyncOutboxRepository _repository;
  final SyncOutboxSender _sender;
  final int maxAttempts;
  final Set<String>? supportedEntityTypes;
  final bool Function(Object error)? isPermanentFailure;

  Future<SyncBatchResult> runBatch({int limit = 20}) async {
    // Recover work abandoned by a previous process before claiming a new batch.
    // Reuse each row's original idempotency key when it is sent again.
    await _repository.recoverStaleClaims();
    final entries = await _repository.claimPending(
      limit: limit,
      entityTypes: supportedEntityTypes,
    );
    var synced = 0;
    var retryScheduled = 0;
    var deadLettered = 0;
    for (final entry in entries) {
      try {
        await _sender(entry);
        await _repository.markSynced(entry.id);
        synced++;
      } catch (error) {
        final permanent = isPermanentFailure?.call(error) ?? false;
        final attemptLimit = permanent ? 1 : maxAttempts;
        await _repository.markRetryableFailure(
          entry.id,
          error,
          maxAttempts: attemptLimit,
        );
        if (entry.attemptCount + 1 >= attemptLimit) {
          deadLettered++;
        } else {
          retryScheduled++;
        }
      }
    }
    return SyncBatchResult(
      claimed: entries.length,
      synced: synced,
      retryScheduled: retryScheduled,
      deadLettered: deadLettered,
    );
  }
}


/// Pure aggregation for the company-scoped SQL result. Unknown states are
/// ignored so future schema values cannot accidentally inflate visible totals.
Map<String, int> summarizeOutboxStateRows(
  Iterable<Map<String, Object?>> rows,
) {
  final summary = <String, int>{
    'pending': 0,
    'sending': 0,
    'retry': 0,
    'dead': 0,
    'synced': 0,
  };
  for (final row in rows) {
    final state = row['state'] as String?;
    final entityType = row['entity_type'] as String?;
    final total = row['total'] as int? ?? 0;
    if (total <= 0) continue;
    if (state == 'dead' && entityType != null && entityType.isNotEmpty) {
      summary.update(
        'dead:$entityType',
        (value) => value + total,
        ifAbsent: () => total,
      );
      summary['dead'] = summary['dead']! + total;
    } else if (state != null && summary.containsKey(state)) {
      summary[state] = summary[state]! + total;
    }
  }
  return summary;
}
