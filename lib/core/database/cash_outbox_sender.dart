import '../network/api_client.dart';
import 'sync_outbox_repository.dart';

/// Maps locally committed cash operations to the authenticated central API.
/// Unsupported entity types fail explicitly and remain retryable/dead-lettered;
/// they are never silently marked as synchronized.
class CashOutboxSender {
  CashOutboxSender(this._api);

  final ApiClient _api;

  Future<Map<String, dynamic>> call(SyncOutboxEntry entry) {
    final payload = entry.payload;
    if (entry.entityType == 'stock_transfer') {
      final transferId = _requiredString(payload, payload.containsKey('id') ? 'id' : 'transferId');
      switch (entry.operation) {
        case 'create':
          final lines = payload['lines'];
          if (lines is! List || lines.isEmpty) {
            throw const FormatException('Stock transfer requires at least one product line');
          }
          return _api.post(
            '/api/v1/companies/${entry.companyId}/stock/transfers/lifecycle',
            idempotencyKey: entry.idempotencyKey,
            body: {
              'id': transferId,
              'source_branch_id': _requiredString(payload, 'sourceBranchId'),
              'destination_branch_id': _requiredString(payload, 'destinationBranchId'),
              'source_warehouse_id': _requiredString(payload, 'sourceWarehouseId'),
              'destination_warehouse_id': _requiredString(payload, 'destinationWarehouseId'),
              'notes': payload['notes'],
              'lines': lines.map((value) {
                if (value is! Map<String, dynamic>) {
                  throw const FormatException('Stock transfer line must be an object');
                }
                return {
                  'product_id': _requiredString(value, 'productId'),
                  'quantity': _requiredInt(value, 'quantity'),
                };
              }).toList(growable: false),
            },
          );
        case 'status':
          return _api.post(
            '/api/v1/companies/${entry.companyId}/stock/transfers/lifecycle/$transferId/status',
            idempotencyKey: entry.idempotencyKey,
            body: {
              'status': _requiredString(payload, 'status'),
              'note': payload['note'],
            },
          );
        case 'receive':
          final lines = payload['lines'];
          if (lines is! List || lines.isEmpty) {
            throw const FormatException('Stock receipt requires at least one product line');
          }
          return _api.post(
            '/api/v1/companies/${entry.companyId}/stock/transfers/lifecycle/$transferId/receive',
            idempotencyKey: entry.idempotencyKey,
            body: {
              'note': payload['note'],
              'lines': lines.map((value) {
                if (value is! Map<String, dynamic>) {
                  throw const FormatException('Stock receipt line must be an object');
                }
                return {
                  'product_id': _requiredString(value, 'productId'),
                  'quantity': _requiredInt(value, 'quantity'),
                };
              }).toList(growable: false),
            },
          );
        default:
          throw UnsupportedError('Unsupported stock transfer operation: ${entry.operation}');
      }
    }
    if (entry.entityType == 'product' && entry.operation == 'update') {
      return _api.patch(
        '/api/v1/companies/${entry.companyId}/products/${_requiredString(payload, 'id')}',
        idempotencyKey: entry.idempotencyKey,
        body: {'is_active': payload['isActive'] == true},
      );
    }
    if (entry.operation != 'create') {
      throw UnsupportedError(
        'Unsupported cash outbox operation: ${entry.operation}',
      );
    }

    switch (entry.entityType) {
      case 'purchase_receipt':
        final lines = payload['lines'];
        if (lines is! List || lines.isEmpty) {
          throw const FormatException('Purchase receipt payload requires at least one line');
        }
        final orderId = _requiredString(payload, 'purchaseOrderId');
        return _api.post(
          '/api/v1/companies/${entry.companyId}/purchases/$orderId/receipts',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'reference': payload['reference'],
            'lines': lines.map((value) {
              if (value is! Map<String, dynamic>) {
                throw const FormatException('Purchase receipt line must be an object');
              }
              return {
                'order_line_id': _requiredString(value, 'orderLineId'),
                'quantity': _requiredInt(value, 'quantity'),
              };
            }).toList(growable: false),
          },
        );
      case 'purchase_order_create':
        final lines = payload['lines'];
        if (lines is! List || lines.isEmpty) {
          throw const FormatException('Purchase outbox payload requires at least one line');
        }
        return _api.post(
          '/api/v1/companies/${entry.companyId}/purchases',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'branch_id': _requiredString(payload, 'branchId'),
            'warehouse_id': _requiredString(payload, 'warehouseId'),
            'order_number': _requiredString(payload, 'orderNumber'),
            'supplier_name': _requiredString(payload, 'supplierName'),
            'lines': lines.map((value) {
              if (value is! Map<String, dynamic>) {
                throw const FormatException('Purchase line must be an object');
              }
              return {
                'id': _requiredString(value, 'id'),
                'product_id': _requiredString(value, 'productId'),
                'quantity': _requiredInt(value, 'quantity'),
                'unit_cost_minor': _requiredInt(value, 'unitCostMinor'),
              };
            }).toList(growable: false),
          },
        );
      case 'sale':
        final lines = payload['lines'];
        if (lines is! List || lines.isEmpty) {
          throw const FormatException('Sale outbox payload requires at least one line');
        }
        return _api.post(
          '/api/v1/companies/${entry.companyId}/sales',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'branch_id': _requiredString(payload, 'branchId'),
            'warehouse_id': _requiredString(payload, 'warehouseId'),
            'invoice_number': _requiredString(payload, 'invoiceNumber'),
            'discount_minor': _requiredInt(payload, 'discountMinor'),
            'initial_payment_minor': _requiredInt(payload, 'initialPaymentMinor'),
            'payment_method': _requiredString(payload, 'paymentMethod'),
            'lines': lines.map((value) {
              if (value is! Map<String, dynamic>) {
                throw const FormatException('Sale line must be an object');
              }
              return {
                'id': _requiredString(value, 'id'),
                'product_id': _requiredString(value, 'productId'),
                'quantity': _requiredInt(value, 'quantity'),
                'unit_price_minor': _requiredInt(value, 'unitPriceMinor'),
              };
            }).toList(growable: false),
          },
        );
      case 'stock_adjustment':
        return _api.post(
          '/api/v1/companies/${entry.companyId}/stock/adjustments',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'branch_id': _requiredString(payload, 'branchId'),
            'warehouse_id': _requiredString(payload, 'warehouseId'),
            'product_id': _requiredString(payload, 'productId'),
            'quantity_delta': _requiredInt(payload, 'quantityDelta'),
            'reason': _requiredString(payload, 'reason'),
          },
        );
      case 'sale_return':
        final invoiceId = _requiredString(payload, 'invoiceId');
        final lines = payload['lines'];
        if (lines is! List || lines.isEmpty) {
          throw const FormatException('Sales return requires at least one invoice line');
        }
        return _api.post(
          '/api/v1/companies/${entry.companyId}/sales/$invoiceId/returns',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'return_number': _requiredString(payload, 'returnNumber'),
            'reason': _requiredString(payload, 'reason'),
            'refund_method': _requiredString(payload, 'refundMethod'),
            'lines': lines.map((value) {
              if (value is! Map<String, dynamic>) {
                throw const FormatException('Sales return line must be an object');
              }
              return {
                'invoice_line_id': _requiredString(value, 'invoiceLineId'),
                'quantity': _requiredInt(value, 'quantity'),
              };
            }).toList(growable: false),
          },
        );
      case 'sale_payment':
        final invoiceId = _requiredString(payload, 'invoiceId');
        return _api.post(
          '/api/v1/companies/${entry.companyId}/sales/$invoiceId/payments',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'amount_minor': _requiredInt(payload, 'amountMinor'),
            'method': _requiredString(payload, 'method'),
            if (payload['reference'] is String &&
                (payload['reference'] as String).trim().isNotEmpty)
              'reference': payload['reference'],
          },
        );
      case 'cash_account':
        return _api.post(
          '/api/v1/companies/${entry.companyId}/cash/accounts',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'branch_id': _requiredString(payload, 'branchId'),
            'name': _requiredString(payload, 'name'),
            'account_type': _requiredString(payload, 'accountType'),
            'currency_code': _requiredString(payload, 'currencyCode'),
            'opening_balance_minor': _requiredInt(payload, 'openingBalanceMinor'),
          },
        );
      case 'product':
        return _api.post(
          '/api/v1/companies/${entry.companyId}/products',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'sku': _requiredString(payload, 'sku'),
            'name': _requiredString(payload, 'name'),
            'barcode': payload['barcode'],
            'unit_price_minor': _requiredInt(payload, 'unitPriceMinor'),
            'cost_price_minor': _requiredInt(payload, 'costPriceMinor'),
          },
        );
      case 'expense':
        return _api.post(
          '/api/v1/companies/${entry.companyId}/expenses',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'branch_id': payload['branchId'],
            'category': _requiredString(payload, 'category'),
            'description': _requiredString(payload, 'description'),
            'amount_minor': _requiredInt(payload, 'amountMinor'),
            'payment_method': _requiredString(payload, 'paymentMethod'),
          },
        );
      case 'cash_transaction':
        return _api.post(
          '/api/v1/companies/${entry.companyId}/cash/transactions',
          idempotencyKey: entry.idempotencyKey,
          body: {
            'id': _requiredString(payload, 'id'),
            'account_id': _requiredString(payload, 'accountId'),
            'direction': _requiredString(payload, 'direction'),
            'category': _requiredString(payload, 'category'),
            'amount_minor': _requiredInt(payload, 'amountMinor'),
            'currency_code': _requiredString(payload, 'currencyCode'),
            'reference': payload['reference'],
            'notes': payload['notes'],
          },
        );
      default:
        throw UnsupportedError(
          'No server endpoint mapping for outbox entity: ${entry.entityType}',
        );
    }
  }

  String _requiredString(Map<String, dynamic> payload, String key) {
    final value = payload[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Outbox payload requires string field: $key');
    }
    return value.trim();
  }

  int _requiredInt(Map<String, dynamic> payload, String key) {
    final value = payload[key];
    if (value is! int ||
        value <= 0 && (key == 'amountMinor' || key == 'quantity')) {
      throw FormatException('Outbox payload requires valid integer field: $key');
    }
    return value;
  }
}
