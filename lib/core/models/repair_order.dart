enum RepairStatus {
  received,
  diagnosing,
  waitingForApproval,
  waitingForParts,
  inProgress,
  qualityCheck,
  readyForPickup,
  delivered,
  cancelled,
}

class RepairOrder {
  const RepairOrder({
    required this.id,
    required this.companyId,
    required this.intakeBranchId,
    required this.ticketNumber,
    required this.deviceDescription,
    required this.reportedIssue,
    required this.status,
  });

  final String id;
  final String companyId;
  final String intakeBranchId;
  final String ticketNumber;
  final String deviceDescription;
  final String reportedIssue;
  final RepairStatus status;
}
