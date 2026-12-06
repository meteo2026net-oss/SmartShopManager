import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  const ApiException(this.message, this.statusCode);
  final String message;
  final int statusCode;
  @override
  String toString() => message;
}

class ApiClient {
  static const baseUrl = String.fromEnvironment('API_BASE_URL');
  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'smartshop_access_token';
  final http.Client _http;

  ApiClient({http.Client? client}) : _http = client ?? http.Client();

  Future<void> saveToken(String token) => _storage.write(key: _tokenKey, value: token);
  Future<void> clearToken() => _storage.delete(key: _tokenKey);
  Future<String?> readToken() => _storage.read(key: _tokenKey);

  Future<dynamic> get(String path, {String? companyId}) => _send('GET', path, companyId: companyId);
  Future<dynamic> post(String path, {Map<String, Object?>? body, String? companyId}) =>
      _send('POST', path, body: body, companyId: companyId);

  Future<dynamic> _send(String method, String path, {Map<String, Object?>? body, String? companyId}) async {
    if (baseUrl.isEmpty) throw const ApiException('لم يتم ضبط عنوان الخادم API_BASE_URL', 0);
    final uri = Uri.parse('${baseUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
    final token = await readToken();
    final headers = <String, String>{'Accept': 'application/json', 'Content-Type': 'application/json'};
    if (token != null) headers['Authorization'] = 'Bearer $token';
    if (companyId != null) headers['X-Company-ID'] = companyId;

    late http.Response response;
    try {
      response = method == 'GET'
          ? await _http.get(uri, headers: headers).timeout(const Duration(seconds: 20))
          : await _http.post(uri, headers: headers, body: jsonEncode(body ?? const {})).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw const ApiException('تعذر الاتصال بالخادم. تحقق من الشبكة وعنوان API.', 0);
    }
    dynamic decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } catch (_) {
      decoded = null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map ? decoded['detail']?.toString() : null;
      throw ApiException(detail ?? 'فشل طلب الخادم (${response.statusCode})', response.statusCode);
    }
    return decoded;
  }
}
