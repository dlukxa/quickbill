import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/sale.dart';
import '../models/cart_item.dart';
import '../models/employee.dart';
import 'product_provider.dart';
import 'customer_provider.dart';
import 'employee_provider.dart';
import 'branch_provider.dart';
import 'report_provider.dart';
import 'preference_provider.dart';

// All sales provider (capped & header-only for low RAM; full items load on-demand from SQLite)
final salesProvider = FutureProvider.autoDispose<List<Sale>>((ref) async {
  final db = ref.watch(databaseServiceProvider);
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return await db.getAllSales(branchId, limit: 300, includeItems: false);
});

// Today's sales provider
final todaySalesProvider = FutureProvider<List<Sale>>((ref) async {
  final db = ref.watch(databaseServiceProvider);
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return await db.getSalesToday(branchId);
});

// Recent sales provider (for Returns screen — header-only, items fetched on demand)
final recentSalesProvider = FutureProvider.autoDispose<List<Sale>>((ref) async {
  final db = ref.watch(databaseServiceProvider);
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return await db.getAllSales(branchId, limit: 150, includeItems: false);
});

// Today's stats provider
final todayStatsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final db = ref.watch(databaseServiceProvider);
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return await db.getTodayStats(branchId);
});

// Sale by ID provider
final saleByIdProvider = FutureProvider.family<Sale?, int>((ref, id) async {
  final db = ref.watch(databaseServiceProvider);
  return await db.getSaleById(id);
});

// Sale actions
class SaleActions {
  final Ref ref;

  SaleActions(this.ref);

  Future<String> generateBillNumber() async {
    final db = ref.read(databaseServiceProvider);
    final entityCode = ref.read(settingsProvider).entityCode;
    return await db.generateBillNumber(entityCode);
  }

  Future<Sale> createSale({
    required List<CartItem> cartItems,
    required double total,
    double discount = 0,
    double tax = 0,
    double serviceCharge = 0,
    double taxableAmount = 0.0,
    double taxExemptAmount = 0.0,
    double taxZeroRatedAmount = 0.0,
    bool? isVatEnabled,
    double? vatRate,
    String? pricingType,
    String? invoiceType,
    String? customerTin,
    String? customerVatNumber,
    String paymentMethod = 'cash',
    int? customerId,
    String? customerName,
    String? customerPhone,
    String? notes,
    bool allowNegativeStockOverride = false,
    bool skipInvalidate = false,
  }) async {
    final billNumber = await generateBillNumber();
    final db = ref.read(databaseServiceProvider);
    final employeeAsync = ref.read(currentEmployeeProvider);
    final employee = employeeAsync.value;
    final settings = ref.read(settingsProvider);

    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;

    final sale = Sale(
      billNumber: billNumber,
      branchId: branchId,
      total: total,
      discount: discount,
      tax: tax,
      serviceCharge: serviceCharge,
      taxableAmount: taxableAmount,
      taxExemptAmount: taxExemptAmount,
      taxZeroRatedAmount: taxZeroRatedAmount,
      isVatEnabled: isVatEnabled ?? settings.isVatEnabled,
      vatRate: vatRate ?? settings.defaultVatRate,
      pricingType: pricingType ?? settings.vatPricingType,
      invoiceType: invoiceType ?? settings.vatInvoiceMode,
      customerTin: customerTin,
      customerVatNumber: customerVatNumber,
      itemsCount: cartItems.length,
      paymentMethod: paymentMethod,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      notes: notes,
      employeeId: employee?.id,
      cashierName: employee?.name,
    );

    final staffCanOversell = employee != null &&
        employee.role != EmployeeRole.owner &&
        employee.rawPermissions.canSellOutOfStock;
    final allowOversell =
        settings.allowNegativeStock || staffCanOversell || allowNegativeStockOverride;
    final saleId = await db.insertSale(
      sale,
      cartItems,
      allowNegativeStock: allowOversell,
    );

    if (!skipInvalidate) {
      invalidateAfterSales();
    }

    return sale.copyWith(id: saleId);
  }

  /// Invalidates sales, product, customer, and analytics providers once after
  /// one or more sales have been committed (avoids N redundant catalog reloads
  /// when saving multiple Quick Bills back-to-back).
  void invalidateAfterSales() {
    ref.invalidate(salesProvider);
    ref.invalidate(todaySalesProvider);
    ref.invalidate(todayStatsProvider);
    ref.invalidate(productsProvider);
    ref.invalidate(lowStockProductsProvider);
    ref.invalidate(customersProvider);

    // Invalidate report and analytics providers
    ref.invalidate(salesChartProvider);
    ref.invalidate(categorySalesProvider);
    ref.invalidate(inventoryAlertsProvider);
    ref.invalidate(summaryProfitabilityProvider);
    ref.invalidate(topProductsProvider);
    ref.invalidate(topCustomersProvider);
    ref.invalidate(profitLossProvider);
  }

  Future<List<Sale>> getSalesByRange(DateTime start, DateTime end) async {
    final db = ref.read(databaseServiceProvider);
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    return await db.getSalesByRange(start, end, branchId);
  }

  Future<Map<String, dynamic>> getVatReport({DateTime? startDate, DateTime? endDate}) async {
    final db = ref.read(databaseServiceProvider);
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    return await db.getVatReport(startDate: startDate, endDate: endDate, branchId: branchId);
  }
}

// Sale actions provider
final saleActionsProvider = Provider((ref) => SaleActions(ref));

// VAT Report provider family for date ranges
final vatReportProvider = FutureProvider.family<Map<String, dynamic>, DateTimeRange?>((ref, range) async {
  final actions = ref.watch(saleActionsProvider);
  return await actions.getVatReport(startDate: range?.start, endDate: range?.end);
});
