import 'dart:convert';

import 'package:http/http.dart' as http;

/// Small transport layer for the central API. Pass the access token from the
/// app's secure session store; never persist it in ordinary preferences.
class ApiClient {
  ApiClient({
    required String baseUrl,
    http.Client? client,
    Future<String?> Function()? tokenProvider,
  })  : _baseUri = Uri.parse(baseUrl),
        _client = client ?? http.Client(),
        _tokenProvider = tokenProvider;

  final Uri _baseUri;
  final http.Client _client;
  final Future<String?> Function()? _tokenProvider;

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) => _send('POST', path, body: body, idempotencyKey: idempotencyKey);
  Future<Map<String, dynamic>> patch(String path, {Map<String, dynamic>? body}) =>
      _send('PATCH', path, body: body);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final token = await _tokenProvider?.call();
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    final uri = _baseUri.resolve(path);
    final encodedBody = body == null ? null : jsonEncode(body);
    final request = switch (method) {
      'GET' => _client.get(uri, headers: headers),
      'POST' => _client.post(uri, headers: headers, body: encodedBody ?? '{}'),
      'PATCH' => _client.patch(uri, headers: headers, body: encodedBody ?? '{}'),
      _ => throw ArgumentError.value(method, 'method', 'Unsupported HTTP method'),
    };
    final response = await request.timeout(const Duration(seconds: 20));
    final decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map<String, dynamic>
          ? decoded['detail']?.toString() ?? 'Request failed'
          : 'Request failed';
      throw ApiException(response.statusCode, detail);
    }
    if (decoded is Map<String, dynamic>) return decoded;
    return {'items': decoded};
  }

  void close() => _client.close();
}

class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => 'ApiException($statusCode): $message';
}
