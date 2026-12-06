import 'package:smart_shop_manager/core/network/api_client.dart';

/// Company staff operations. Only owner/admin permissions are granted by the API.
class EmployeeRepository {
  EmployeeRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> list(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/members');
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  Future<Map<String, dynamic>> add(
    String companyId, {
    required String email,
    required String role,
  }) {
    return _api.post('/api/v1/companies/$companyId/members', body: {
      'email': email.trim(),
      'role': role,
    },);
  }

  Future<Map<String, dynamic>> updateActive(
    String companyId,
    String membershipId, {
    required bool isActive,
  }) {
    return _api.patch(
      '/api/v1/companies/$companyId/members/$membershipId/active',
      body: {'is_active': isActive},
    );
  }

  Future<Map<String, dynamic>> updateRole(
    String companyId,
    String membershipId, {
    required String role,
  }) {
    return _api.patch(
      '/api/v1/companies/$companyId/members/$membershipId/role',
      body: {'role': role},
    );
  }
}
