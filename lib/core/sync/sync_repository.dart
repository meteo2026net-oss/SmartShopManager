// ignore_for_file: require_trailing_commas

import 'dart:convert';

import '../../core/network/api_client.dart';
import '../database/store_repository.dart';

class SyncReport {
  const SyncReport({
    required this.completed,
    required this.failed,
    required this.errors,
  });

  final int completed;
  final int failed;
  final List<String> errors;
}

class SyncRepository {
  SyncRepository({
    required ApiClient api,
    StoreRepository? store,
  })  : _api = api,
        _store = store ?? StoreRepository();

  final ApiClient _api;
  final StoreRepository _store;

  Future<SyncReport> pushPending({
    required String localCompanyId,
    required String remoteCompanyId,
    String? cashAccountId,
    int limit = 500,
  }) async {
    final events = await _store.pendingSyncEvents(
      companyId: localCompanyId,
      limit: limit,
    );
    var completed = 0;
    var failed = 0;
    final errors = <String>[];

    for (final event in events) {
      final eventId = event['id'].toString();
      final type = event['entity_type'].toString();
      try {
        final decoded = jsonDecode(event['payload_json'].toString());
        if (decoded is! Map) {
          throw const FormatException('Outbox payload must be a JSON object');
        }
        final payload = Map<String, dynamic>.from(decoded);
        await _pushEvent(
          eventId: eventId,
          entityId: event['entity_id'].toString(),
          entityType: type,
          operation: event['operation'].toString(),
          payload: payload,
          remoteCompanyId: remoteCompanyId,
          cashAccountId: cashAccountId,
        );
        await _store.markSyncEventCompleted(eventId);
        completed++;
      } catch (error) {
        await _store.markSyncEventFailed(eventId, error.toString());
        failed++;
        errors.add('$type/$eventId: $error');
      }
    }

    return SyncReport(completed: completed, failed: failed, errors: errors);
  }

  Future<void> _pushEvent({
    required String eventId,
    required String entityId,
    required String entityType,
    required String operation,
    required Map<String, dynamic> payload,
    required String remoteCompanyId,
    required String? cashAccountId,
  }) async {
    if (operation != 'create' && !(entityType == 'repair_order' && operation == 'update')) {
      throw StateError('Unsupported outbox operation: $operation');
    }

    switch (entityType) {
      case 'company':
        // The local company is linked to the already-authenticated remote company.
        return;
      case 'branch':
        await _api.post('/api/v1/branches', companyId: remoteCompanyId, body: {
          'id': entityId,
          'name': payload['name'],
          'code': payload['code'],
        });
        return;
      case 'warehouse':
        await _api.post('/api/v1/warehouses', companyId: remoteCompanyId, body: {
          'id': entityId,
          'name': payload['name'],
          'code': payload['code'],
          'branch_id': payload['branchId'],
        });
        return;
      case 'product':
        await _api.post('/api/v1/products', companyId: remoteCompanyId, body: {
          'id': entityId,
          'sku': payload['sku'],
          'name': payload['name'],
          'barcode': payload['barcode'],
          'unit_price_minor': payload['unitPriceMinor'],
          'cost_price_minor': payload['costPriceMinor'],
        });
        return;
      case 'stock_movement':
        await _api.post('/api/v1/inventory/movements', companyId: remoteCompanyId, body: {
          'warehouse_id': payload['warehouseId'],
          'product_id': payload['productId'],
          'quantity_delta_milli': (payload['quantity'] as num).toInt() * 1000,
          'movement_type': payload['movementType'] ?? 'receipt',
          'reference': payload['referenceId'],
          'idempotency_key': eventId,
        });
        return;
      case 'sale':
        final lines = (payload['lines'] as List).map((value) {
          final line = Map<String, dynamic>.from(value as Map);
          return <String, Object?>{
            'product_id': line['productId'],
            'quantity_milli': (line['quantity'] as num).toInt() * 1000,
            'unit_price_minor': line['unitPriceMinor'],
          };
        }).toList();
        final sale = await _api.post('/api/v1/sales', companyId: remoteCompanyId, body: {
          'id': entityId,
          'invoice_number': payload['invoiceNumber'],
          'branch_id': payload['branchId'],
          'warehouse_id': payload['warehouseId'],
          'discount_minor': payload['discountMinor'],
          'lines': lines,
        }) as Map;
        final remoteSaleId = sale['id'].toString();
        await _api.post('/api/v1/sales/$remoteSaleId/post', companyId: remoteCompanyId);
        final paidMinor = (payload['paidMinor'] as num?)?.toInt() ?? 0;
        if (paidMinor > 0) {
          if (cashAccountId == null || cashAccountId.isEmpty) {
            throw StateError('Select a remote cash account to sync offline sale payments');
          }
          await _api.post('/api/v1/cash-transactions', companyId: remoteCompanyId, body: {
            'cash_account_id': cashAccountId,
            'direction': 'in',
            'amount_minor': paidMinor,
            'payment_method': 'cash',
            'sale_id': remoteSaleId,
            'reference': payload['invoiceNumber'],
            'idempotency_key': '$eventId-payment',
          });
        }
        return;
      case 'repair_order':
        if (operation == 'create') {
          final warehouseId = payload['warehouseId']?.toString();
          if (warehouseId == null || warehouseId.isEmpty) {
            throw StateError('Create a warehouse in the repair branch before syncing this ticket');
          }
          await _api.post('/api/v1/repairs', companyId: remoteCompanyId, body: {
            'id': entityId,
            'ticket_number': payload['ticketNumber'],
            'branch_id': payload['branchId'],
            'warehouse_id': warehouseId,
            'device_type': payload['deviceType'],
            'issue_description': payload['issueDescription'],
            'notes': 'Local customer: ${payload['customerName']} ${payload['customerPhone'] ?? ''}',
          });
          return;
        }
        final localStatus = payload['nextStatus']?.toString();
        final remoteStatus = switch (localStatus) {
          'diagnosing' => 'diagnosing',
          'waitingForApproval' => 'diagnosing',
          'waitingForParts' => 'waiting_parts',
          'inProgress' => 'in_progress',
          'qualityCheck' || 'readyForPickup' => 'completed',
          'delivered' => 'delivered',
          'cancelled' => 'cancelled',
          'received' => 'received',
          _ => null,
        };
        if (remoteStatus == null || remoteStatus == 'received') {
          throw StateError('Repair status "$localStatus" needs manual review before sync');
        }
        await _api.post('/api/v1/repairs/$entityId/transition', companyId: remoteCompanyId, body: {
          'status': remoteStatus,
          'diagnosis': payload['note'],
        });
        return;
      default:
        throw StateError('Unsupported outbox entity type: $entityType');
    }
  }
}
