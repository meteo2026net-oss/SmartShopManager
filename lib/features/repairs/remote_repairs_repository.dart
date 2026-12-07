// ignore_for_file: require_trailing_commas

import 'package:smart_shop_manager/core/network/api_client.dart';

class RemoteRepairsRepository {
  RemoteRepairsRepository(this._api);

  final ApiClient _api;

  Future<List<Map<String, dynamic>>> list(
    String companyId, {
    int limit = 250,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 250 || offset < 0) {
      throw ArgumentError('Repair page requires limit 1..250 and non-negative offset');
    }
    final response = await _api.get(
      '/api/v1/companies/$companyId/repairs?limit=$limit&offset=$offset',
    );
    return _items(response);
  }

  Future<Map<String, dynamic>> create(
    String companyId, {
    required String branchId,
    required String ticketNumber,
    required String customerName,
    String? customerPhone,
    required String deviceDescription,
    required String reportedIssue,
    int? estimatedCostMinor,
  }) => _api.post('/api/v1/companies/$companyId/repairs', body: {
        'intake_branch_id': branchId,
        'ticket_number': ticketNumber,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'device_description': deviceDescription,
        'reported_issue': reportedIssue,
        'estimated_cost_minor': estimatedCostMinor,
      });

  Future<Map<String, dynamic>> updateStatus(
    String companyId,
    String repairId, {
    required String status,
  }) => _api.post(
        '/api/v1/companies/$companyId/repairs/$repairId/status',
        body: {'status': status},
      );

  List<Map<String, dynamic>> _items(Map<String, dynamic> response) {
    final items = response['items'];
    if (items is! List) return const [];
    return items.whereType<Map<String, dynamic>>().toList(growable: false);
  }
}
