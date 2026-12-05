class Product {
  const Product({
    required this.id,
    required this.companyId,
    required this.name,
    required this.sku,
    required this.unitPrice,
    this.barcode,
    this.trackSerial = false,
  });

  final String id;
  final String companyId;
  final String name;
  final String sku;
  final String? barcode;
  final double unitPrice;
  final bool trackSerial;
}
