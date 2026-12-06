// ignore_for_file: require_trailing_commas

import '../../core/network/api_client.dart';

class AuthRepository {
  AuthRepository(this.api);
  final ApiClient api;

  Future<Map<String, dynamic>> login({required String email, required String password}) async {
    final result = await api.post('/api/v1/auth/login', body: {'email': email, 'password': password});
    await api.saveToken(result['access_token'] as String);
    return _firstCompany();
  }

  Future<Map<String, dynamic>> register({
    required String fullName,
    required String email,
    required String password,
    required String companyName,
    required String currencyCode,
  }) async {
    final result = await api.post('/api/v1/auth/register-workspace', body: {
      'full_name': fullName,
      'email': email,
      'password': password,
      'company_name': companyName,
      'currency_code': currencyCode,
    });
    await api.saveToken(result['access_token'] as String);
    return _firstCompany();
  }

  Future<Map<String, dynamic>> _firstCompany() async {
    final result = await api.get('/api/v1/companies');
    if (result is! List || result.isEmpty) {
      throw const ApiException('تم تسجيل الدخول لكن لا توجد شركة مرتبطة بالحساب', 404);
    }
    return Map<String, dynamic>.from(result.first as Map);
  }
}
