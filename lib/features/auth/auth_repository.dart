import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/core/security/session_store.dart';

class AuthRepository {
  AuthRepository({required ApiClient api, required SessionStore sessionStore})
      : _api = api,
        _sessionStore = sessionStore;

  final ApiClient _api;
  final SessionStore _sessionStore;

  Future<void> login({required String email, required String password}) async {
    final result = await _api.post(
      '/api/v1/auth/token',
      body: {
        'email': email.trim().toLowerCase(),
        'password': password,
      },
    );
    await _saveToken(result);
  }

  Future<void> register({
    required String displayName,
    required String email,
    required String password,
    required String companyName,
    String baseCurrency = 'GBP',
    String organizationType = 'company',
    String businessActivity = 'general',
  }) async {
    final result = await _api.post(
      '/api/v1/auth/register',
      body: {
        'display_name': displayName.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'company_name': companyName.trim(),
        'base_currency': baseCurrency.toUpperCase(),
        'organization_type': organizationType,
        'business_activity': businessActivity,
      },
    );
    await _saveToken(result);
  }

  Future<bool> hasSession() async =>
      (await _sessionStore.readAccessToken())?.isNotEmpty ?? false;

  Future<void> logout() => _sessionStore.clear();

  /// Changes the password and replaces this device's token after server rotation.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final result = await _api.post(
      '/api/v1/auth/password/change',
      body: {
        'current_password': currentPassword,
        'new_password': newPassword,
      },
    );
    await _saveToken(result);
  }

  /// Revokes every server-issued token for this account, then clears this device.
  /// A network failure leaves the local session intact so the user is not
  /// falsely told that server-side revocation succeeded.
  Future<void> revokeAllSessions() async {
    await _api.post('/api/v1/auth/revoke-sessions');
    await _sessionStore.clear();
  }

  Future<void> _saveToken(Map<String, dynamic> response) async {
    final token = response['access_token'];
    if (token is! String || token.isEmpty) {
      throw const FormatException('Authentication response did not include an access token');
    }
    await _sessionStore.saveAccessToken(token);
  }
}
