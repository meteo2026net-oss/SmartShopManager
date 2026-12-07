import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/sync_outbox_repository.dart';

void main() {
  group('summarizeOutboxStateRows', () {
    test('aggregates known states and groups dead letters by entity type', () {
      final summary = summarizeOutboxStateRows([
        {'state': 'pending', 'entity_type': 'sale', 'total': 2},
        {'state': 'sending', 'entity_type': 'sale', 'total': 1},
        {'state': 'retry', 'entity_type': 'expense', 'total': 3},
        {'state': 'dead', 'entity_type': 'sale', 'total': 2},
        {'state': 'dead', 'entity_type': 'expense', 'total': 1},
        {'state': 'synced', 'entity_type': 'sale', 'total': 9},
      ]);

      expect(summary['pending'], 2);
      expect(summary['sending'], 1);
      expect(summary['retry'], 3);
      expect(summary['dead'], 3);
      expect(summary['dead:sale'], 2);
      expect(summary['dead:expense'], 1);
      expect(summary['synced'], 9);
    });

    test('ignores unknown states and non-positive totals but retains untyped dead count', () {
      final summary = summarizeOutboxStateRows([
        {'state': 'unknown_future_state', 'entity_type': 'sale', 'total': 100},
        {'state': 'dead', 'total': 2},
        {'state': 'dead', 'entity_type': 'sale', 'total': 0},
        {'state': 'pending', 'entity_type': 'sale', 'total': -1},
      ]);

      expect(summary['dead'], 2);
      expect(summary.containsKey('dead:sale'), isFalse);
      expect(summary['pending'], 0);
    });

    test('returns all expected counters for an empty query result', () {
      expect(
        summarizeOutboxStateRows(const []),
        {
          'pending': 0,
          'sending': 0,
          'retry': 0,
          'dead': 0,
          'synced': 0,
        },
      );
    });
  });
}
