import 'package:smart_shop_manager/core/network/api_client.dart';

class RemoteReportsRepository {
  RemoteReportsRepository(this._api);

  final ApiClient _api;

  Future<Map<String, dynamic>> summary(String companyId, {String? branchId}) async {
    final query = branchId == null ? '' : '?branch_id=$branchId';
    return _api.get('/api/v1/companies/$companyId/reports/summary$query');
  }
}
