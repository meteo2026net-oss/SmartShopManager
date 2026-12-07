import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/sync_outbox_repository.dart';

void main() {
  group('summarizeOutboxStateRows', () {
    test('aggregates known states and groups dead letters by entity type', () {
      final summary = summarizeOutboxStateRows([
        {'state': 'pending', 'entity_type': 'sale', 'total': 2},
        {'state': 'retry', 'entity_type': 'expense', 'total': 3},
        {'state': 'dead', 'entity_type': 'sale', 'total': 2},
        {'state': 'dead', 'entity_type': 'expense', 'total': 1},
        {'state': 'synced', 'entity_type': 'sale', 'total': 9},
      ]);

      expect(summary['pending'], 2);
      expect(summary['retry'], 3);
      expect(summary['dead'], 3);
      expect(summary['dead:sale'], 2);
      expect(summary['dead:expense'], 1);
      expect(summary['synced'], 9);
      expect(summary['sending'], 0);
    });

    test('ignores unknown states, missing entity types and non-positive totals', () {
      final summary = summarizeOutboxStateRows([
        {'state': 'unknown_future_state', 'entity_type': 'sale', 'total': 100},
        {'state': 'dead', 'total': 2},
        {'state': 'dead', 'entity_type': 'sale', 'total': 0},
        {'state': 'pending', 'entity_type': 'sale', 'total': -1},
      ]);

      expect(summary['dead'], 0);
      expect(summary['pending'], 0);
      expect(summary.containsKey('dead:sale'), isFalse);
    });
  });
}
