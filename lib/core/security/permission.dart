enum AppPermission {
  viewDashboard,
  manageCompany,
  manageBranches,
  manageUsers,
  manageProducts,
  manageInventory,
  createSales,
  refundSales,
  managePurchases,
  manageRepairs,
  manageAccounting,
  viewReports,
}

class AccessScope {
  const AccessScope({
    required this.companyId,
    this.branchIds = const {},
    this.permissions = const {},
  });

  final String companyId;
  final Set<String> branchIds;
  final Set<AppPermission> permissions;

  bool allows(AppPermission permission) => permissions.contains(permission);

  bool canAccessBranch(String branchId) => branchIds.contains(branchId);
}
