import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'discount_provider.dart';
import '../models/cart_item.dart';
import '../models/product.dart';
import '../models/service.dart';
import '../models/product_batch.dart';
import 'preference_provider.dart';
import '../services/unit_conversion_service.dart';
import '../utils/tax_calculator.dart';

class CartNotifier extends StateNotifier<List<CartItem>> {
  final Ref ref;
  CartNotifier(this.ref) : super([]);

  set state(List<CartItem> val) => super.state = val;

  // Add product to cart (with optional batch, unit, mode, and quantity)
  void addProduct(
    Product product, {
    double quantity = 1.0,
    String? unit,
    String? sellingMode,
    double? packSize,
    String? packSizeUnit,
    double? customPrice,
    ProductBatch? batch,
    double? manualDiscount,
  }) {
    if (product.deleted) return;
    final effectiveMode = sellingMode ?? (product.allowPack && !product.allowLoose ? 'pack' : (product.isVariableQuantity ? 'weight' : 'piece'));
    final effectiveUnit = unit ?? (effectiveMode == 'pack' ? (product.packUnit.isNotEmpty ? product.packUnit : 'pack') : product.baseUnit);

    // Check if item exists in cart (same product AND same batch AND same unit AND same mode)
    final existingIndex = state.indexWhere(
      (item) => !item.isQuickItem && item.product?.id == product.id && item.batchId == batch?.id && item.itemUnit == effectiveUnit && item.sellingMode == effectiveMode,
    );

    // Calculate discount automatically if not provided manually.
    // Batch-level discounts stay strictly isolated to their own batch and never affect other batches.
    double discount = manualDiscount ?? 0.0;
    double? batchPerUnitDiscount;
    double? batchDiscountPercent;
    final activePrice = customPrice ??
        (effectiveMode == 'pack' && product.packPrice != null
            ? product.packPrice!
            : (batch?.sellingPrice ?? product.price));
    if (manualDiscount == null) {
      if (batch != null) {
        if (batch.discountValue > 0) {
          if (batch.discountType == 'percentage') {
            discount = activePrice * (batch.discountValue / 100.0);
            batchDiscountPercent = batch.discountValue;
          } else {
            discount = batch.discountValue;
            batchPerUnitDiscount = batch.discountValue;
          }
        }
      } else if (product.id != null) {
        final discountRule = ref
            .read(discountsProvider.notifier)
            .getActiveDiscountSync(product.id!);
        if (discountRule != null) {
          if (discountRule.discountType == 'percentage') {
            discount = (activePrice * (discountRule.discountValue / 100));
          } else {
            discount = discountRule.discountValue;
          }
        }
      }
    }

    if (existingIndex >= 0) {
      // Product already in cart with same unit and mode, increase quantity
      final item = state[existingIndex];
      state[existingIndex].quantity += quantity;

      // Recalculate discount based on updated quantity (preserving per-unit or % rules!)
      if (manualDiscount != null) {
        state[existingIndex].discount =
            manualDiscount.clamp(0.0, state[existingIndex].subtotal);
      } else if (item.perUnitDiscount != null && item.perUnitDiscount! > 0) {
        final calc = item.perUnitDiscount! * state[existingIndex].pricingQuantity;
        state[existingIndex].discount =
            ((calc * 100).round() / 100).clamp(0.0, state[existingIndex].subtotal);
      } else if (item.appliedDiscountPercent != null &&
          item.appliedDiscountPercent! > 0) {
        final calc =
            state[existingIndex].subtotal * (item.appliedDiscountPercent! / 100.0);
        state[existingIndex].discount =
            ((calc * 100).round() / 100).clamp(0.0, state[existingIndex].subtotal);
      } else if (item.batchId == null &&
          !item.isQuickItem &&
          item.product?.id != null) {
        final discountRule = ref
            .read(discountsProvider.notifier)
            .getActiveDiscountSync(item.product!.id!);
        if (discountRule != null) {
          final calc = discountRule.discountType == 'percentage'
              ? (item.itemPrice *
                  state[existingIndex].pricingQuantity *
                  (discountRule.discountValue / 100))
              : (discountRule.discountValue *
                  state[existingIndex].pricingQuantity);
          state[existingIndex].discount =
              ((calc * 100).round() / 100).clamp(0.0, state[existingIndex].subtotal);
        }
      }
      state = [...state]; // Trigger rebuild
    } else {
      // Add new item to cart using pricingQuantity (e.g. 500g -> 0.5 kg) for unit-accurate discounts
      final draftItem = CartItem(
        product: product,
        quantity: quantity,
        selectedUnit: effectiveUnit,
        sellingMode: effectiveMode,
        packSize: packSize ?? (effectiveMode == 'pack' ? product.packSize : null),
        packSizeUnit:
            packSizeUnit ?? (effectiveMode == 'pack' ? product.packSizeUnit : null),
        customSellingPrice: customPrice ??
            (effectiveMode == 'pack' ? product.packPrice : batch?.sellingPrice),
        batchId: batch?.id,
        batchNumber: batch?.batchNumber,
        batchStock: batch?.stock,
        perUnitDiscount: batchPerUnitDiscount,
        appliedDiscountPercent: batchDiscountPercent,
      );
      final rawLineDiscount =
          manualDiscount ?? (discount * draftItem.pricingQuantity);
      final safeLineDiscount = ((rawLineDiscount * 100).round() / 100)
          .clamp(0.0, draftItem.subtotal);
      state = [
        ...state,
        draftItem.copyWith(discount: safeLineDiscount),
      ];
    }
  }

  // Update item unit and quantity (recalculating per-unit / % discounts accurately)
  void updateItemUnit(int index, String newUnit, double newQuantity) {
    if (index >= 0 && index < state.length) {
      final item = state[index];
      final updated = item.copyWith(
        selectedUnit: newUnit,
        quantity: newQuantity,
      );
      double nextDiscount = updated.discount;
      if (updated.perUnitDiscount != null && updated.perUnitDiscount! > 0) {
        nextDiscount = ((updated.perUnitDiscount! * updated.pricingQuantity) * 100).round() / 100;
      } else if (updated.appliedDiscountPercent != null && updated.appliedDiscountPercent! > 0) {
        nextDiscount = ((updated.subtotal * (updated.appliedDiscountPercent! / 100.0)) * 100).round() / 100;
      }
      state[index] = updated.copyWith(
        discount: nextDiscount.clamp(0.0, updated.subtotal),
      );
      state = [...state];
    }
  }

  // Add quick bill item (custom item without inventory)
  void addQuickItem({
    required String name,
    required double price,
    double quantity = 1.0,
    bool mergeSameNameAndPrice = false,
  }) {
    if (mergeSameNameAndPrice) {
      final idx = state.indexWhere((item) =>
          item.isQuickItem &&
          item.customItemName == name &&
          (item.customItemPrice ?? 0) == price &&
          item.discount == 0);
      if (idx >= 0) {
        state[idx].quantity += quantity;
        state = [...state];
        return;
      }
    }
    state = [
      ...state,
      CartItem(
        isQuickItem: true,
        customItemName: name,
        customItemPrice: price,
        quantity: quantity,
      ),
    ];
  }

  // Add service item
  void addService(Service service, {double quantity = 1.0, double? manualDiscount}) {
    final existingIndex = state.indexWhere((item) => item.itemType == 'service' && item.serviceId == service.id);

    if (existingIndex >= 0) {
      state[existingIndex].quantity += quantity;
      state = [...state];
    } else {
      state = [
        ...state,
        CartItem(
          serviceObj: service,
          itemType: 'service',
          serviceId: service.id,
          quantity: quantity,
          discount: manualDiscount ?? 0.0,
        )
      ];
    }
  }
 
  // Remove item from cart
  void removeItem({int? productId, int? serviceId, int? batchId, int? index}) {
    if (index != null) {
      state = [...state]..removeAt(index);
    } else if (serviceId != null) {
      state = state.where((item) => item.serviceId != serviceId).toList();
    } else if (productId != null) {
      state = state.where((item) => 
        !(item.product?.id == productId && item.batchId == batchId)
      ).toList();
    }
  }
 
  /// Maximum allowed quantity in the row's active unit, accounting for
  /// stock already reserved by other rows of the same product/batch in the cart.
  double maxAllowedQuantityForIndex(int idx) {
    if (idx < 0 || idx >= state.length) return 0.0;
    final item = state[idx];
    if (item.isQuickItem || item.itemType == 'service') return double.infinity;
    if (item.product?.type == 'service' || item.product?.type == 'package') {
      return double.infinity;
    }
    if (item.product == null) return double.infinity;

    final totalBaseStock = item.batchStock ?? item.product!.calculatedStock;
    double otherBaseUsed = 0.0;
    for (int i = 0; i < state.length; i++) {
      if (i == idx) continue;
      final other = state[i];
      if (other.isQuickItem || other.product?.id != item.product?.id) continue;
      if (item.batchId != null && other.batchId != item.batchId) continue;
      otherBaseUsed += other.baseQuantity;
    }
    final remainingBase =
        (totalBaseStock - otherBaseUsed).clamp(0.0, double.infinity);

    if (item.sellingMode == 'pack') {
      final size = item.packSize ?? item.product?.packSize ?? 1.0;
      final sizeUnit =
          item.packSizeUnit ?? item.product?.packSizeUnit ?? item.productBaseUnit;
      final packBaseSize = UnitConversionService.convertToBaseQuantity(
          size, sizeUnit, item.productBaseUnit);
      return packBaseSize > 0 ? (remainingBase / packBaseSize) : 0.0;
    }
    return UnitConversionService.convertFromBaseQuantity(
        remainingBase, item.itemUnit, item.productBaseUnit);
  }

  /// Whether row [idx] can step up without exceeding available stock.
  bool canIncrementIndex(int idx) {
    if (idx < 0 || idx >= state.length) return false;
    final item = state[idx];
    final maxQty = maxAllowedQuantityForIndex(idx);
    if (maxQty.isInfinite) return true;
    final step = UnitConversionService.getStepIncrement(item.quantity, item.itemUnit);
    return item.quantity + step <= maxQty + 0.0001;
  }

  // Update quantity (handle batch, services, and quick items)
  void updateQuantity({int? productId, int? serviceId, required double quantity, int? batchId, int? index}) {
    int idx = -1;
    
    if (index != null) {
      idx = index;
    } else if (serviceId != null) {
      idx = state.indexWhere((item) => item.itemType == 'service' && item.serviceId == serviceId);
    } else if (productId != null) {
      idx = state.indexWhere(
        (item) => !item.isQuickItem && item.product?.id == productId && item.batchId == batchId
      );
    }
    
    if (idx >= 0) {
      final maxQty = maxAllowedQuantityForIndex(idx);
      if (quantity <= 0) {
        removeItem(productId: productId, serviceId: serviceId, batchId: batchId, index: index);
      } else if (quantity <= maxQty + 0.0001) {
        state[idx].quantity = quantity > maxQty ? maxQty : quantity;
        
        // Recalculate discount
        final item = state[idx];
        if (item.perUnitDiscount != null && item.perUnitDiscount! > 0) {
          final calc = item.perUnitDiscount! * item.pricingQuantity;
          item.discount = ((calc * 100).round() / 100).clamp(0.0, item.subtotal);
        } else if (item.appliedDiscountPercent != null &&
            item.appliedDiscountPercent! > 0) {
          final calc = item.subtotal * (item.appliedDiscountPercent! / 100.0);
          item.discount = ((calc * 100).round() / 100).clamp(0.0, item.subtotal);
        } else if (item.batchId == null &&
            !item.isQuickItem &&
            item.product?.id != null) {
          final discountRule = ref
              .read(discountsProvider.notifier)
              .getActiveDiscountSync(item.product!.id!);
          if (discountRule != null) {
            if (discountRule.discountType == 'percentage') {
              state[idx].discount = ((item.itemPrice *
                          item.pricingQuantity *
                          (discountRule.discountValue / 100)) *
                      100)
                  .round() /
                  100;
            } else {
              state[idx].discount =
                  ((discountRule.discountValue * item.pricingQuantity) * 100)
                      .round() /
                      100;
            }
          }
        } else {
          item.discount = item.discount.clamp(0.0, item.subtotal);
        }
        
        state = [...state];
      }
    }
  }
 
  // Increment quantity
  void incrementQuantity({int? productId, int? serviceId, int? batchId, int? index}) {
    int idx = -1;
    
    if (index != null) {
      idx = index;
    } else if (serviceId != null) {
      idx = state.indexWhere((item) => item.itemType == 'service' && item.serviceId == serviceId);
    } else if (productId != null) {
      idx = state.indexWhere(
        (item) => !item.isQuickItem && item.product?.id == productId && item.batchId == batchId
      );
    }
    
    if (idx >= 0 && canIncrementIndex(idx)) {
      final step = UnitConversionService.getStepIncrement(
          state[idx].quantity, state[idx].itemUnit);
      state[idx].quantity += step;
      
      // Recalculate discount accurately for per-unit, percentage, or product discount rules
      final item = state[idx];
      if (item.perUnitDiscount != null && item.perUnitDiscount! > 0) {
        final calc = item.perUnitDiscount! * item.pricingQuantity;
        item.discount = ((calc * 100).round() / 100).clamp(0.0, item.subtotal);
      } else if (item.appliedDiscountPercent != null && item.appliedDiscountPercent! > 0) {
        final calc = item.subtotal * (item.appliedDiscountPercent! / 100.0);
        item.discount = ((calc * 100).round() / 100).clamp(0.0, item.subtotal);
      } else if (item.batchId == null && !item.isQuickItem && item.product?.id != null) {
        final discountRule = ref.read(discountsProvider.notifier).getActiveDiscountSync(item.product!.id!);
        if (discountRule != null) {
          if (discountRule.discountType == 'percentage') {
            item.discount = ((item.itemPrice * item.pricingQuantity * (discountRule.discountValue / 100)) * 100).round() / 100;
          } else {
            item.discount = ((discountRule.discountValue * item.pricingQuantity) * 100).round() / 100;
          }
        }
      }

      state = [...state];
    }
  }

  // Update item quantity, unit, mode, and discount from dialog
  void updateItemQuantityAndUnit({
    required int index,
    required double quantity,
    required String unit,
    String? sellingMode,
    double? packSize,
    String? packSizeUnit,
    double? customPrice,
    double? discount,
  }) {
    if (index >= 0 && index < state.length) {
      if (quantity <= 0) {
        removeItem(index: index);
        return;
      }
      final item = state[index];
      final isPack = (sellingMode ?? item.sellingMode) == 'pack';
      final updatedDraft = CartItem(
        product: item.product,
        serviceObj: item.serviceObj,
        isQuickItem: item.isQuickItem,
        itemType: item.itemType,
        serviceId: item.serviceId,
        customItemName: item.customItemName,
        customItemPrice: item.customItemPrice,
        quantity: quantity,
        selectedUnit: unit,
        sellingMode: sellingMode ?? item.sellingMode,
        packSize: isPack ? (packSize ?? item.packSize) : null,
        packSizeUnit: isPack ? (packSizeUnit ?? item.packSizeUnit) : null,
        customSellingPrice: customPrice,
        batchId: item.batchId,
        batchNumber: item.batchNumber,
        batchStock: item.batchStock,
        perUnitDiscount: discount != null ? null : item.perUnitDiscount,
        appliedDiscountPercent: discount != null ? null : item.appliedDiscountPercent,
      );
      double rawTarget;
      if (discount != null) {
        rawTarget = discount;
      } else if (item.perUnitDiscount != null && item.perUnitDiscount! > 0) {
        rawTarget = ((item.perUnitDiscount! * updatedDraft.pricingQuantity) * 100).round() / 100;
      } else if (item.appliedDiscountPercent != null && item.appliedDiscountPercent! > 0) {
        rawTarget = ((updatedDraft.subtotal * (item.appliedDiscountPercent! / 100.0)) * 100).round() / 100;
      } else {
        rawTarget = item.discount;
      }
      final targetDiscount = rawTarget.clamp(0.0, updatedDraft.subtotal);
      state[index] = updatedDraft.copyWith(discount: targetDiscount);
      state = [...state];
    }
  }

  // Decrement quantity using unit-aware step
  void decrementQuantity({int? productId, int? serviceId, int? batchId, int? index}) {
    int idx = -1;
    
    if (index != null) {
      idx = index;
    } else if (serviceId != null) {
      idx = state.indexWhere((item) => item.itemType == 'service' && item.serviceId == serviceId);
    } else if (productId != null) {
      idx = state.indexWhere(
        (item) => !item.isQuickItem && item.product?.id == productId && item.batchId == batchId
      );
    }
    
    if (idx >= 0) {
      final item = state[idx];
      final step = UnitConversionService.getStepDecrement(item.quantity, item.itemUnit);
      if (item.quantity > step) {
        state[idx].decrement();
        final updated = state[idx];
        if (updated.perUnitDiscount != null && updated.perUnitDiscount! > 0) {
          final calc = updated.perUnitDiscount! * updated.pricingQuantity;
          updated.discount = ((calc * 100).round() / 100).clamp(0.0, updated.subtotal);
        } else if (updated.appliedDiscountPercent != null && updated.appliedDiscountPercent! > 0) {
          final calc = updated.subtotal * (updated.appliedDiscountPercent! / 100.0);
          updated.discount = ((calc * 100).round() / 100).clamp(0.0, updated.subtotal);
        } else if (updated.batchId == null && !updated.isQuickItem && updated.product?.id != null) {
          final discountRule = ref.read(discountsProvider.notifier).getActiveDiscountSync(updated.product!.id!);
          if (discountRule != null) {
            final calc = discountRule.discountType == 'percentage'
                ? (updated.itemPrice * updated.pricingQuantity * (discountRule.discountValue / 100))
                : (discountRule.discountValue * updated.pricingQuantity);
            updated.discount = ((calc * 100).round() / 100).clamp(0.0, updated.subtotal);
          } else {
            updated.discount = updated.discount.clamp(0.0, updated.subtotal);
          }
        } else {
          updated.discount = updated.discount.clamp(0.0, updated.subtotal);
        }
        state = [...state];
      } else {
        removeItem(productId: productId, serviceId: serviceId, batchId: batchId, index: index);
      }
    }
  }

  // Update item discount (preserving per-unit or percentage scaling rules when quantity later changes)
  void updateItemDiscount({
    int? productId,
    int? serviceId,
    required double discount,
    double? perUnitDiscount,
    double? discountPercent,
    int? batchId,
    int? index,
  }) {
    int idx = -1;
    
    if (index != null) {
      idx = index;
    } else if (serviceId != null) {
      idx = state.indexWhere((item) => item.itemType == 'service' && item.serviceId == serviceId);
    } else if (productId != null) {
      idx = state.indexWhere(
        (item) => !item.isQuickItem && item.product?.id == productId && item.batchId == batchId
      );
    }
    
    if (idx >= 0) {
      state[idx] = state[idx].copyWith(
        discount: discount,
        perUnitDiscount: perUnitDiscount,
        clearPerUnitDiscount: perUnitDiscount == null,
        appliedDiscountPercent: discountPercent,
        clearAppliedDiscountPercent: discountPercent == null,
      );
      state = [...state];
    }
  }

// Get raw subtotal (sum of item totals before bill discount)
  double getSubtotal() {
    return state.fold(0, (sum, item) => sum + item.total);
  }

  // Get total (sum of item totals which already include item discounts)
  double getTotal() {
    return getSubtotal(); // Legacy alias
  }

  // Get item count
  int getItemCount() => state.length;

  // Clear cart
  void clear() {
    state = [];
  }

  // Restore previously saved cart items (e.g. when reverting a just-completed sale to edit)
  void restoreItems(List<CartItem> items) {
    state = List<CartItem>.from(items);
  }

  // Check if cart is empty
  bool get isEmpty => state.isEmpty;
  
  // Get cart items
  List<CartItem> get items => state;
}

// Provider
final cartProvider = StateNotifierProvider<CartNotifier, List<CartItem>>(
  (ref) => CartNotifier(ref),
);

// Manual Bill Discount Provider (User overrides this)
final manualBillDiscountProvider = StateProvider<double?>((ref) => null);

// Auto-Calculated Bill Discount Provider
final autoBillDiscountProvider = Provider<double>((ref) {
  final cart = ref.watch(cartProvider);
  if (cart.isEmpty) return 0.0;
  
  final subtotal = ref.read(cartProvider.notifier).getSubtotal();
  final discountNotifier = ref.watch(discountsProvider.notifier);
  final bestDiscount = discountNotifier.getActiveBillDiscountSync(subtotal);
  
  if (bestDiscount != null) {
    if (bestDiscount.discountType == 'percentage') {
      return subtotal * (bestDiscount.discountValue / 100);
    } else {
      return bestDiscount.discountValue;
    }
  }
  return 0.0;
});

// Effective Bill Discount Provider (Returns manual if set, else auto)
final billDiscountProvider = Provider<double>((ref) {
  final manual = ref.watch(manualBillDiscountProvider);
  if (manual != null) return manual;
  return ref.watch(autoBillDiscountProvider);
});

// Core VAT and Tax Breakdown Provider
final cartTaxBreakdownProvider = Provider<TaxBreakdown>((ref) {
  final cart = ref.watch(cartProvider);
  final settings = ref.watch(settingsProvider);
  final billDiscount = ref.watch(billDiscountProvider);

  final taxInputs = cart.map((item) {
    return TaxInputItem(
      productId: item.product?.id,
      name: item.itemName,
      quantity: item.pricingQuantity,
      unitPrice: item.itemPrice,
      itemDiscount: item.discount,
      taxStatus: item.taxStatus,
      customTaxRate: item.customTaxRate,
    );
  }).toList();

  return TaxCalculator.calculate(
    items: taxInputs,
    isVatEnabled: settings.isVatEnabled,
    defaultVatRate: settings.defaultVatRate,
    pricingType: settings.vatPricingType,
    billDiscount: billDiscount,
  );
});

// Total Subtotal after discount (used for Tax and Service Charge base)
final cartDiscountedSubtotalProvider = Provider<double>((ref) {
  final breakdown = ref.watch(cartTaxBreakdownProvider);
  return (breakdown.grossSubtotal - breakdown.totalDiscount).clamp(0.0, double.infinity);
});

// Service Charge Provider
final cartServiceChargeProvider = Provider<double>((ref) {
  final settings = ref.watch(settingsProvider);
  if (settings.serviceChargeRate <= 0) return 0.0;
  
  final breakdown = ref.watch(cartTaxBreakdownProvider);
  final baseAmount = (breakdown.grossSubtotal - breakdown.totalDiscount).clamp(0.0, double.infinity);
  return TaxCalculator.round2(baseAmount * (settings.serviceChargeRate / 100));
});

// Tax Provider (Returns output VAT amount)
final cartTaxProvider = Provider<double>((ref) {
  final breakdown = ref.watch(cartTaxBreakdownProvider);
  return breakdown.totalVat;
});

// Total provider (computed): breakdown.grandTotal + serviceCharge
final cartTotalProvider = Provider<double>((ref) {
  final breakdown = ref.watch(cartTaxBreakdownProvider);
  final serviceCharge = ref.watch(cartServiceChargeProvider);
  return TaxCalculator.round2(breakdown.grandTotal + serviceCharge);
});

// Item count provider (computed)
final cartItemCountProvider = Provider<int>((ref) {
  return ref.watch(cartProvider).length;
});
