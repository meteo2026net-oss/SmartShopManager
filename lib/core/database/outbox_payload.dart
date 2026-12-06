import 'dart:convert';

/// Encodes JSON objects with recursively sorted map keys while preserving
/// list order, so idempotency comparisons are independent of key insertion.
String canonicalOutboxPayloadJson(Object? value) {
  Object? normalize(Object? item) {
    if (item is Map) {
      final keys = item.keys.map((key) => key.toString()).toList()..sort();
      return <String, Object?>{
        for (final key in keys) key: normalize(item[key]),
      };
    }
    if (item is List) return item.map(normalize).toList(growable: false);
    return item;
  }

  return jsonEncode(normalize(value));
}
