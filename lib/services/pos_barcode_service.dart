import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/product.dart';
import '../models/product_batch.dart';
import '../providers/cart_provider.dart';
import '../providers/product_provider.dart';
import '../services/batch_allocation_service.dart';
import '../services/database_service.dart';
import '../services/gs1_barcode_parser.dart';
import '../services/unit_conversion_service.dart';
import '../utils/formatters.dart';

/// Parsed multiplier prefix for rapid POS barcode scanning (e.g. `5*479...` or `5*`).
class BarcodeMultiplierParse {
  final double quantity;
  final String barcode;
  final bool isArmOnly;

  const BarcodeMultiplierParse({
    required this.quantity,
    required this.barcode,
    this.isArmOnly = false,
  });
}

/// Result outcome of a barcode scan operation
class BarcodeScanResult {
  final bool isSuccess;
  final bool requiresBatchSelection;
  final Product? product;
  final ProductBatch? batch;
  final List<ProductBatch>? availableBatches;
  final String barcode;
  final String message;
  final double quantityAdded;
  final double totalQuantityInCart;
  final String? priceDisplay;

  const BarcodeScanResult({
    required this.isSuccess,
    this.requiresBatchSelection = false,
    this.product,
    this.batch,
    this.availableBatches,
    required this.barcode,
    required this.message,
    this.quantityAdded = 0.0,
    this.totalQuantityInCart = 0.0,
    this.priceDisplay,
  });

  factory BarcodeScanResult.success({
    required Product product,
    ProductBatch? batch,
    required String barcode,
    required double quantityAdded,
    required double totalQuantityInCart,
    required String priceDisplay,
  }) {
    final addedStr = quantityAdded == quantityAdded.roundToDouble()
        ? quantityAdded.toInt().toString()
        : quantityAdded.toStringAsFixed(2);
    final totalStr = totalQuantityInCart == totalQuantityInCart.roundToDouble()
        ? totalQuantityInCart.toInt().toString()
        : totalQuantityInCart.toStringAsFixed(2);
    final qtyBadge = quantityAdded > 1
        ? ' +$addedStr (×$totalStr)'
        : (totalQuantityInCart > 1 ? ' ×$totalStr' : '');

    return BarcodeScanResult(
      isSuccess: true,
      product: product,
      batch: batch,
      barcode: barcode,
      message: '✓ ${product.sinhalaOrName}$qtyBadge added ($priceDisplay)',
      quantityAdded: quantityAdded,
      totalQuantityInCart: totalQuantityInCart,
      priceDisplay: priceDisplay,
    );
  }

  factory BarcodeScanResult.batchSelectionRequired({
    required Product product,
    required List<ProductBatch> batches,
    required String barcode,
  }) {
    return BarcodeScanResult(
      isSuccess: false,
      requiresBatchSelection: true,
      product: product,
      availableBatches: batches,
      barcode: barcode,
      message: 'Select batch for ${product.sinhalaOrName}',
    );
  }

  factory BarcodeScanResult.notFound(String barcode) {
    return BarcodeScanResult(
      isSuccess: false,
      barcode: barcode,
      message: 'Product not found: $barcode',
    );
  }

  factory BarcodeScanResult.outOfStock({
    required Product product,
    required String barcode,
  }) {
    return BarcodeScanResult(
      isSuccess: false,
      product: product,
      barcode: barcode,
      message: '⚠️ Out of stock: ${product.sinhalaOrName}',
    );
  }

  factory BarcodeScanResult.expired({
    required Product product,
    ProductBatch? batch,
    required String barcode,
  }) {
    final batchInfo = batch != null ? ' (Batch: ${batch.batchNumber})' : '';
    return BarcodeScanResult(
      isSuccess: false,
      product: product,
      batch: batch,
      barcode: barcode,
      message: '⚠️ Expired stock: ${product.sinhalaOrName}$batchInfo is expired! Cannot sell expired goods.',
    );
  }
}

/// Centralized barcode scan-to-cart service for QuickBill POS
class PosBarcodeService {
  PosBarcodeService._();
  static final PosBarcodeService instance = PosBarcodeService._();

  /// Parses optional quantity multiplier syntax before/with a barcode scan:
  /// - `5*4796001234567` or `5x4796001234567` -> quantity `5`, barcode `4796001234567`
  /// - `5*` or `*5` or `5x` -> arms next scan multiplier to `5` (`isArmOnly: true`)
  /// - Plain barcode -> quantity `1`, barcode unchanged
  static BarcodeMultiplierParse parseMultiplierInput(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) {
      return const BarcodeMultiplierParse(quantity: 1.0, barcode: '');
    }

    // Arm-only multiplier: "5*", "*5", "12x", "x12"
    final armMatch = RegExp(r'^(?:(\d{1,4})[*xX]|[*xX](\d{1,4}))$').firstMatch(clean);
    if (armMatch != null) {
      final numStr = armMatch.group(1) ?? armMatch.group(2) ?? '1';
      final qty = double.tryParse(numStr) ?? 1.0;
      if (qty >= 1 && qty <= 9999) {
        return BarcodeMultiplierParse(quantity: qty, barcode: '', isArmOnly: true);
      }
    }

    // Prefix multiplier + barcode: "5*4796001234567" or "5x4796001234567"
    final prefixMatch = RegExp(r'^(\d{1,4})[*xX]\s*(.+)$').firstMatch(clean);
    if (prefixMatch != null) {
      final qty = double.tryParse(prefixMatch.group(1)!) ?? 1.0;
      final code = prefixMatch.group(2)!.trim();
      if (qty >= 1 && qty <= 9999 && code.isNotEmpty) {
        return BarcodeMultiplierParse(quantity: qty, barcode: code);
      }
    }

    return BarcodeMultiplierParse(quantity: 1.0, barcode: clean);
  }

  Future<BarcodeScanResult> processBarcodeScan({
    required String barcode,
    required WidgetRef ref,
    double quantity = 1.0,
    bool playSound = true,
    bool useWholesalePrice = false,
  }) async {
    final clean = barcode.trim();
    if (clean.isEmpty) {
      return BarcodeScanResult.notFound(clean);
    }

    // 0. Check for GS1-128 / GS1 DataMatrix
    final gs1 = Gs1BarcodeParser.parse(clean);
    final lookupBarcode = gs1?.gtin ?? clean;

    Product? foundProduct;
    ProductBatch? foundBatch;

    // 1. Try SQLite database findByBarcode
    try {
      final lookup = await DatabaseService.instance.findByBarcode(lookupBarcode);
      if (lookup != null && lookup['product'] != null) {
        foundProduct = lookup['product'] as Product;
        foundBatch = lookup['batch'] as ProductBatch?;
      }
    } catch (_) {}

    // 2. Fallback to in-memory productsProvider
    if (foundProduct == null) {
      List<Product> products = ref.read(productsProvider).valueOrNull ?? [];
      if (products.isEmpty) {
        try {
          products = await ref.read(productsProvider.future);
        } catch (_) {}
      }
      for (final p in products) {
        if (p.deleted) continue;
        if (p.baseBarcode?.trim() == lookupBarcode || p.barcode?.trim() == lookupBarcode) {
          foundProduct = p;
          break;
        }
      }
      if (foundProduct == null) {
        final id = int.tryParse(lookupBarcode);
        if (id != null) {
          for (final p in products) {
            if (p.deleted) continue;
            if (p.id == id) {
              foundProduct = p;
              break;
            }
          }
        }
      }
    }

    // 3. Product Not Found (or archived/deleted)
    if (foundProduct == null || foundProduct.deleted) {
      _playAlert(playSound);
      return BarcodeScanResult.notFound(clean);
    }

    final p = foundProduct;

    // 4. GS1-encoded batch lookup: must match exact batch, never silently substitute
    if (gs1 != null && gs1.batchNumber != null && p.id != null) {
      final allBatches = await DatabaseService.instance.getProductBatches(p.id!);
      final matched = allBatches.where((b) => b.batchNumber == gs1.batchNumber).toList();
      if (matched.isEmpty) {
        _playAlert(playSound);
        return BarcodeScanResult(
          isSuccess: false,
          product: p,
          barcode: clean,
          message: '⚠️ Batch ${gs1.batchNumber} not found for ${p.sinhalaOrName}',
        );
      }
      final b = matched.first;
      if (BatchAllocationService.isBatchExpired(b)) {
        _playAlert(playSound);
        return BarcodeScanResult.expired(product: p, batch: b, barcode: clean);
      }
      if (b.stock <= 0) {
        _playAlert(playSound);
        return BarcodeScanResult.outOfStock(product: p, barcode: clean);
      }
      return _addBatchToCart(p, b, quantity, clean, ref, playSound);
    }

    // 5. Batch-tracked product: fetch all eligible batches
    if (p.trackBatches && p.id != null) {
      final allBatches = await DatabaseService.instance.getProductBatches(p.id!);
      final eligible = BatchAllocationService.getEligibleBatches(allBatches);

      if (eligible.isEmpty) {
        _playAlert(playSound);
        final hasExpired = allBatches.any((b) => !b.deleted && b.stock > 0 && BatchAllocationService.isBatchExpired(b));
        return hasExpired
            ? BarcodeScanResult.expired(product: p, barcode: clean)
            : BarcodeScanResult.outOfStock(product: p, barcode: clean);
      }

      if (eligible.length == 1) {
        return _addBatchToCart(p, eligible.first, quantity, clean, ref, playSound);
      }

      // Multiple eligible batches: if selling prices differ, require explicit selection
      if (BatchAllocationService.hasDistinctSellingPrices(p, eligible)) {
        return BarcodeScanResult.batchSelectionRequired(
          product: p,
          batches: eligible,
          barcode: clean,
        );
      }

      // Same selling price across batches: auto-allocate via FEFO
      final isPackOnly =
          p.allowPack && !p.allowLoose && p.packPrice != null && p.packPrice! > 0;
      final packBaseSize = isPackOnly
          ? UnitConversionService.convertToBaseQuantity(
              p.packSize ?? 1.0,
              p.packSizeUnit,
              p.baseUnit,
            )
          : 1.0;
      final allocation = BatchAllocationService.allocate(
        product: p,
        batches: eligible,
        requestedBaseQuantity: isPackOnly ? (quantity * packBaseSize) : quantity,
      );
      if (!allocation.isSufficient) {
        _playAlert(playSound);
        return BarcodeScanResult.outOfStock(product: p, barcode: clean);
      }

      if (isPackOnly) {
        final effectivePackUnit =
            p.packUnit.isNotEmpty ? p.packUnit : 'pack';
        ref.read(cartProvider.notifier).addProduct(
          p,
          quantity: quantity,
          unit: effectivePackUnit,
          sellingMode: 'pack',
          packSize: p.packSize,
          packSizeUnit: p.packSizeUnit,
          customPrice: p.packPrice,
          batch: allocation.allocations.length == 1
              ? allocation.allocations.first.batch
              : null,
        );
      } else {
        for (final line in allocation.allocations) {
          ref.read(cartProvider.notifier).addProduct(
            p,
            quantity: line.quantity,
            customPrice: line.unitPrice,
            batch: line.batch,
          );
        }
      }
      _playSuccess(playSound);
      final firstLine = allocation.allocations.first;
      return BarcodeScanResult.success(
        product: p,
        batch: firstLine.batch,
        barcode: clean,
        quantityAdded: quantity,
        totalQuantityInCart: quantity,
        priceDisplay: Formatters.currency(isPackOnly ? p.packPrice! : firstLine.unitPrice),
      );
    }

    // 6. Legacy non-batch product
    if (p.expiryDate != null && DateTime.now().isAfter(p.expiryDate!)) {
      _playAlert(playSound);
      return BarcodeScanResult.expired(product: p, batch: foundBatch, barcode: clean);
    }

    final sellingMode = (p.allowPack && !p.allowLoose)
        ? 'pack'
        : (p.isVariableQuantity ? 'weight' : 'piece');
    final effectiveUnit = sellingMode == 'pack' ? (p.packUnit.isNotEmpty ? p.packUnit : 'pack') : p.baseUnit;
    final wholesaleOverride = (useWholesalePrice && p.wholesalePrice != null && p.wholesalePrice! > 0)
        ? p.wholesalePrice
        : null;
    final customPrice = sellingMode == 'pack' ? p.packPrice : wholesaleOverride;

    ref.read(cartProvider.notifier).addProduct(
      p,
      quantity: quantity,
      unit: effectiveUnit,
      sellingMode: sellingMode,
      packSize: sellingMode == 'pack' ? p.packSize : null,
      packSizeUnit: sellingMode == 'pack' ? p.packSizeUnit : null,
      customPrice: customPrice,
      batch: foundBatch,
    );

    final cart = ref.read(cartProvider);
    final cartItem = cart.firstWhere(
      (item) => item.product?.id == p.id && (foundBatch == null || item.batchId == foundBatch.id),
      orElse: () => cart.last,
    );
    _playSuccess(playSound);

    return BarcodeScanResult.success(
      product: p,
      batch: foundBatch,
      barcode: clean,
      quantityAdded: quantity,
      totalQuantityInCart: cartItem.quantity,
      priceDisplay: Formatters.currency(customPrice ?? p.price),
    );
  }

  BarcodeScanResult _addBatchToCart(
    Product p,
    ProductBatch b,
    double quantity,
    String clean,
    WidgetRef ref,
    bool playSound,
  ) {
    final isPackOnly =
        p.allowPack && !p.allowLoose && p.packPrice != null && p.packPrice! > 0;
    final unitPrice = isPackOnly ? p.packPrice! : (b.sellingPrice ?? p.price);
    ref.read(cartProvider.notifier).addProduct(
      p,
      quantity: quantity,
      unit: isPackOnly ? (p.packUnit.isNotEmpty ? p.packUnit : 'pack') : null,
      sellingMode: isPackOnly ? 'pack' : null,
      packSize: isPackOnly ? p.packSize : null,
      packSizeUnit: isPackOnly ? p.packSizeUnit : null,
      customPrice: unitPrice,
      batch: b,
    );
    final cart = ref.read(cartProvider);
    final cartItem = cart.firstWhere(
      (item) => item.product?.id == p.id && item.batchId == b.id,
      orElse: () => cart.last,
    );
    _playSuccess(playSound);
    return BarcodeScanResult.success(
      product: p,
      batch: b,
      barcode: clean,
      quantityAdded: quantity,
      totalQuantityInCart: cartItem.quantity,
      priceDisplay: Formatters.currency(unitPrice),
    );
  }

  void _playAlert(bool playSound) {
    if (!playSound) return;
    try {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.heavyImpact();
    } catch (_) {}
  }

  void _playSuccess(bool playSound) {
    if (!playSound) return;
    try {
      SystemSound.play(SystemSoundType.click);
      HapticFeedback.mediumImpact();
    } catch (_) {}
  }
}
