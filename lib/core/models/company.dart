class Company {
  const Company({
    required this.id,
    required this.name,
    required this.baseCurrency,
  });

  final String id;
  final String name;
  final String baseCurrency;
}

class Branch {
  const Branch({
    required this.id,
    required this.companyId,
    required this.name,
    required this.code,
    this.isActive = true,
  });

  final String id;
  final String companyId;
  final String name;
  final String code;
  final bool isActive;
}
