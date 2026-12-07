import 'package:flutter_test/flutter_test.dart';
import 'package:smart_shop_manager/core/database/outbox_payload.dart';

void main() {
  group('normalizeOutboxIdempotencyKey', () {
    test('trims surrounding whitespace and preserves the key', () {
      expect(normalizeOutboxIdempotencyKey('  stable-key-1  '), 'stable-key-1');
    });

    test('rejects empty and whitespace-only keys', () {
      expect(() => normalizeOutboxIdempotencyKey(''), throwsArgumentError);
      expect(() => normalizeOutboxIdempotencyKey('   '), throwsArgumentError);
    });

    test('rejects keys longer than the API limit', () {
      expect(
        () => normalizeOutboxIdempotencyKey('k' * 129),
        throwsArgumentError,
      );
      expect(normalizeOutboxIdempotencyKey('k' * 128), 'k' * 128);
    });
  });

  test('canonical payload JSON ignores map key insertion order recursively', () {
    final first = {
      'company': 'c1',
      'details': {'z': 3, 'a': 1},
      'lines': [
        {'sku': 'A', 'quantity': 2},
      ],
    };
    final second = {
      'lines': [
        {'quantity': 2, 'sku': 'A'},
      ],
      'details': {'a': 1, 'z': 3},
      'company': 'c1',
    };

    expect(
      canonicalOutboxPayloadJson(first),
      canonicalOutboxPayloadJson(second),
    );
  });

  test('canonical payload JSON preserves list order', () {
    expect(
      canonicalOutboxPayloadJson({'items': [1, 2]}),
      isNot(canonicalOutboxPayloadJson({'items': [2, 1]})),
    );
  });

  test('canonical payload JSON rejects non-string map keys', () {
    expect(
      () => canonicalOutboxPayloadJson({
        'details': {1: 'value'},
      }),
      throwsArgumentError,
    );
  });

  test('canonical payload JSON rejects non-string keys at every depth', () {
    expect(
      () => canonicalOutboxPayloadJson([
        {'valid': true},
        {false: 'invalid'},
      ]),
      throwsArgumentError,
    );
  });
}
