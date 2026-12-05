import '../../core/models/repair_order.dart';

String repairStatusLabel(RepairStatus status) {
  return switch (status) {
    RepairStatus.received => 'تم الاستلام',
    RepairStatus.diagnosing => 'قيد الفحص',
    RepairStatus.waitingForApproval => 'بانتظار موافقة العميل',
    RepairStatus.waitingForParts => 'بانتظار قطع الغيار',
    RepairStatus.inProgress => 'قيد الإصلاح',
    RepairStatus.qualityCheck => 'فحص الجودة',
    RepairStatus.readyForPickup => 'جاهز للتسليم',
    RepairStatus.delivered => 'تم التسليم',
    RepairStatus.cancelled => 'ملغي',
  };
}
