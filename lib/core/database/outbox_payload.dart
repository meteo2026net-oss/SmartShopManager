import 'dart:convert';

/// Validates and normalizes a client-generated idempotency key before it is
/// persisted locally or sent to the central API.
String normalizeOutboxIdempotencyKey(String value) {
  final key = value.trim();
  if (key.isEmpty || key.length > 128) {
    throw ArgumentError.value(
      value,
      'idempotencyKey',
      'Must contain 1 to 128 non-whitespace characters',
    );
  }
  return key;
}

/// Encodes JSON objects with recursively sorted string map keys while
/// preserving list order, so idempotency comparisons are independent of
/// key insertion order. Non-string keys are rejected instead of being
/// silently converted or omitted.
String canonicalOutboxPayloadJson(Object? value) {
  Object? normalize(Object? item) {
    if (item is Map) {
      if (item.keys.any((key) => key is! String)) {
        throw ArgumentError.value(
          item.keys.toList(growable: false),
          'map.keys',
          'Outbox JSON objects must use string keys',
        );
      }
      final keys = item.keys.cast<String>().toList()..sort();
      return <String, Object?>{
        for (final key in keys) key: normalize(item[key]),
      };
    }
    if (item is List) return item.map(normalize).toList(growable: false);
    return item;
  }

  return jsonEncode(normalize(value));
}
