import 'package:smart_shop_manager/core/network/api_client.dart';
import 'package:smart_shop_manager/core/security/session_store.dart';

ApiClient createAuthenticatedApiClient({
  required String baseUrl,
  required SessionStore sessionStore,
}) {
  return ApiClient(
    baseUrl: baseUrl,
    tokenProvider: sessionStore.readAccessToken,
  );
}
