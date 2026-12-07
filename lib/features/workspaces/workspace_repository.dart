import 'package:smart_shop_manager/core/network/api_client.dart';

class WorkspaceRepository {
  WorkspaceRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> companies() async {
    final response = await _api.get('/api/v1/companies');
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> branches(String companyId) async {
    final response = await _api.get('/api/v1/companies/$companyId/branches');
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
