bool canReceivePurchaseOrderStatus(String status) =>
    status == 'ordered' || status == 'partially_received';

bool isValidPurchaseReceipt({
  required int quantityOrdered,
  required int quantityAlreadyReceived,
  required int quantityReceivedNow,
}) {
  return quantityOrdered > 0 &&
      quantityAlreadyReceived >= 0 &&
      quantityAlreadyReceived <= quantityOrdered &&
      quantityReceivedNow > 0 &&
      quantityAlreadyReceived + quantityReceivedNow <= quantityOrdered;
}

String resolvePurchaseOrderStatus({
  required bool allLinesReceived,
  required bool anyLineReceived,
  required String currentStatus,
}) {
  if (allLinesReceived) return 'received';
  if (anyLineReceived) return 'partially_received';
  return currentStatus;
}
