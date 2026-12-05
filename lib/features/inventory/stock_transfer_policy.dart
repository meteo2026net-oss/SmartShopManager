import '../../core/models/stock_transfer.dart';

bool canTransitionTransfer(
  StockTransferStatus current,
  StockTransferStatus next,
) {
  return switch (current) {
    StockTransferStatus.draft =>
      next == StockTransferStatus.pendingApproval ||
          next == StockTransferStatus.cancelled,
    StockTransferStatus.pendingApproval =>
      next == StockTransferStatus.approved ||
          next == StockTransferStatus.draft ||
          next == StockTransferStatus.cancelled,
    StockTransferStatus.approved =>
      next == StockTransferStatus.dispatched ||
          next == StockTransferStatus.cancelled,
    StockTransferStatus.dispatched =>
      next == StockTransferStatus.partiallyReceived ||
          next == StockTransferStatus.received,
    StockTransferStatus.partiallyReceived =>
      next == StockTransferStatus.partiallyReceived ||
          next == StockTransferStatus.received,
    StockTransferStatus.received || StockTransferStatus.cancelled => false,
  };
}

bool isValidTransferLine(StockTransferLine line) {
  return line.quantitySent > 0 &&
      line.quantityReceived >= 0 &&
      line.quantityReceived <= line.quantitySent;
}

bool belongsToDifferentBranches(StockTransfer transfer) {
  return transfer.sourceBranchId != transfer.destinationBranchId;
}
