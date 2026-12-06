class PurchaseItem {
  final int? id;
  final int? purchaseId;
  final int productId;
  final String productName;
  final double quantity;
  final double? receivedQuantity;
  final double costPrice;
  final double? sellingPrice;
  final String? barcode;
  final String? batchNumber;
  final DateTime? productionDate;
  final DateTime? expiryDate;

  PurchaseItem({
    this.id,
    this.purchaseId,
    required this.productId,
    required this.productName,
    required this.quantity,
    this.receivedQuantity,
    required this.costPrice,
    this.sellingPrice,
    this.barcode,
    this.batchNumber,
    this.productionDate,
    this.expiryDate,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'purchase_id': purchaseId,
      'product_id': productId,
      'product_name': productName,
      'quantity': quantity,
      'received_quantity': receivedQuantity,
      'cost_price': costPrice,
      'selling_price': sellingPrice,
      'barcode': barcode,
      'batch_number': batchNumber,
      'production_date': productionDate?.toIso8601String(),
      'expiry_date': expiryDate?.toIso8601String(),
    };
  }

  factory PurchaseItem.fromMap(Map<String, dynamic> map) {
    return PurchaseItem(
      id: map['id'],
      purchaseId: map['purchase_id'],
      productId: map['product_id'],
      productName: map['product_name'] ?? '',
      quantity: (map['quantity'] as num?)?.toDouble() ?? 0.0,
      receivedQuantity: (map['received_quantity'] as num?)?.toDouble(),
      costPrice: (map['cost_price'] as num?)?.toDouble() ?? 0.0,
      sellingPrice: (map['selling_price'] as num?)?.toDouble(),
      barcode: map['barcode'] as String?,
      batchNumber: map['batch_number'],
      productionDate: map['production_date'] != null
          ? DateTime.tryParse(map['production_date'] as String)
          : null,
      expiryDate: map['expiry_date'] != null
          ? DateTime.tryParse(map['expiry_date'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return toMap();
  }
}
