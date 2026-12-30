import 'dart:convert';
import 'dart:math' as math;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_service.dart';

// ─── Data Models ──────────────────────────────────────────────────────────────

/// #1: Stock Run-Out Prediction & Auto-Reorder Suggestion
class StockRunoutPrediction {
  final int productId;
  final String name;
  final String? nameSinhala;
  final String unit;
  final double currentStock;
  final double dailyVelocity; // units sold per day (last 30d)
  final double daysRemaining;
  final double recommendedOrderQty;
  final double? costPrice;
  final int? supplierId;
  final String? supplierName;
  final String? supplierPhone;

  const StockRunoutPrediction({
    required this.productId,
    required this.name,
    this.nameSinhala,
    required this.unit,
    required this.currentStock,
    required this.dailyVelocity,
    required this.daysRemaining,
    required this.recommendedOrderQty,
    this.costPrice,
    this.supplierId,
    this.supplierName,
    this.supplierPhone,
  });

  String get displayName =>
      (nameSinhala != null && nameSinhala!.trim().isNotEmpty) ? nameSinhala! : name;

  bool get isUrgent => daysRemaining <= 3.0;
  double get estimatedOrderCost => (costPrice ?? 0) * recommendedOrderQty;
}

/// #2: Frequently Bought Together (Market Basket Upsell)
class SmartUpsellSuggestion {
  final int productId;
  final String name;
  final String? nameSinhala;
  final double price;
  final int coOccurrenceCount;

  const SmartUpsellSuggestion({
    required this.productId,
    required this.name,
    this.nameSinhala,
    required this.price,
    required this.coOccurrenceCount,
  });

  String get displayName =>
      (nameSinhala != null && nameSinhala!.trim().isNotEmpty) ? nameSinhala! : name;
}

/// #3: Price & Margin Guard Warning
enum PriceGuardSeverity { none, warning, critical }

class PriceGuardResult {
  final PriceGuardSeverity severity;
  final String titleSi;
  final String titleEn;
  final String detailSi;
  final String detailEn;

  const PriceGuardResult({
    required this.severity,
    required this.titleSi,
    required this.titleEn,
    required this.detailSi,
    required this.detailEn,
  });

  static const ok = PriceGuardResult(
    severity: PriceGuardSeverity.none,
    titleSi: '',
    titleEn: '',
    detailSi: '',
    detailEn: '',
  );

  bool get hasWarning => severity != PriceGuardSeverity.none;
  bool get isCritical => severity == PriceGuardSeverity.critical;
}

/// #4: Owner Security Watchdog Summary
class SecurityWatchdogSummary {
  final int manualDrawerOpensToday;
  final int cartClearsToday;
  final int itemRemovalsToday;
  final int highDiscountBillsToday;
  final double highDiscountTotalToday;
  final int returnsToday;
  final double returnsTotalToday;
  final List<String> recentAlertsSi;
  final List<String> recentAlertsEn;

  const SecurityWatchdogSummary({
    required this.manualDrawerOpensToday,
    required this.cartClearsToday,
    required this.itemRemovalsToday,
    required this.highDiscountBillsToday,
    required this.highDiscountTotalToday,
    required this.returnsToday,
    required this.returnsTotalToday,
    required this.recentAlertsSi,
    required this.recentAlertsEn,
  });

  int get totalFlaggedEvents =>
      manualDrawerOpensToday + cartClearsToday + highDiscountBillsToday + returnsToday;

  bool get hasAlerts => totalFlaggedEvents > 0 || itemRemovalsToday >= 5;
}

/// #5: Smart Expiry Clearance Advice
class ExpiryClearanceAdvice {
  final int productId;
  final String name;
  final String? nameSinhala;
  final String unit;
  final DateTime expiryDate;
  final int daysUntilExpiry;
  final double stockAtRisk;
  final double dailyVelocity;
  final double unitPrice;
  final double? costPrice;
  final int suggestedDiscountPercent; // 10, 15, 25, or 40
  final double potentialLossRs;

  const ExpiryClearanceAdvice({
    required this.productId,
    required this.name,
    this.nameSinhala,
    required this.unit,
    required this.expiryDate,
    required this.daysUntilExpiry,
    required this.stockAtRisk,
    required this.dailyVelocity,
    required this.unitPrice,
    this.costPrice,
    required this.suggestedDiscountPercent,
    required this.potentialLossRs,
  });

  String get displayName =>
      (nameSinhala != null && nameSinhala!.trim().isNotEmpty) ? nameSinhala! : name;
}

/// #6: Customer Credit Risk Assessment
enum CreditRiskLevel { good, medium, high }

class CustomerCreditRisk {
  final int customerId;
  final String name;
  final String? phone;
  final double balance;
  final int daysSinceLastPaymentOrDebt;
  final CreditRiskLevel level;
  final String badgeSi;
  final String badgeEn;

  const CustomerCreditRisk({
    required this.customerId,
    required this.name,
    this.phone,
    required this.balance,
    required this.daysSinceLastPaymentOrDebt,
    required this.level,
    required this.badgeSi,
    required this.badgeEn,
  });
}

/// #7: Mudalali Daily Business Briefing
class MudalaliDailyBriefing {
  final double todayRevenue;
  final double yesterdayRevenue;
  final double revenueChangePercent;
  final String? topProfitCategory;
  final double topCategoryProfit;
  final String? peakHourLabel;
  final int urgentRunoutCount;
  final int expiryRiskCount;
  final double expiryPotentialLoss;
  final int highRiskCreditCount;
  final double totalOverdueCredit;
  final List<String> insightsSi;
  final List<String> insightsEn;

  const MudalaliDailyBriefing({
    required this.todayRevenue,
    required this.yesterdayRevenue,
    required this.revenueChangePercent,
    this.topProfitCategory,
    required this.topCategoryProfit,
    this.peakHourLabel,
    required this.urgentRunoutCount,
    required this.expiryRiskCount,
    required this.expiryPotentialLoss,
    required this.highRiskCreditCount,
    required this.totalOverdueCredit,
    required this.insightsSi,
    required this.insightsEn,
  });
}

/// Combined Dashboard Smart Snapshot (loaded once per refresh for 0 UI lag)
class SmartDashboardBundle {
  final MudalaliDailyBriefing briefing;
  final List<StockRunoutPrediction> runoutPredictions;
  final List<ExpiryClearanceAdvice> expiryAdvices;
  final SecurityWatchdogSummary watchdog;
  final List<CustomerCreditRisk> riskyCustomers;

  const SmartDashboardBundle({
    required this.briefing,
    required this.runoutPredictions,
    required this.expiryAdvices,
    required this.watchdog,
    required this.riskyCustomers,
  });
}

// ─── Core Offline Intelligence Service ────────────────────────────────────────

class SmartIntelligenceService {
  SmartIntelligenceService._();
  static final SmartIntelligenceService instance = SmartIntelligenceService._();

  // Lightweight in-memory cache for co-occurrence pairs (rebuilt at most every 5 min)
  DateTime? _basketCacheAt;
  int? _basketCacheBranchId;
  Map<int, List<SmartUpsellSuggestion>> _basketMap = {};

  // ── #3: Pure Instant Price & Margin Guard ─────────────────────────────────

  static PriceGuardResult evaluateProductPricing({
    required double sellingPrice,
    double? costPrice,
    double? wholesalePrice,
    double? previousPrice,
  }) {
    if (sellingPrice <= 0) return PriceGuardResult.ok;

    if (costPrice != null && costPrice > 0) {
      if (sellingPrice < costPrice) {
        final loss = costPrice - sellingPrice;
        return PriceGuardResult(
          severity: PriceGuardSeverity.critical,
          titleSi: 'පාඩුවට විකිණීමේ අවදානමක්!',
          titleEn: 'Selling Below Cost Price!',
          detailSi:
              'විකුණුම් මිල (Rs. ${sellingPrice.toStringAsFixed(2)}) ගැනුම් මිලට (Rs. ${costPrice.toStringAsFixed(2)}) වඩා Rs. ${loss.toStringAsFixed(2)} කින් අඩුයි!',
          detailEn:
              'Selling price (Rs. ${sellingPrice.toStringAsFixed(2)}) is Rs. ${loss.toStringAsFixed(2)} below cost (Rs. ${costPrice.toStringAsFixed(2)}).',
        );
      }
      if (sellingPrice > costPrice * 4.5 && costPrice >= 50) {
        return PriceGuardResult(
          severity: PriceGuardSeverity.warning,
          titleSi: 'මිල වැරදී type වී ඇත්දැයි බලන්න',
          titleEn: 'Unusually High Selling Price',
          detailSi:
              'විකුණුම් මිල ගැනුම් මිල මෙන් ${(sellingPrice / costPrice).toStringAsFixed(1)}× ගුණයකි — බින්දුවක් වැඩිපුර වැදුණාදැයි පරීක්ෂා කරන්න.',
          detailEn:
              'Selling price is ${(sellingPrice / costPrice).toStringAsFixed(1)}× cost — double-check for an extra zero.',
        );
      }
    }

    if (wholesalePrice != null && wholesalePrice > 0 && costPrice != null && costPrice > 0) {
      if (wholesalePrice < costPrice) {
        return PriceGuardResult(
          severity: PriceGuardSeverity.warning,
          titleSi: 'තොග මිල ගැනුම් මිලට වඩා අඩුයි',
          titleEn: 'Wholesale Price Below Cost',
          detailSi:
              'තොග මිල (Rs. ${wholesalePrice.toStringAsFixed(2)}) ගැනුම් මිලට (Rs. ${costPrice.toStringAsFixed(2)}) වඩා අඩුයි.',
          detailEn:
              'Wholesale price (Rs. ${wholesalePrice.toStringAsFixed(2)}) is below cost price.',
        );
      }
    }

    if (previousPrice != null && previousPrice >= 50) {
      if (sellingPrice <= previousPrice * 0.2) {
        return PriceGuardResult(
          severity: PriceGuardSeverity.warning,
          titleSi: 'කලින් මිලට වඩා ඉතා අඩුයි',
          titleEn: 'Price Dropped Over 80%',
          detailSi:
              'කලින් මිල Rs. ${previousPrice.toStringAsFixed(2)} — බින්දුවක් අඩු වුණාදැයි පරීක්ෂා කරන්න.',
          detailEn:
              'Previous price was Rs. ${previousPrice.toStringAsFixed(2)} — check if a digit was missed.',
        );
      }
    }

    return PriceGuardResult.ok;
  }

  /// Evaluates whether a POS cart item discount pushes the net line total below cost.
  static PriceGuardResult evaluateCartDiscount({
    required double lineSubtotal,
    required double discountAmount,
    required double pricingQuantity,
    double? unitCostPrice,
  }) {
    if (discountAmount <= 0 || unitCostPrice == null || unitCostPrice <= 0) {
      return PriceGuardResult.ok;
    }
    final totalCost = unitCostPrice * pricingQuantity;
    final netTotal = (lineSubtotal - discountAmount).clamp(0.0, double.infinity);

    if (netTotal < totalCost - 0.01) {
      final loss = totalCost - netTotal;
      return PriceGuardResult(
        severity: PriceGuardSeverity.critical,
        titleSi: 'පාඩුවට විකිණේ! (Loss Alert)',
        titleEn: 'Selling Below Cost!',
        detailSi:
            'මේ වට්ටම දුන්නොත් ගැනුම් මිලට (Rs. ${totalCost.toStringAsFixed(2)}) වඩා Rs. ${loss.toStringAsFixed(2)} ක් පාඩු වේ.',
        detailEn:
            'This discount drops net total Rs. ${loss.toStringAsFixed(2)} below cost (Rs. ${totalCost.toStringAsFixed(2)}).',
      );
    }

    final marginPct = netTotal > 0 ? ((netTotal - totalCost) / netTotal) * 100 : 0.0;
    if (marginPct < 3.0) {
      return PriceGuardResult(
        severity: PriceGuardSeverity.warning,
        titleSi: 'ලාභය ඉතා අඩුයි (${marginPct.toStringAsFixed(1)}%)',
        titleEn: 'Very Thin Margin (${marginPct.toStringAsFixed(1)}%)',
        detailSi:
            'මෙම අයිතමයෙන් ලැබෙන ශුද්ධ ලාභය Rs. ${(netTotal - totalCost).toStringAsFixed(2)} ක් පමණි.',
        detailEn:
            'Net profit on this item is only Rs. ${(netTotal - totalCost).toStringAsFixed(2)}.',
      );
    }

    return PriceGuardResult.ok;
  }

  // ── #1: Stock Run-Out Predictor ───────────────────────────────────────────

  Future<List<StockRunoutPrediction>> getStockRunoutPredictions(
    int branchId, {
    int lookbackDays = 30,
    int maxDaysThreshold = 14,
  }) async {
    final db = await DatabaseService.instance.database;
    final sinceIso =
        DateTime.now().subtract(Duration(days: lookbackDays)).toIso8601String();

    final rows = await db.rawQuery('''
      SELECT
        p.id,
        p.name,
        p.name_sinhala,
        p.unit,
        p.stock,
        p.cost_price,
        p.supplier_id,
        sup.name AS supplier_name,
        sup.phone AS supplier_phone,
        COALESCE(SUM(si.quantity), 0) AS sold_qty
      FROM products p
      INNER JOIN sale_items si ON si.product_id = p.id
      INNER JOIN sales s ON s.id = si.sale_id
      LEFT JOIN suppliers sup ON sup.id = p.supplier_id
      WHERE p.branch_id = ?
        AND p.deleted = 0
        AND p.type = 'product'
        AND s.branch_id = ?
        AND s.deleted = 0
        AND s.created_at >= ?
      GROUP BY p.id
      HAVING sold_qty > 0
    ''', [branchId, branchId, sinceIso]);

    final List<StockRunoutPrediction> results = [];
    for (final r in rows) {
      final soldQty = (r['sold_qty'] as num?)?.toDouble() ?? 0.0;
      if (soldQty <= 0) continue;

      final velocity = soldQty / lookbackDays;
      if (velocity <= 0.05) continue;

      final currentStock = (r['stock'] as num?)?.toDouble() ?? 0.0;
      final daysLeft = currentStock <= 0 ? 0.0 : (currentStock / velocity);
      if (daysLeft > maxDaysThreshold) continue;

      // Recommend enough stock to cover 14 days
      final targetQty = velocity * 14.0;
      final needed = math.max(1.0, (targetQty - currentStock).ceilToDouble());

      results.add(
        StockRunoutPrediction(
          productId: r['id'] as int,
          name: (r['name'] as String?) ?? '',
          nameSinhala: r['name_sinhala'] as String?,
          unit: (r['unit'] as String?) ?? 'pcs',
          currentStock: currentStock,
          dailyVelocity: velocity,
          daysRemaining: daysLeft,
          recommendedOrderQty: needed,
          costPrice: (r['cost_price'] as num?)?.toDouble(),
          supplierId: r['supplier_id'] as int?,
          supplierName: r['supplier_name'] as String?,
          supplierPhone: r['supplier_phone'] as String?,
        ),
      );
    }

    results.sort((a, b) => a.daysRemaining.compareTo(b.daysRemaining));
    return results;
  }

  // ── #2: Frequently Bought Together (POS Upsell) ───────────────────────────

  Future<List<SmartUpsellSuggestion>> getUpsellSuggestionsForCart({
    required int branchId,
    required List<int> cartProductIds,
    int limit = 3,
  }) async {
    if (cartProductIds.isEmpty) return const [];

    final now = DateTime.now();
    final cacheExpired = _basketCacheAt == null ||
        _basketCacheBranchId != branchId ||
        now.difference(_basketCacheAt!).inMinutes >= 5;

    if (cacheExpired) {
      await _rebuildBasketCache(branchId);
    }

    final inCart = cartProductIds.toSet();
    final Map<int, SmartUpsellSuggestion> scores = {};

    for (final pid in cartProductIds) {
      final neighbors = _basketMap[pid];
      if (neighbors == null) continue;
      for (final sug in neighbors) {
        if (inCart.contains(sug.productId)) continue;
        final existing = scores[sug.productId];
        if (existing == null) {
          scores[sug.productId] = sug;
        } else {
          scores[sug.productId] = SmartUpsellSuggestion(
            productId: sug.productId,
            name: sug.name,
            nameSinhala: sug.nameSinhala,
            price: sug.price,
            coOccurrenceCount: existing.coOccurrenceCount + sug.coOccurrenceCount,
          );
        }
      }
    }

    final list = scores.values.toList()
      ..sort((a, b) => b.coOccurrenceCount.compareTo(a.coOccurrenceCount));
    return list.take(limit).toList();
  }

  void invalidateBasketCache() {
    _basketCacheAt = null;
  }

  Future<void> _rebuildBasketCache(int branchId) async {
    final db = await DatabaseService.instance.database;
    final rows = await db.rawQuery('''
      WITH recent_sales AS (
        SELECT id FROM sales
        WHERE branch_id = ? AND deleted = 0
        ORDER BY id DESC LIMIT 400
      ),
      p1_totals AS (
        SELECT si.product_id, COUNT(DISTINCT si.sale_id) AS total_bills
        FROM sale_items si
        INNER JOIN recent_sales rs ON rs.id = si.sale_id
        GROUP BY si.product_id
      )
      SELECT
        a.product_id AS p1,
        b.product_id AS p2,
        COUNT(DISTINCT a.sale_id) AS pair_count,
        pt.total_bills AS p1_total,
        p.name,
        p.name_sinhala,
        p.price
      FROM sale_items a
      INNER JOIN recent_sales rs ON rs.id = a.sale_id
      INNER JOIN p1_totals pt ON pt.product_id = a.product_id
      INNER JOIN sale_items b
        ON a.sale_id = b.sale_id AND a.product_id != b.product_id
      INNER JOIN products p
        ON p.id = b.product_id AND p.deleted = 0 AND p.stock > 0
      GROUP BY a.product_id, b.product_id
      HAVING pair_count >= 2 AND (pair_count * 1.0 / p1_total) >= 0.80
      ORDER BY (pair_count * 1.0 / p1_total) DESC, pair_count DESC
    ''', [branchId]);

    final Map<int, List<SmartUpsellSuggestion>> map = {};
    for (final r in rows) {
      final p1 = r['p1'] as int?;
      final p2 = r['p2'] as int?;
      if (p1 == null || p2 == null) continue;
      final list = map.putIfAbsent(p1, () => []);
      if (list.length >= 6) continue;
      list.add(
        SmartUpsellSuggestion(
          productId: p2,
          name: (r['name'] as String?) ?? '',
          nameSinhala: r['name_sinhala'] as String?,
          price: (r['price'] as num?)?.toDouble() ?? 0.0,
          coOccurrenceCount: (r['pair_count'] as num?)?.toInt() ?? 0,
        ),
      );
    }

    _basketMap = map;
    _basketCacheBranchId = branchId;
    _basketCacheAt = DateTime.now();
  }

  // ── #4: Owner Security Watchdog Events & Summary ──────────────────────────

  String _watchdogKey(int branchId, DateTime date) =>
      'watchdog_events_b${branchId}_${DateFormat('yyyy-MM-dd').format(date)}';

  Future<void> recordWatchdogEvent({
    required int branchId,
    required String type, // 'drawer_open' | 'cart_clear' | 'item_remove'
    String? staffName,
    String? detail,
  }) async {
    try {
      final now = DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      final key = _watchdogKey(branchId, now);
      final raw = prefs.getString(key);
      final List<dynamic> events =
          (raw != null && raw.isNotEmpty) ? (jsonDecode(raw) as List<dynamic>) : [];
      events.add({
        'type': type,
        'staff': staffName ?? 'Cashier',
        'detail': detail ?? '',
        'time': DateFormat('hh:mm a').format(now),
      });
      await prefs.setString(key, jsonEncode(events));
    } catch (_) {}
  }

  Future<SecurityWatchdogSummary> getWatchdogSummary(int branchId) async {
    final now = DateTime.now();
    final todayStartIso =
        DateTime(now.year, now.month, now.day).toIso8601String();
    final tomorrowStartIso =
        DateTime(now.year, now.month, now.day + 1).toIso8601String();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_watchdogKey(branchId, now));

    int drawerOpens = 0;
    int cartClears = 0;
    int itemRemovals = 0;
    final List<String> alertsSi = [];
    final List<String> alertsEn = [];

    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final e in list) {
          if (e is! Map) continue;
          final type = (e['type'] ?? '').toString();
          if (type == 'drawer_open') drawerOpens++;
          if (type == 'cart_clear') cartClears++;
          if (type == 'item_remove') itemRemovals++;
        }
      } catch (_) {}
    }

    final db = await DatabaseService.instance.database;

    // High-discount bills today (> 15% of gross or >= Rs. 500)
    int highDiscBills = 0;
    double highDiscTotal = 0.0;
    try {
      final discRows = await db.rawQuery('''
        SELECT COUNT(*) AS cnt, COALESCE(SUM(discount), 0) AS total_disc
        FROM sales
        WHERE branch_id = ?
          AND deleted = 0
          AND created_at >= ?
          AND created_at < ?
          AND (discount >= 500 OR (total + discount > 0 AND (discount / (total + discount)) >= 0.15))
      ''', [branchId, todayStartIso, tomorrowStartIso]);
      if (discRows.isNotEmpty) {
        highDiscBills = (discRows.first['cnt'] as num?)?.toInt() ?? 0;
        highDiscTotal = (discRows.first['total_disc'] as num?)?.toDouble() ?? 0.0;
      }
    } catch (_) {}

    // Returns today
    int returnsCount = 0;
    double returnsTotal = 0.0;
    try {
      final retRows = await db.rawQuery('''
        SELECT COUNT(*) AS cnt, COALESCE(SUM(total_refund), 0) AS total_ref
        FROM sales_returns
        WHERE branch_id = ?
          AND deleted = 0
          AND created_at >= ?
          AND created_at < ?
      ''', [branchId, todayStartIso, tomorrowStartIso]);
      if (retRows.isNotEmpty) {
        returnsCount = (retRows.first['cnt'] as num?)?.toInt() ?? 0;
        returnsTotal = (retRows.first['total_ref'] as num?)?.toDouble() ?? 0.0;
      }
    } catch (_) {}

    if (drawerOpens > 0) {
      alertsSi.add('බිලක් නැතුව ලාච්චුව (F9) අද $drawerOpens වතාවක් විවෘත කර ඇත.');
      alertsEn.add('Cash drawer opened manually (no sale) $drawerOpens time(s) today.');
    }
    if (cartClears > 0) {
      alertsSi.add('සම්පූර්ණ බිල් කූඩය (Cart Clear) අද $cartClears වතාවක් මකා දමා ඇත.');
      alertsEn.add('Full cart cleared $cartClears time(s) today.');
    }
    if (highDiscBills > 0) {
      alertsSi.add(
          'අසාමාන්‍ය ලොකු වට්ටම් (≥15% හෝ Rs.500+) සහිත බිල් $highDiscBills ක් (මුළු වට්ටම: Rs. ${highDiscTotal.toStringAsFixed(0)}).');
      alertsEn.add(
          '$highDiscBills high-discount bill(s) today totaling Rs. ${highDiscTotal.toStringAsFixed(0)}.');
    }
    if (returnsCount > 0) {
      alertsSi.add(
          'අද ආපසු භාරගත් බිල් (Returns) $returnsCount ක් (Rs. ${returnsTotal.toStringAsFixed(0)}).');
      alertsEn.add(
          '$returnsCount return/refund(s) today totaling Rs. ${returnsTotal.toStringAsFixed(0)}.');
    }

    return SecurityWatchdogSummary(
      manualDrawerOpensToday: drawerOpens,
      cartClearsToday: cartClears,
      itemRemovalsToday: itemRemovals,
      highDiscountBillsToday: highDiscBills,
      highDiscountTotalToday: highDiscTotal,
      returnsToday: returnsCount,
      returnsTotalToday: returnsTotal,
      recentAlertsSi: alertsSi,
      recentAlertsEn: alertsEn,
    );
  }

  // ── #5: Smart Expiry Clearance Advisor ────────────────────────────────────

  Future<List<ExpiryClearanceAdvice>> getExpiryClearanceAdvices(
    int branchId, {
    int windowDays = 14,
    Map<int, double>? precomputedVelocityMap,
  }) async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now();
    final cutoffIso = now.add(Duration(days: windowDays)).toIso8601String();

    final Map<int, double> velMap;
    if (precomputedVelocityMap != null) {
      velMap = precomputedVelocityMap;
    } else {
      final since30Iso = now.subtract(const Duration(days: 30)).toIso8601String();
      final velRows = await db.rawQuery('''
        SELECT si.product_id, COALESCE(SUM(si.quantity), 0) AS qty
        FROM sale_items si
        INNER JOIN sales s ON s.id = si.sale_id
        WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
        GROUP BY si.product_id
      ''', [branchId, since30Iso]);
      velMap = {};
      for (final r in velRows) {
        final pid = r['product_id'] as int?;
        if (pid != null) {
          velMap[pid] = ((r['qty'] as num?)?.toDouble() ?? 0.0) / 30.0;
        }
      }
    }

    // Expiring simple products
    final prodRows = await db.rawQuery('''
      SELECT id, name, name_sinhala, unit, stock, price, cost_price, expiry_date
      FROM products
      WHERE branch_id = ?
        AND deleted = 0
        AND stock > 0
        AND expiry_date IS NOT NULL
        AND expiry_date != ''
        AND expiry_date <= ?
    ''', [branchId, cutoffIso]);

    // Expiring batches
    final batchRows = await db.rawQuery('''
      SELECT
        b.product_id AS id,
        p.name,
        p.name_sinhala,
        p.unit,
        b.stock,
        COALESCE(b.selling_price, p.price) AS price,
        COALESCE(b.purchase_price, p.cost_price) AS cost_price,
        b.expiry_date
      FROM product_batches b
      INNER JOIN products p ON p.id = b.product_id
      WHERE b.branch_id = ?
        AND b.deleted = 0
        AND p.deleted = 0
        AND b.stock > 0
        AND b.expiry_date IS NOT NULL
        AND b.expiry_date != ''
        AND b.expiry_date <= ?
    ''', [branchId, cutoffIso]);

    final List<ExpiryClearanceAdvice> advices = [];
    final Set<int> seenIds = {};

    for (final r in [...batchRows, ...prodRows]) {
      final pid = r['id'] as int?;
      if (pid == null || seenIds.contains(pid)) continue;
      final expStr = r['expiry_date'] as String?;
      final expDate = expStr != null ? DateTime.tryParse(expStr) : null;
      if (expDate == null) continue;

      final daysLeft = expDate.difference(now).inDays;
      if (daysLeft < 0) continue; // already expired — handled by Expiry Management

      final stock = (r['stock'] as num?)?.toDouble() ?? 0.0;
      final vel = velMap[pid] ?? 0.0;
      final expectedSoldBeforeExpiry = vel * math.max(1, daysLeft);
      final atRisk = (stock - expectedSoldBeforeExpiry).clamp(0.0, stock);
      if (atRisk <= 0.1) continue;

      seenIds.add(pid);
      final price = (r['price'] as num?)?.toDouble() ?? 0.0;
      final cost = (r['cost_price'] as num?)?.toDouble();
      final suggestedPct = daysLeft <= 3
          ? 25
          : daysLeft <= 7
              ? 15
              : 10;
      final loss = atRisk * (cost != null && cost > 0 ? cost : price * 0.75);

      advices.add(
        ExpiryClearanceAdvice(
          productId: pid,
          name: (r['name'] as String?) ?? '',
          nameSinhala: r['name_sinhala'] as String?,
          unit: (r['unit'] as String?) ?? 'pcs',
          expiryDate: expDate,
          daysUntilExpiry: daysLeft,
          stockAtRisk: atRisk,
          dailyVelocity: vel,
          unitPrice: price,
          costPrice: cost,
          suggestedDiscountPercent: suggestedPct,
          potentialLossRs: loss,
        ),
      );
    }

    advices.sort((a, b) => a.daysUntilExpiry.compareTo(b.daysUntilExpiry));
    return advices;
  }

  // ── #6: Customer Credit Risk Assessment ───────────────────────────────────

  Future<Map<int, CustomerCreditRisk>> getCustomerCreditRisks(int branchId) async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now();

    final rows = await db.rawQuery('''
      SELECT
        c.id,
        c.name,
        c.phone,
        c.total_debt AS balance,
        cp.last_payment_at,
        cs.oldest_credit_at,
        cs.latest_credit_at
      FROM customers c
      LEFT JOIN (
        SELECT customer_id, MAX(payment_date) AS last_payment_at
        FROM customer_payments
        GROUP BY customer_id
      ) cp ON cp.customer_id = c.id
      LEFT JOIN (
        SELECT customer_id, MIN(created_at) AS oldest_credit_at, MAX(created_at) AS latest_credit_at
        FROM sales
        WHERE payment_method = 'credit' AND deleted = 0
        GROUP BY customer_id
      ) cs ON cs.customer_id = c.id
      WHERE c.branch_id = ?
        AND c.deleted = 0
        AND c.total_debt > 0
      ORDER BY c.total_debt DESC
    ''', [branchId]);

    final Map<int, CustomerCreditRisk> map = {};
    for (final r in rows) {
      final id = r['id'] as int?;
      if (id == null) continue;
      final balance = (r['balance'] as num?)?.toDouble() ?? 0.0;
      final lastPay = DateTime.tryParse((r['last_payment_at'] as String?) ?? '');
      final latestCredit = DateTime.tryParse((r['latest_credit_at'] as String?) ?? '');
      final oldestCredit = DateTime.tryParse((r['oldest_credit_at'] as String?) ?? '');
      final refDate = lastPay ?? latestCredit ?? oldestCredit ?? now;
      final days = math.max(0, now.difference(refDate).inDays);

      CreditRiskLevel level;
      String badgeSi;
      String badgeEn;
      if (days >= 30 || balance >= 25000) {
        level = CreditRiskLevel.high;
        badgeSi = days >= 30 ? 'අවදානම් (දින $days පරණයි)' : 'විශාල ණය අවදානම';
        badgeEn = days >= 30 ? 'High Risk (${days}d overdue)' : 'High Balance Risk';
      } else if (days >= 14 || balance >= 10000) {
        level = CreditRiskLevel.medium;
        badgeSi = 'පරක්කු වෙමින් (දින $days)';
        badgeEn = 'Due Soon (${days}d)';
      } else {
        level = CreditRiskLevel.good;
        badgeSi = 'විශ්වාසවන්ත';
        badgeEn = 'Good Standing';
      }

      map[id] = CustomerCreditRisk(
        customerId: id,
        name: (r['name'] as String?) ?? '',
        phone: r['phone'] as String?,
        balance: balance,
        daysSinceLastPaymentOrDebt: days,
        level: level,
        badgeSi: badgeSi,
        badgeEn: badgeEn,
      );
    }
    return map;
  }

  /// Generates a polite Sinhala/English WhatsApp credit reminder message.
  static String buildCreditReminderWhatsAppMessage({
    required String customerName,
    required double balance,
    required String shopName,
    required bool isSi,
    int daysOverdue = 0,
  }) {
    final amt = NumberFormat('#,##0.00').format(balance);
    if (isSi) {
      final daysNote = daysOverdue >= 14 ? ' (දින $daysOverdue ක් ගත වී ඇත)' : '';
      return 'ආයුබෝවන් $customerName,\n\n'
          '$shopName වෙතින් කාරුණික මතක් කිරීමකි.\n'
          'ඔබගේ ගිණුමේ දැනට ගෙවීමට ඇති ශේෂය: *Rs. $amt*$daysNote.\n\n'
          'ඔබට පහසු වේලාවක එය පියවා දෙන මෙන් කාරුණිකව ඉල්ලා සිටිමු. ස්තූතියි! 🙏';
    }
    return 'Hello $customerName,\n\n'
        'Friendly reminder from *$shopName*.\n'
        'Your current outstanding credit balance is *Rs. $amt*.\n\n'
        'We kindly appreciate your settlement at your earliest convenience. Thank you!';
  }

  // ── #7: Mudalali Daily Business Briefing + Full Dashboard Bundle ──────────

  Future<SmartDashboardBundle> loadDashboardBundle(int branchId) async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now();
    final todayStartIso =
        DateTime(now.year, now.month, now.day).toIso8601String();
    final yesterdayStartIso =
        DateTime(now.year, now.month, now.day - 1).toIso8601String();
    final tomorrowStartIso =
        DateTime(now.year, now.month, now.day + 1).toIso8601String();
    final last7Iso = now.subtract(const Duration(days: 7)).toIso8601String();

    // Run independent smart modules in parallel for fast load.
    // Reuse 30-day velocity computed inside runout predictions for expiry advice.
    final runoutFuture = getStockRunoutPredictions(branchId);
    final watchdogFuture = getWatchdogSummary(branchId);
    final creditMapFuture = getCustomerCreditRisks(branchId);

    // Today vs yesterday revenue (index-friendly range bounds)
    final revRows = await db.rawQuery('''
      SELECT
        COALESCE(SUM(CASE WHEN created_at >= ? THEN total ELSE 0 END), 0) AS today_rev,
        COALESCE(SUM(CASE WHEN created_at < ? THEN total ELSE 0 END), 0) AS yest_rev
      FROM sales
      WHERE branch_id = ? AND deleted = 0
        AND created_at >= ? AND created_at < ?
    ''', [
      todayStartIso,
      todayStartIso,
      branchId,
      yesterdayStartIso,
      tomorrowStartIso,
    ]);

    final todayRev = (revRows.first['today_rev'] as num?)?.toDouble() ?? 0.0;
    final yestRev = (revRows.first['yest_rev'] as num?)?.toDouble() ?? 0.0;
    final changePct = yestRev > 0
        ? ((todayRev - yestRev) / yestRev) * 100.0
        : (todayRev > 0 ? 100.0 : 0.0);

    // Top profit category (today or last 7 days fallback)
    String? topCat;
    double topCatProfit = 0.0;
    try {
      final catRows = await db.rawQuery('''
        SELECT
          COALESCE(p.category, 'General') AS cat,
          COALESCE(SUM((si.price - COALESCE(si.cost_price, p.cost_price, 0)) * si.quantity - COALESCE(si.discount, 0)), 0) AS profit
        FROM sale_items si
        INNER JOIN sales s ON s.id = si.sale_id
        LEFT JOIN products p ON p.id = si.product_id
        WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
        GROUP BY cat
        ORDER BY profit DESC
        LIMIT 1
      ''', [branchId, last7Iso]);
      if (catRows.isNotEmpty) {
        topCat = catRows.first['cat'] as String?;
        topCatProfit = (catRows.first['profit'] as num?)?.toDouble() ?? 0.0;
      }
    } catch (_) {}

    // Peak hour over last 7 days
    String? peakHourLabel;
    try {
      final hrRows = await db.rawQuery('''
        SELECT CAST(strftime('%H', created_at) AS INTEGER) AS hr, COUNT(*) AS cnt
        FROM sales
        WHERE branch_id = ? AND deleted = 0 AND created_at >= ?
        GROUP BY hr
        ORDER BY cnt DESC
        LIMIT 1
      ''', [branchId, last7Iso]);
      if (hrRows.isNotEmpty && hrRows.first['hr'] != null) {
        final hr = (hrRows.first['hr'] as num).toInt();
        final start = DateFormat('h a').format(DateTime(2026, 1, 1, hr));
        final end = DateFormat('h a').format(DateTime(2026, 1, 1, (hr + 2) % 24));
        peakHourLabel = '$start – $end';
      }
    } catch (_) {}

    final runout = await runoutFuture;
    final sharedVelocityMap = {
      for (final r in runout) r.productId: r.dailyVelocity,
    };
    final expiry = await getExpiryClearanceAdvices(
      branchId,
      precomputedVelocityMap:
          sharedVelocityMap.isNotEmpty ? sharedVelocityMap : null,
    );
    final watchdog = await watchdogFuture;
    final creditMap = await creditMapFuture;

    final riskyList = creditMap.values
        .where((c) => c.level != CreditRiskLevel.good)
        .toList()
      ..sort((a, b) => b.balance.compareTo(a.balance));

    final urgentRunout = runout.where((r) => r.isUrgent).length;
    final expiryLoss = expiry.fold<double>(0.0, (sum, e) => sum + e.potentialLossRs);
    final highRiskCreditCount =
        creditMap.values.where((c) => c.level == CreditRiskLevel.high).length;
    final totalOverdue =
        riskyList.fold<double>(0.0, (sum, c) => sum + c.balance);

    // Build concise Sinhala & English executive bullets
    final List<String> insightsSi = [];
    final List<String> insightsEn = [];

    if (yestRev > 0) {
      final sign = changePct >= 0 ? '+' : '';
      final wordSi = changePct >= 0 ? 'වැඩියි' : 'අඩුයි';
      insightsSi.add(
          'ඊයේට වඩා අද වෙළඳාම $sign${changePct.toStringAsFixed(0)}% කින් $wordSi (අද: Rs. ${NumberFormat('#,##0').format(todayRev)}).');
      insightsEn.add(
          'Today’s sales are $sign${changePct.toStringAsFixed(0)}% vs yesterday (Rs. ${NumberFormat('#,##0').format(todayRev)}).');
    } else if (todayRev > 0) {
      insightsSi.add(
          'අද මේ වන විට මුළු විකුණුම් Rs. ${NumberFormat('#,##0').format(todayRev)} ක් වාර්තා වී ඇත.');
      insightsEn.add(
          'Today’s sales have reached Rs. ${NumberFormat('#,##0').format(todayRev)} so far.');
    }

    if (topCat != null && topCatProfit > 0) {
      insightsSi.add(
          'පහුගිය දින 7 තුළ වැඩිම ලාභයක් ගෙනාවේ "$topCat" කාණ්ඩයයි (Rs. ${NumberFormat('#,##0').format(topCatProfit)}).');
      insightsEn.add(
          'Top profit category (7d): "$topCat" (Rs. ${NumberFormat('#,##0').format(topCatProfit)}).');
    }

    if (peakHourLabel != null) {
      insightsSi.add('ඔබේ කඩේ වැඩිම පාරිභෝගික තදබදය ඇත්තේ $peakHourLabel අතරයි.');
      insightsEn.add('Your shop’s busiest peak window is $peakHourLabel.');
    }

    if (urgentRunout > 0) {
      insightsSi.add(
          'වේගයෙන් විකිණෙන බඩු $urgentRunout ක් තව දින 3ක් ඇතුළත ඉවර වීමට ආසන්නයි — ඉක්මනින් ඇණවුම් කරන්න.');
      insightsEn.add(
          '$urgentRunout fast-moving item(s) will run out within 3 days — reorder soon.');
    }

    if (expiry.isNotEmpty) {
      insightsSi.add(
          'දින 14ක් ඇතුළත Expire වී පාඩු වීමට ඉඩ ඇති භාණ්ඩ ${expiry.length} ක් ඇත (අවදානම: Rs. ${NumberFormat('#,##0').format(expiryLoss)}).');
      insightsEn.add(
          '${expiry.length} item(s) risk expiring unsold within 14d (est. loss Rs. ${NumberFormat('#,##0').format(expiryLoss)}).');
    }

    if (highRiskCreditCount > 0) {
      insightsSi.add(
          'පරක්කු වූ අවදානම් ණය ගනුදෙනුකරුවන් $highRiskCreditCount දෙනෙක් සිටී — WhatsApp මතක් කිරීමක් යවන්න.');
      insightsEn.add(
          '$highRiskCreditCount high-risk overdue credit customer(s) — send a WhatsApp reminder.');
    }

    if (insightsSi.isEmpty) {
      insightsSi.add('අද බිල් කිහිපයක් ගැසූ පසු ඔබේ කඩේ Smart ව්‍යාපාරික විශ්ලේෂණය මෙහි දිස්වේ.');
      insightsEn.add('Complete a few bills to unlock live Smart Business Insights here.');
    }

    return SmartDashboardBundle(
      briefing: MudalaliDailyBriefing(
        todayRevenue: todayRev,
        yesterdayRevenue: yestRev,
        revenueChangePercent: changePct,
        topProfitCategory: topCat,
        topCategoryProfit: topCatProfit,
        peakHourLabel: peakHourLabel,
        urgentRunoutCount: urgentRunout,
        expiryRiskCount: expiry.length,
        expiryPotentialLoss: expiryLoss,
        highRiskCreditCount: highRiskCreditCount,
        totalOverdueCredit: totalOverdue,
        insightsSi: insightsSi,
        insightsEn: insightsEn,
      ),
      runoutPredictions: runout,
      expiryAdvices: expiry,
      watchdog: watchdog,
      riskyCustomers: riskyList,
    );
  }
}
