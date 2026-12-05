enum StockTransferStatus {
  draft,
  pendingApproval,
  approved,
  dispatched,
  partiallyReceived,
  received,
  cancelled,
}

class StockTransfer {
  const StockTransfer({
    required this.id,
    required this.companyId,
    required this.sourceBranchId,
    required this.destinationBranchId,
    required this.status,
    required this.lines,
  });

  final String id;
  final String companyId;
  final String sourceBranchId;
  final String destinationBranchId;
  final StockTransferStatus status;
  final List<StockTransferLine> lines;
}

class StockTransferLine {
  const StockTransferLine({
    required this.productId,
    required this.quantitySent,
    this.quantityReceived = 0,
  });

  final String productId;
  final int quantitySent;
  final int quantityReceived;
}
