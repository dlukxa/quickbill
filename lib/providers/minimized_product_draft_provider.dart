import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/product.dart';

/// Holds an in-progress Add/Edit Product form when the shop owner minimizes
/// [AddProductScreen] to serve a customer, so every typed field can be resumed
/// in 1 click without losing any work.
class MinimizedProductDraft {
  final Product? editingProduct;
  final String name;
  final String nameSinhala;
  final String nameEnglish;
  final String searchAliases;
  final String barcode;
  final String price;
  final String wholesalePrice;
  final String costPrice;
  final String stock;
  final String minStock;
  final bool allowLoose;
  final bool allowPack;
  final String packSize;
  final String packSizeUnit;
  final String packUnit;
  final String packPrice;
  final String packCostPrice;
  final String? selectedCategory;
  final String selectedUnit;
  final String productType;
  final bool trackBatches;
  final DateTime? mfgDate;
  final DateTime? expDate;
  final String discount;
  final String discountType;
  final int? selectedSupplierId;
  final String? imagePath;
  final String taxStatus;
  final String customTaxRate;

  const MinimizedProductDraft({
    this.editingProduct,
    required this.name,
    required this.nameSinhala,
    required this.nameEnglish,
    required this.searchAliases,
    required this.barcode,
    required this.price,
    required this.wholesalePrice,
    required this.costPrice,
    required this.stock,
    required this.minStock,
    required this.allowLoose,
    required this.allowPack,
    required this.packSize,
    required this.packSizeUnit,
    required this.packUnit,
    required this.packPrice,
    required this.packCostPrice,
    this.selectedCategory,
    required this.selectedUnit,
    required this.productType,
    required this.trackBatches,
    this.mfgDate,
    this.expDate,
    required this.discount,
    required this.discountType,
    this.selectedSupplierId,
    this.imagePath,
    required this.taxStatus,
    required this.customTaxRate,
  });

  String get displayLabel {
    if (name.trim().isNotEmpty) return name.trim();
    if (barcode.trim().isNotEmpty) return barcode.trim();
    return editingProduct != null ? editingProduct!.name : 'New Product';
  }
}

final minimizedProductDraftProvider =
    StateProvider<MinimizedProductDraft?>((ref) => null);
