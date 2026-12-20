import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../database_service.dart';

/// Intents recognized by QuickBill's lightweight offline Sinhala/Singlish Mini-NLP engine.
/// Runs 100% locally in Dart + SQLite (< 15ms on typical Core i3/i5 PCs, 0 extra model download).
enum NlpQueryIntent {
  topStockValue,
  topStockQty,
  inventoryValueReason,
  todaySalesProfit,
  yesterdaySalesProfit,
  todayExpenses,
  lowStock,
  expiringSoon,
  bestSellers,
  customerDebt,
  recentStockAdds,
  recentBills,
  productLookup,
  deadStock,
  belowCostSales,
  highDiscountBills,
  unknown,
}

class NlpQuickPrompt {
  final String label;
  final String query;
  final IconData icon;

  const NlpQuickPrompt({
    required this.label,
    required this.query,
    required this.icon,
  });
}

class NlpResultRow {
  final String label;
  final String? detail;
  final String value;
  final String? badge;
  final Color? badgeColor;

  const NlpResultRow({
    required this.label,
    this.detail,
    required this.value,
    this.badge,
    this.badgeColor,
  });
}

class NlpQueryResult {
  final NlpQueryIntent intent;
  final String title;
  final String headline;
  final String subtitle;
  final List<NlpResultRow> rows;
  final int elapsedMs;
  final String? actionLabel;
  final int? navIndex;
  final bool isEmpty;

  const NlpQueryResult({
    required this.intent,
    required this.title,
    required this.headline,
    required this.subtitle,
    required this.rows,
    required this.elapsedMs,
    this.actionLabel,
    this.navIndex,
    this.isEmpty = false,
  });
}

class _IntentRule {
  final NlpQueryIntent intent;
  final List<String> phrases;
  final List<String> keywords;
  final List<String> boostKeywords;

  const _IntentRule({
    required this.intent,
    this.phrases = const [],
    this.keywords = const [],
    this.boostKeywords = const [],
  });
}

class OfflineNlpQueryService {
  OfflineNlpQueryService._();

  static final NumberFormat _money = NumberFormat('#,##0.00', 'en_US');
  static final NumberFormat _qty = NumberFormat('#,##0.##', 'en_US');

  static String _fmtRs(num value) => 'Rs. ${_money.format(value)}';

  static String _fmtQty(num value, [String? unit]) {
    final u = (unit ?? 'pcs').trim();
    return '${_qty.format(value)} $u';
  }

  /// Ready-to-click Sinhala/Singlish suggestions shown in the Ask QuickBill palette.
  static const List<NlpQuickPrompt> suggestions = [
    NlpQuickPrompt(
      label: 'ලොකුම තොගය',
      query: 'ලොකුම තොගය මොකක්ද',
      icon: Icons.inventory_2_rounded,
    ),
    NlpQuickPrompt(
      label: 'ඇයි තොගය වැඩි?',
      query: 'ඇයි inventory එක මෙච්චර වැඩි',
      icon: Icons.analytics_rounded,
    ),
    NlpQuickPrompt(
      label: 'අද ලාභය සහ විකුණුම්',
      query: 'අද ලාභය කීයද',
      icon: Icons.trending_up_rounded,
    ),
    NlpQuickPrompt(
      label: 'ඊයේ විකුණුම්',
      query: 'ඊයේ විකුණුම් කීයද',
      icon: Icons.history_rounded,
    ),
    NlpQuickPrompt(
      label: 'අඩු / ඉවර බඩු',
      query: 'අඩු තොග මොනවද',
      icon: Icons.warning_amber_rounded,
    ),
    NlpQuickPrompt(
      label: 'Expire වෙන බඩු',
      query: 'ළඟදි expire වෙන බඩු',
      icon: Icons.event_busy_rounded,
    ),
    NlpQuickPrompt(
      label: 'වැඩියෙන්ම විකිණුණු',
      query: 'වැඩියෙන්ම විකිණුණු බඩු',
      icon: Icons.local_fire_department_rounded,
    ),
    NlpQuickPrompt(
      label: 'ලැබීමට ඇති ණය',
      query: 'ණය කීයද',
      icon: Icons.people_alt_rounded,
    ),
    NlpQuickPrompt(
      label: 'අද වියදම්',
      query: 'අද වියදම් කීයද',
      icon: Icons.payments_rounded,
    ),
    NlpQuickPrompt(
      label: 'අලුතින් දැමූ තොග',
      query: 'අලුතින් දැමූ stock',
      icon: Icons.add_box_rounded,
    ),
    NlpQuickPrompt(
      label: 'භාණ්ඩයක් ගැන අහන්න',
      query: 'සීනි කීයක් තියෙනවද',
      icon: Icons.search_rounded,
    ),
    NlpQuickPrompt(
      label: 'විකුණෙන්නේ නැති බඩු',
      query: 'විකුණෙන්නේ නැති බඩු',
      icon: Icons.hourglass_disabled_rounded,
    ),
    NlpQuickPrompt(
      label: 'පාඩුවට විකුණපු බිල්',
      query: 'පාඩුවට විකුණපු බිල්',
      icon: Icons.report_problem_outlined,
    ),
  ];

  static const List<_IntentRule> _rules = [
    _IntentRule(
      intent: NlpQueryIntent.inventoryValueReason,
      phrases: [
        'inventory wadi',
        'inventory wadi wela',
        'thogaya wadi',
        'thoga wadi',
        'stock wadi wela',
        'ai wadi',
        'why inventory',
        'why stock',
        'mechchara wadi',
        'මෙච්චර වැඩි',
        'වැඩි වෙලා',
        'වැඩි වුණේ',
        'වැඩි උනේ',
        'තොගය වැඩි',
        'ඇයි වැඩි',
        'stock value',
        'inventory value',
      ],
      keywords: [
        'ai',
        'ayi',
        'why',
        'reason',
        'hethuwa',
        'හේතුව',
        'ඇයි',
        'මෙච්චර',
        'mechchara',
        'valuation',
        'watina',
        'watinakama',
        'වටිනාකම',
        'total',
      ],
      boostKeywords: ['inventory', 'stock', 'thoga', 'thogaya', 'තොග', 'තොගය', 'wadi', 'වැඩි'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.topStockValue,
      phrases: [
        'lokuma thogaya',
        'lokuma thoga',
        'lokuma stock',
        'loku thogaya',
        'wadima watina',
        'ලොකුම තොගය',
        'ලොකුම තොග',
        'ලොකුම බඩු',
        'වැඩිම වටිනාකම',
        'වැඩිම තොග',
        'highest stock',
        'top stock',
        'biggest stock',
        'most expensive stock',
      ],
      keywords: ['lokuma', 'loku', 'biggest', 'highest', 'top', 'ලොකුම', 'ලොකු', 'වටිනාම', 'wadima', 'වැඩිම'],
      boostKeywords: ['thoga', 'thogaya', 'stock', 'inventory', 'badu', 'තොග', 'තොගය', 'බඩු'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.topStockQty,
      phrases: [
        'wadima qty',
        'wadima count',
        'wadima pramanaya',
        'වැඩිම ප්‍රමාණය',
        'වැඩිම ගණන',
        'highest quantity',
        'most qty',
        'most units',
      ],
      keywords: ['qty', 'quantity', 'count', 'units', 'pcs', 'pramanaya', 'ගණන', 'ප්‍රමාණය'],
      boostKeywords: ['wadima', 'වැඩිම', 'top', 'most', 'loku', 'lokuma', 'stock', 'තොග'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.yesterdaySalesProfit,
      phrases: [
        'iye wikunum',
        'iye labaya',
        'iye labhaya',
        'iye adayama',
        'ඊයේ විකුණුම්',
        'ඊයේ ලාභය',
        'ඊයේ ආදායම',
        'yesterday sales',
        'yesterday profit',
      ],
      keywords: ['iye', 'eeeye', 'yesterday', 'ඊයේ', 'ඊයෙ'],
      boostKeywords: ['sale', 'sales', 'wikunum', 'labhaya', 'labaya', 'profit', 'විකුණුම්', 'ලාභය', 'ආදායම'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.todayExpenses,
      phrases: [
        'ada wiyadam',
        'ada viyadam',
        'අද වියදම්',
        'today expense',
        'today expenses',
        'wiyadam kiyada',
        'viyadam kiyada',
      ],
      keywords: ['wiyadam', 'viyadam', 'wiyadama', 'expense', 'expenses', 'cost', 'වියදම්', 'වියදම'],
      boostKeywords: ['ada', 'today', 'අද', 'මේ'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.todaySalesProfit,
      phrases: [
        'ada labhaya',
        'ada labaya',
        'ada wikunum',
        'ada adayama',
        'අද ලාභය',
        'අද විකුණුම්',
        'අද ආදායම',
        'today sales',
        'today profit',
        'today revenue',
        'labhaya kiyada',
        'wikunum kiyada',
      ],
      keywords: [
        'labhaya',
        'labaya',
        'laba',
        'profit',
        'adayama',
        'revenue',
        'sales',
        'sale',
        'wikunum',
        'vikunum',
        'income',
        'ලාභය',
        'ලාභ',
        'විකුණුම්',
        'ආදායම',
        'අද',
        'ada',
        'today',
      ],
      boostKeywords: ['kiyada', 'කීයද', 'ada', 'අද', 'today'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.lowStock,
      phrases: [
        'adu thoga',
        'adu stock',
        'iwara wena',
        'iwara badu',
        'අඩු තොග',
        'ඉවර වෙන',
        'ඉවර වු',
        'ඉවර වූ',
        'low stock',
        'out of stock',
        'need reorder',
      ],
      keywords: ['adu', 'low', 'iwara', 'empty', 'shortage', 'reorder', 'zero', 'අඩු', 'ඉවර', 'හිඟ'],
      boostKeywords: ['stock', 'thoga', 'badu', 'තොග', 'බඩු', 'item', 'product'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.expiringSoon,
      phrases: [
        'kal ikuth',
        'kal paninna',
        'expiring soon',
        'expire wena',
        'කල් ඉකුත්',
        'expire වෙන',
      ],
      keywords: ['expire', 'expiry', 'expiring', 'expired', 'exp', 'kal', 'ikuth', 'කල්', 'ඉකුත්', 'දින'],
      boostKeywords: ['batch', 'badu', 'බඩු', 'lagadi', 'ළඟදි', 'soon'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.bestSellers,
      phrases: [
        'wadiyenma wikununu',
        'wadima wikununu',
        'best seller',
        'best selling',
        'top selling',
        'fast moving',
        'වැඩියෙන්ම විකිණුණු',
        'වැඩිම විකිණුණු',
        'වැඩියෙන්ම ගිය',
      ],
      keywords: ['seller', 'sellers', 'selling', 'wikununu', 'vikununu', 'popular', 'fast', 'විකිණුණු', 'විකුණුන'],
      boostKeywords: ['wadiyenma', 'best', 'top', 'වැඩියෙන්ම', 'වැඩිම'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.customerDebt,
      phrases: [
        'naya kiyada',
        'labenna athi naya',
        'ණය කීයද',
        'ලැබීමට ඇති ණය',
        'customer debt',
        'credit balance',
        'total debt',
      ],
      keywords: ['naya', 'credit', 'debt', 'owe', 'due', 'balance', 'ණය', 'ගෙවන්න', 'ලැබීමට'],
      boostKeywords: ['customer', 'paribogika', 'පාරිභෝගික', 'kiyada', 'කීයද'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.recentStockAdds,
      phrases: [
        'aluthin damu',
        'aluth stock',
        'aluthin stock',
        'අලුතින් දැමූ',
        'අලුත් තොග',
        'recent stock',
        'last restock',
        'stock added',
      ],
      keywords: ['aluth', 'aluthin', 'damu', 'dapu', 'restock', 'added', 'grn', 'අලුත්', 'අලුතින්', 'දැමූ', 'දැම්ම'],
      boostKeywords: ['stock', 'thoga', 'තොග', 'batch', 'badu', 'බඩු'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.deadStock,
      phrases: [
        'wikunenne nathi',
        'wikunune nathi',
        'dead stock',
        'slow moving',
        'විකුණෙන්නේ නැති',
        'විකුණුනේ නැති',
        'ගියේ නැති',
      ],
      keywords: ['dead', 'slow', 'nathi', 'නැති', 'hira', 'හිර'],
      boostKeywords: ['stock', 'badu', 'තොග', 'බඩු', 'wikunenne', 'විකුණෙන්නේ'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.belowCostSales,
      phrases: [
        'paduwata wikunapu',
        'paduwata dunna',
        'below cost',
        'loss sale',
        'පාඩුවට විකුණපු',
        'පාඩුවට දුන්න',
        'cost එකට වඩා අඩු',
      ],
      keywords: ['padu', 'paduwata', 'loss', 'below', 'පාඩු', 'පාඩුවට'],
      boostKeywords: ['cost', 'bill', 'sale', 'wikunapu', 'බිල්', 'විකුණපු'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.highDiscountBills,
      phrases: [
        'wadi discount',
        'high discount',
        'වැඩි වට්ටම්',
        'වැඩි discount',
      ],
      keywords: ['discount', 'wattam', 'වට්ටම්'],
      boostKeywords: ['wadi', 'high', 'වැඩි', 'bill', 'බිල්'],
    ),
    _IntentRule(
      intent: NlpQueryIntent.recentBills,
      phrases: [
        'anthima bill',
        'last bills',
        'recent bills',
        'අන්තිම බිල්',
        'බිල් ගණන',
      ],
      keywords: ['bill', 'bills', 'invoice', 'invoices', 'anthima', 'recent', 'last', 'බිල්', 'ඉන්වොයිස්', 'අන්තිම'],
      boostKeywords: ['ada', 'today', 'අද', 'latest'],
    ),
  ];

  /// Normalizes Sinhala/Singlish/English input into lowercase clean text.
  static String _normalize(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'[?!.,;:()\[\]{}"\x27/\\]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Small bounded Levenshtein distance (fast, only used for short tokens).
  static int _editDistance(String a, String b) {
    if (a == b) return 0;
    if ((a.length - b.length).abs() > 2) return 3;
    final m = a.length;
    final n = b.length;
    final dp = List.generate(m + 1, (i) => List<int>.filled(n + 1, 0));
    for (var i = 0; i <= m; i++) {
      dp[i][0] = i;
    }
    for (var j = 0; j <= n; j++) {
      dp[0][j] = j;
    }
    for (var i = 1; i <= m; i++) {
      for (var j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = dp[i - 1][j] + 1;
        if (dp[i][j - 1] + 1 < v) v = dp[i][j - 1] + 1;
        if (dp[i - 1][j - 1] + cost < v) v = dp[i - 1][j - 1] + cost;
        dp[i][j] = v;
      }
    }
    return dp[m][n];
  }

  static bool _tokenMatches(String token, String candidate) {
    if (token == candidate) return true;
    if (token.length >= 4 && candidate.length >= 4) {
      if (token.startsWith(candidate) || candidate.startsWith(token)) {
        return true;
      }
      // Only fuzzy-match ASCII tokens to avoid mangling Sinhala combining marks.
      final isAscii = token.codeUnits.every((c) => c < 128) &&
          candidate.codeUnits.every((c) => c < 128);
      if (isAscii && token.length >= 4 && candidate.length >= 4) {
        final maxDist = token.length >= 6 ? 2 : 1;
        return _editDistance(token, candidate) <= maxDist;
      }
    }
    return false;
  }

  /// Classifies a natural-language query into an [NlpQueryIntent].
  static NlpQueryIntent detectIntent(String rawQuery) {
    final normalized = _normalize(rawQuery);
    if (normalized.isEmpty) return NlpQueryIntent.unknown;
    final tokens = normalized.split(' ');

    var bestIntent = NlpQueryIntent.unknown;
    var bestScore = 0;

    for (final rule in _rules) {
      var score = 0;
      for (final phrase in rule.phrases) {
        if (normalized.contains(phrase)) {
          score += 10;
        }
      }
      for (final kw in rule.keywords) {
        if (tokens.any((t) => _tokenMatches(t, kw)) ||
            (kw.contains(' ') && normalized.contains(kw))) {
          score += 4;
        }
      }
      for (final bk in rule.boostKeywords) {
        if (tokens.any((t) => _tokenMatches(t, bk))) {
          score += 2;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestIntent = rule.intent;
      }
    }

    return bestScore >= 4 ? bestIntent : NlpQueryIntent.unknown;
  }

  /// Executes the detected intent directly against local SQLite and returns a structured result.
  static Future<NlpQueryResult> answer(String rawQuery, {int branchId = 1}) async {
    final sw = Stopwatch()..start();
    final intent = detectIntent(rawQuery);
    final db = await DatabaseService.instance.database;

    NlpQueryResult result;
    switch (intent) {
      case NlpQueryIntent.topStockValue:
        result = await _queryTopStockValue(db, branchId, sw);
        break;
      case NlpQueryIntent.topStockQty:
        result = await _queryTopStockQty(db, branchId, sw);
        break;
      case NlpQueryIntent.inventoryValueReason:
        result = await _queryInventoryValueReason(db, branchId, sw);
        break;
      case NlpQueryIntent.todaySalesProfit:
        result = await _queryDaySalesProfit(db, branchId, DateTime.now(), 'අද විකුණුම් සහ ලාභය', sw);
        break;
      case NlpQueryIntent.yesterdaySalesProfit:
        final yesterday = DateTime.now().subtract(const Duration(days: 1));
        result = await _queryDaySalesProfit(db, branchId, yesterday, 'ඊයේ විකුණුම් සහ ලාභය', sw);
        break;
      case NlpQueryIntent.todayExpenses:
        result = await _queryTodayExpenses(db, branchId, sw);
        break;
      case NlpQueryIntent.lowStock:
        result = await _queryLowStock(db, branchId, sw);
        break;
      case NlpQueryIntent.expiringSoon:
        result = await _queryExpiringSoon(db, branchId, sw);
        break;
      case NlpQueryIntent.bestSellers:
        result = await _queryBestSellers(db, branchId, sw);
        break;
      case NlpQueryIntent.customerDebt:
        result = await _queryCustomerDebt(db, branchId, sw);
        break;
      case NlpQueryIntent.recentStockAdds:
        result = await _queryRecentStockAdds(db, branchId, sw);
        break;
      case NlpQueryIntent.recentBills:
        result = await _queryRecentBills(db, branchId, sw);
        break;
      case NlpQueryIntent.productLookup:
        result = await _queryProductLookup(db, branchId, rawQuery, sw);
        break;
      case NlpQueryIntent.deadStock:
        result = await _queryDeadStock(db, branchId, sw);
        break;
      case NlpQueryIntent.belowCostSales:
        result = await _queryBelowCostSales(db, branchId, sw);
        break;
      case NlpQueryIntent.highDiscountBills:
        result = await _queryHighDiscountBills(db, branchId, sw);
        break;
      case NlpQueryIntent.unknown:
        // Fallback: try product lookup if the user typed a product name directly
        final fallbackProduct = await _queryProductLookup(db, branchId, rawQuery, sw);
        if (!fallbackProduct.isEmpty) {
          return fallbackProduct;
        }
        if (sw.isRunning) sw.stop();
        result = NlpQueryResult(
          intent: NlpQueryIntent.unknown,
          title: 'ප්‍රශ්නය තේරුණේ නැහැ',
          headline: 'පහත ප්‍රශ්න වලින් එකක් උත්සාහ කරන්න',
          subtitle: 'සිංහල, Singlish හෝ English වලින් අහන්න — භාණ්ඩයක නමක් දාලත් අහන්න පුළුවන්.',
          rows: const [],
          elapsedMs: sw.elapsedMilliseconds,
          isEmpty: true,
        );
        break;
    }
    return result;
  }

  static Future<NlpQueryResult> _queryTopStockValue(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT
        name,
        category,
        stock,
        unit,
        COALESCE(NULLIF(cost_price, 0), price) AS unit_cost,
        price,
        (stock * COALESCE(NULLIF(cost_price, 0), price)) AS stock_val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
      ORDER BY stock_val DESC
      LIMIT 8
    ''', [branchId]) as List<Map<String, dynamic>>;

    final totalRes = await db.rawQuery('''
      SELECT
        COUNT(*) AS sku_count,
        COALESCE(SUM(stock * COALESCE(NULLIF(cost_price, 0), price)), 0) AS total_val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
    ''', [branchId]) as List<Map<String, dynamic>>;

    final totalVal = (totalRes.first['total_val'] as num?)?.toDouble() ?? 0.0;
    final skuCount = (totalRes.first['sku_count'] as num?)?.toInt() ?? 0;
    sw.stop();

    if (rows.isEmpty) {
      return NlpQueryResult(
        intent: NlpQueryIntent.topStockValue,
        title: 'ලොකුම තොගය (වටිනාකම අනුව)',
        headline: 'තොග නොමැත',
        subtitle: 'දැනට තොග තියෙන භාණ්ඩ හමු වුණේ නැහැ.',
        rows: const [],
        elapsedMs: sw.elapsedMilliseconds,
        actionLabel: 'තොග කළමනාකරණයට යන්න',
        navIndex: 2,
        isEmpty: true,
      );
    }

    final top = rows.first;
    final topVal = (top['stock_val'] as num?)?.toDouble() ?? 0.0;
    final topPct = totalVal > 0 ? (topVal / totalVal * 100) : 0.0;

    return NlpQueryResult(
      intent: NlpQueryIntent.topStockValue,
      title: 'ලොකුම තොගය (වටිනාකම අනුව)',
      headline: '${top['name']} — ${_fmtRs(topVal)}',
      subtitle:
          'මුළු තොග වටිනාකම ${_fmtRs(totalVal)} ($skuCount SKUs) න් ${topPct.toStringAsFixed(1)}% ක් මේ භාණ්ඩයේ.',
      rows: rows.map((r) {
        final v = (r['stock_val'] as num?)?.toDouble() ?? 0.0;
        final pct = totalVal > 0 ? (v / totalVal * 100) : 0.0;
        final cat = (r['category'] as String?)?.trim();
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail:
              '${_fmtQty((r['stock'] as num?) ?? 0, r['unit']?.toString())}${cat != null && cat.isNotEmpty ? ' • $cat' : ''}',
          value: _fmtRs(v),
          badge: '${pct.toStringAsFixed(1)}%',
          badgeColor: Colors.amber,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
    );
  }

  static Future<NlpQueryResult> _queryTopStockQty(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT name, category, stock, unit,
             (stock * COALESCE(NULLIF(cost_price, 0), price)) AS stock_val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
      ORDER BY stock DESC
      LIMIT 8
    ''', [branchId]) as List<Map<String, dynamic>>;
    sw.stop();

    if (rows.isEmpty) {
      return NlpQueryResult(
        intent: NlpQueryIntent.topStockQty,
        title: 'වැඩිම ප්‍රමාණයක් ඇති භාණ්ඩ',
        headline: 'තොග නොමැත',
        subtitle: 'දැනට තොග තියෙන භාණ්ඩ නැහැ.',
        rows: const [],
        elapsedMs: sw.elapsedMilliseconds,
        actionLabel: 'තොග කළමනාකරණයට යන්න',
        navIndex: 2,
        isEmpty: true,
      );
    }

    final top = rows.first;
    return NlpQueryResult(
      intent: NlpQueryIntent.topStockQty,
      title: 'වැඩිම ප්‍රමාණයක් ඇති භාණ්ඩ',
      headline: '${top['name']} — ${_fmtQty((top['stock'] as num?) ?? 0, top['unit']?.toString())}',
      subtitle: 'තොගයේ වැඩිම ඒකක (qty) ගණනක් තියෙන භාණ්ඩ 8.',
      rows: rows.map((r) {
        final v = (r['stock_val'] as num?)?.toDouble() ?? 0.0;
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail: 'වටිනාකම: ${_fmtRs(v)}',
          value: _fmtQty((r['stock'] as num?) ?? 0, r['unit']?.toString()),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
    );
  }

  static Future<NlpQueryResult> _queryInventoryValueReason(dynamic db, int branchId, Stopwatch sw) async {
    final totalRes = await db.rawQuery('''
      SELECT
        COUNT(*) AS sku_count,
        COALESCE(SUM(stock * COALESCE(NULLIF(cost_price, 0), price)), 0) AS cost_val,
        COALESCE(SUM(stock * price), 0) AS retail_val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
    ''', [branchId]) as List<Map<String, dynamic>>;

    final catRows = await db.rawQuery('''
      SELECT
        COALESCE(NULLIF(TRIM(category), ''), 'Uncategorized') AS cat,
        COUNT(*) AS items,
        COALESCE(SUM(stock * COALESCE(NULLIF(cost_price, 0), price)), 0) AS val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
      GROUP BY cat
      ORDER BY val DESC
      LIMIT 4
    ''', [branchId]) as List<Map<String, dynamic>>;

    final topItemRows = await db.rawQuery('''
      SELECT name, stock, unit,
             (stock * COALESCE(NULLIF(cost_price, 0), price)) AS val
      FROM products
      WHERE branch_id = ? AND deleted = 0 AND stock > 0
      ORDER BY val DESC
      LIMIT 3
    ''', [branchId]) as List<Map<String, dynamic>>;

    final since = DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
    final recentAddRes = await db.rawQuery('''
      SELECT
        COUNT(*) AS cnt,
        COALESCE(SUM(quantity_change), 0) AS total_qty
      FROM stock_history
      WHERE branch_id = ? AND quantity_change > 0 AND created_at >= ?
    ''', [branchId, since]) as List<Map<String, dynamic>>;

    final costVal = (totalRes.first['cost_val'] as num?)?.toDouble() ?? 0.0;
    final retailVal = (totalRes.first['retail_val'] as num?)?.toDouble() ?? 0.0;
    final skuCount = (totalRes.first['sku_count'] as num?)?.toInt() ?? 0;
    final recentCnt = (recentAddRes.first['cnt'] as num?)?.toInt() ?? 0;
    final recentQty = (recentAddRes.first['total_qty'] as num?)?.toDouble() ?? 0.0;
    sw.stop();

    final resultRows = <NlpResultRow>[];
    for (final c in catRows) {
      final v = (c['val'] as num?)?.toDouble() ?? 0.0;
      final pct = costVal > 0 ? (v / costVal * 100) : 0.0;
      resultRows.add(NlpResultRow(
        label: '${c['cat']}',
        detail: 'වර්ගය (Category) • ${c['items']} භාණ්ඩ',
        value: _fmtRs(v),
        badge: '${pct.toStringAsFixed(1)}%',
        badgeColor: Colors.blueAccent,
      ));
    }
    for (final p in topItemRows) {
      final v = (p['val'] as num?)?.toDouble() ?? 0.0;
      final pct = costVal > 0 ? (v / costVal * 100) : 0.0;
      resultRows.add(NlpResultRow(
        label: '${p['name']}',
        detail: 'වැඩිම බර දරන භාණ්ඩය • ${_fmtQty((p['stock'] as num?) ?? 0, p['unit']?.toString())}',
        value: _fmtRs(v),
        badge: '${pct.toStringAsFixed(1)}%',
        badgeColor: Colors.amber,
      ));
    }
    if (recentCnt > 0) {
      resultRows.add(NlpResultRow(
        label: 'පසුගිය දින 7 තුළ අලුතින් දැමූ තොග',
        detail: 'වෙනස්කම් $recentCnt ක් (Restock / Adjust)',
        value: '+${_qty.format(recentQty)} units',
        badge: 'Recent',
        badgeColor: Colors.greenAccent,
      ));
    }

    return NlpQueryResult(
      intent: NlpQueryIntent.inventoryValueReason,
      title: 'තොග වටිනාකම වැඩි වෙන්න ප්‍රධාන හේතු',
      headline: 'මුළු තොග වටිනාකම: ${_fmtRs(costVal)}',
      subtitle: 'විකුණුම් වටිනාකම ${_fmtRs(retailVal)} ($skuCount SKUs). පහළ තියෙන්නේ වැඩිම කොටසක් තියෙන categories සහ භාණ්ඩ.',
      rows: resultRows,
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
      isEmpty: skuCount == 0,
    );
  }

  static Future<NlpQueryResult> _queryDaySalesProfit(
    dynamic db,
    int branchId,
    DateTime day,
    String title,
    Stopwatch sw,
  ) async {
    final start = DateTime(day.year, day.month, day.day).toIso8601String();
    final end = DateTime(day.year, day.month, day.day + 1).toIso8601String();
    final dayStr = DateFormat('yyyy-MM-dd').format(day);

    final salesRes = await db.rawQuery('''
      SELECT
        COUNT(*) AS bill_count,
        COALESCE(SUM(total), 0) AS revenue,
        COALESCE(SUM(discount), 0) AS total_discount
      FROM sales
      WHERE branch_id = ? AND deleted = 0 AND created_at >= ? AND created_at < ?
    ''', [branchId, start, end]) as List<Map<String, dynamic>>;

    final cogsRes = await db.rawQuery('''
      SELECT
        COALESCE(SUM(si.quantity * si.cost_price), 0) AS cogs
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ? AND s.created_at < ?
    ''', [branchId, start, end]) as List<Map<String, dynamic>>;

    final expRes = await db.rawQuery('''
      SELECT COALESCE(SUM(amount), 0) AS expenses
      FROM expenses
      WHERE branch_id = ? AND deleted = 0 AND date LIKE ?
    ''', [branchId, '$dayStr%']) as List<Map<String, dynamic>>;

    final billCount = (salesRes.first['bill_count'] as num?)?.toInt() ?? 0;
    final revenue = (salesRes.first['revenue'] as num?)?.toDouble() ?? 0.0;
    final discount = (salesRes.first['total_discount'] as num?)?.toDouble() ?? 0.0;
    final cogs = (cogsRes.first['cogs'] as num?)?.toDouble() ?? 0.0;
    final expenses = (expRes.first['expenses'] as num?)?.toDouble() ?? 0.0;
    final grossProfit = revenue - cogs;
    final netProfit = grossProfit - expenses;
    final margin = revenue > 0 ? (grossProfit / revenue * 100) : 0.0;
    sw.stop();

    return NlpQueryResult(
      intent: title.startsWith('ඊයේ')
          ? NlpQueryIntent.yesterdaySalesProfit
          : NlpQueryIntent.todaySalesProfit,
      title: title,
      headline: '${_fmtRs(revenue)}  •  ලාභය: ${_fmtRs(grossProfit)}',
      subtitle: 'බිල් $billCount ක් ($dayStr) • Gross margin ${margin.toStringAsFixed(1)}%',
      rows: [
        NlpResultRow(
          label: 'මුළු විකුණුම් (Revenue)',
          detail: 'බිල්පත් $billCount ක්',
          value: _fmtRs(revenue),
        ),
        NlpResultRow(
          label: 'දළ ලාභය (Gross Profit)',
          detail: 'Cost ${_fmtRs(cogs)} අඩු කළාම',
          value: _fmtRs(grossProfit),
          badge: '${margin.toStringAsFixed(1)}%',
          badgeColor: grossProfit >= 0 ? Colors.greenAccent : Colors.redAccent,
        ),
        NlpResultRow(
          label: 'වියදම් (Expenses)',
          detail: 'එදින වාර්තා වූ වියදම්',
          value: _fmtRs(expenses),
        ),
        NlpResultRow(
          label: 'ශුද්ධ ලාභය (Net Profit)',
          detail: 'දළ ලාභය - වියදම්',
          value: _fmtRs(netProfit),
          badgeColor: netProfit >= 0 ? Colors.greenAccent : Colors.redAccent,
        ),
        if (discount > 0)
          NlpResultRow(
            label: 'දුන් වට්ටම් (Discounts)',
            value: _fmtRs(discount),
          ),
      ],
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'Dashboard පුවරුවට යන්න',
      navIndex: 1,
    );
  }

  static Future<NlpQueryResult> _queryTodayExpenses(dynamic db, int branchId, Stopwatch sw) async {
    final dayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final rows = await db.rawQuery('''
      SELECT category, note, amount
      FROM expenses
      WHERE branch_id = ? AND deleted = 0 AND date LIKE ?
      ORDER BY amount DESC
      LIMIT 8
    ''', [branchId, '$dayStr%']) as List<Map<String, dynamic>>;

    final totalRes = await db.rawQuery('''
      SELECT COALESCE(SUM(amount), 0) AS total, COUNT(*) AS cnt
      FROM expenses
      WHERE branch_id = ? AND deleted = 0 AND date LIKE ?
    ''', [branchId, '$dayStr%']) as List<Map<String, dynamic>>;

    final total = (totalRes.first['total'] as num?)?.toDouble() ?? 0.0;
    final cnt = (totalRes.first['cnt'] as num?)?.toInt() ?? 0;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.todayExpenses,
      title: 'අද වියදම්',
      headline: _fmtRs(total),
      subtitle: cnt == 0 ? 'අද වියදම් කිසිවක් සටහන් කර නැහැ.' : 'අද වියදම් සටහන් $cnt ක්.',
      rows: rows.map((r) {
        final note = (r['note'] as String?)?.trim();
        return NlpResultRow(
          label: (r['category'] ?? 'Expense').toString(),
          detail: note != null && note.isNotEmpty ? note : null,
          value: _fmtRs((r['amount'] as num?) ?? 0),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'වියදම් කොටසට යන්න',
      navIndex: 6,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryLowStock(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT name, stock, min_stock, unit
      FROM products
      WHERE branch_id = ? AND deleted = 0
        AND stock <= CASE WHEN min_stock > 0 THEN min_stock ELSE 5 END
      ORDER BY stock ASC
      LIMIT 10
    ''', [branchId]) as List<Map<String, dynamic>>;

    final countRes = await db.rawQuery('''
      SELECT
        COUNT(*) AS low_cnt,
        SUM(CASE WHEN stock <= 0 THEN 1 ELSE 0 END) AS out_cnt
      FROM products
      WHERE branch_id = ? AND deleted = 0
        AND stock <= CASE WHEN min_stock > 0 THEN min_stock ELSE 5 END
    ''', [branchId]) as List<Map<String, dynamic>>;

    final lowCnt = (countRes.first['low_cnt'] as num?)?.toInt() ?? 0;
    final outCnt = (countRes.first['out_cnt'] as num?)?.toInt() ?? 0;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.lowStock,
      title: 'අඩු තොග සහ ඉවර වූ භාණ්ඩ',
      headline: lowCnt == 0 ? 'සියල්ල සුරක්ෂිතයි ✓' : 'භාණ්ඩ $lowCnt ක් අඩුයි (ඉවර වූ: $outCnt)',
      subtitle: lowCnt == 0
          ? 'අඩු තොග මට්ටමේ භාණ්ඩ නැහැ.'
          : 'ඉක්මනින් නැවත ඇණවුම් කළ යුතු භාණ්ඩ.',
      rows: rows.map((r) {
        final stock = (r['stock'] as num?)?.toDouble() ?? 0.0;
        final isOut = stock <= 0;
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail: 'අවම මට්ටම: ${_fmtQty((r['min_stock'] as num?) ?? 5, r['unit']?.toString())}',
          value: _fmtQty(stock, r['unit']?.toString()),
          badge: isOut ? 'ඉවරයි' : 'අඩුයි',
          badgeColor: isOut ? Colors.redAccent : Colors.orangeAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryExpiringSoon(dynamic db, int branchId, Stopwatch sw) async {
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    final limitStr = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 30)));

    final rows = await db.rawQuery('''
      SELECT
        p.name AS product_name,
        b.batch_number,
        b.expiry_date,
        b.stock,
        p.unit
      FROM product_batches b
      INNER JOIN products p ON p.id = b.product_id
      WHERE b.branch_id = ? AND b.deleted = 0 AND p.deleted = 0
        AND b.stock > 0
        AND b.expiry_date IS NOT NULL
        AND TRIM(b.expiry_date) != ''
        AND substr(b.expiry_date, 1, 10) <= ?
      ORDER BY b.expiry_date ASC
      LIMIT 10
    ''', [branchId, limitStr]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.expiringSoon,
      title: 'කල් ඉකුත් වන Batches (දින 30 ඇතුළත)',
      headline: rows.isEmpty ? 'කල් ඉකුත් වන තොග නැහැ ✓' : 'Batches ${rows.length} ක් අවධානයෙන්!',
      subtitle: rows.isEmpty
          ? 'ඉදිරි දින 30 ඇතුළත expire වන batch නැහැ.'
          : 'දින $todayStr සිට ඉදිරි දින 30 දක්වා expire වන හෝ දැනටමත් expire වූ batches.',
      rows: rows.map((r) {
        final exp = (r['expiry_date'] ?? '').toString();
        final expDate = exp.length >= 10 ? exp.substring(0, 10) : exp;
        final isExpired = expDate.compareTo(todayStr) < 0;
        return NlpResultRow(
          label: '${r['product_name']}',
          detail: 'Batch: ${r['batch_number']} • Exp: $expDate',
          value: _fmtQty((r['stock'] as num?) ?? 0, r['unit']?.toString()),
          badge: isExpired ? 'Expired' : 'ළඟදි',
          badgeColor: isExpired ? Colors.redAccent : Colors.orangeAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'Batches කොටසට යන්න',
      navIndex: 8,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryBestSellers(dynamic db, int branchId, Stopwatch sw) async {
    final since = DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT
        si.product_name,
        COALESCE(SUM(si.quantity), 0) AS total_qty,
        COALESCE(SUM(si.total), 0) AS total_rev
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
      GROUP BY si.product_id, si.product_name
      ORDER BY total_rev DESC
      LIMIT 8
    ''', [branchId, since]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.bestSellers,
      title: 'වැඩියෙන්ම විකිණුණු භාණ්ඩ (පසුගිය දින 7)',
      headline: rows.isEmpty
          ? 'විකුණුම් දත්ත නැහැ'
          : '${rows.first['product_name']} — ${_fmtRs((rows.first['total_rev'] as num?) ?? 0)}',
      subtitle: 'පසුගිය දින 7 තුළ වැඩිම ආදායමක් ලබා දුන් භාණ්ඩ.',
      rows: rows.map((r) {
        return NlpResultRow(
          label: (r['product_name'] ?? '').toString(),
          detail: 'විකිණුණු ගණන: ${_qty.format((r['total_qty'] as num?) ?? 0)}',
          value: _fmtRs((r['total_rev'] as num?) ?? 0),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'විකුණුම් වාර්තාවට යන්න',
      navIndex: 3,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryCustomerDebt(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT name, phone, total_debt
      FROM customers
      WHERE branch_id = ? AND deleted = 0 AND total_debt > 0
      ORDER BY total_debt DESC
      LIMIT 8
    ''', [branchId]) as List<Map<String, dynamic>>;

    final totalRes = await db.rawQuery('''
      SELECT COUNT(*) AS cnt, COALESCE(SUM(total_debt), 0) AS total_debt
      FROM customers
      WHERE branch_id = ? AND deleted = 0 AND total_debt > 0
    ''', [branchId]) as List<Map<String, dynamic>>;

    final totalDebt = (totalRes.first['total_debt'] as num?)?.toDouble() ?? 0.0;
    final cnt = (totalRes.first['cnt'] as num?)?.toInt() ?? 0;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.customerDebt,
      title: 'ලැබීමට ඇති පාරිභෝගික ණය',
      headline: _fmtRs(totalDebt),
      subtitle: cnt == 0 ? 'දැනට ණය තියෙන පාරිභෝගිකයන් නැහැ ✓' : 'පාරිභෝගිකයන් $cnt දෙනෙකුගෙන් ලැබිය යුතුයි.',
      rows: rows.map((r) {
        final phone = (r['phone'] as String?)?.trim();
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail: phone != null && phone.isNotEmpty ? phone : null,
          value: _fmtRs((r['total_debt'] as num?) ?? 0),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'පාරිභෝගික කොටසට යන්න',
      navIndex: 4,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryRecentStockAdds(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT
        p.name AS product_name,
        p.unit,
        sh.quantity_change,
        sh.type,
        sh.notes,
        sh.created_at
      FROM stock_history sh
      INNER JOIN products p ON p.id = sh.product_id
      WHERE sh.branch_id = ? AND sh.quantity_change > 0
      ORDER BY sh.created_at DESC
      LIMIT 8
    ''', [branchId]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.recentStockAdds,
      title: 'අලුතින් දැමූ තොග (Recent Stock Additions)',
      headline: rows.isEmpty ? 'සටහන් නැහැ' : 'අන්තිම වතාවේ එකතු කළ තොග ${rows.length} ක්',
      subtitle: 'තොගය වැඩි වෙච්ච මෑතම stock_history වාර්තා.',
      rows: rows.map((r) {
        final created = (r['created_at'] ?? '').toString();
        final dateStr = created.length >= 16 ? created.substring(0, 16).replaceAll('T', ' ') : created;
        final notes = (r['notes'] as String?)?.trim();
        return NlpResultRow(
          label: '${r['product_name']}',
          detail: '$dateStr${notes != null && notes.isNotEmpty ? ' • $notes' : ''}',
          value: '+${_fmtQty((r['quantity_change'] as num?) ?? 0, r['unit']?.toString())}',
          badge: '${r['type'] ?? 'add'}',
          badgeColor: Colors.greenAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'Timeline කොටසට යන්න',
      navIndex: 9,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryRecentBills(dynamic db, int branchId, Stopwatch sw) async {
    final rows = await db.rawQuery('''
      SELECT bill_number, total, payment_method, customer_name, created_at
      FROM sales
      WHERE branch_id = ? AND deleted = 0
      ORDER BY created_at DESC
      LIMIT 8
    ''', [branchId]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.recentBills,
      title: 'අන්තිම බිල්පත්',
      headline: rows.isEmpty ? 'බිල්පත් නැහැ' : 'අන්තිම බිල් ${rows.length} ක්',
      subtitle: 'විකුණුම් වාර්තාවෙන් සම්පූර්ණ විස්තර බලන්න පුළුවන්.',
      rows: rows.map((r) {
        final created = (r['created_at'] ?? '').toString();
        final timeStr = created.length >= 16 ? created.substring(0, 16).replaceAll('T', ' ') : created;
        final cust = (r['customer_name'] as String?)?.trim();
        return NlpResultRow(
          label: '#${r['bill_number']}',
          detail: '$timeStr${cust != null && cust.isNotEmpty ? ' • $cust' : ''}',
          value: _fmtRs((r['total'] as num?) ?? 0),
          badge: '${r['payment_method'] ?? 'cash'}'.toUpperCase(),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'විකුණුම් වාර්තාවට යන්න',
      navIndex: 3,
      isEmpty: rows.isEmpty,
    );
  }

  static const Set<String> _productQueryStopWords = {
    'kiyada', 'keeyada', 'kiyak', 'keeyak', 'kochchara', 'kochcharada',
    'thiyenawada', 'thiyenawa', 'thiyeda', 'tiyenawada', 'tiyeda', 'athda',
    'mila', 'ganan', 'gana', 'price', 'cost', 'stock', 'qty', 'quantity',
    'expire', 'expiry', 'kawadda', 'kawda', 'monawada', 'mokakda', 'mokadda',
    'eka', 'eke', 'ekak', 'ganna', 'balanna', 'mata', 'ape', 'kade',
    'කීයද', 'කීයක්', 'කොච්චර', 'කොච්චරද', 'තියෙනවද', 'තියෙනවා', 'තියෙද',
    'මිල', 'ගණන්', 'ගාණ', 'කවද්ද', 'මොනවද', 'මොකක්ද', 'එක', 'එකේ',
    'බලන්න', 'මට', 'අපේ', 'කඩේ', 'වල', 'ගැන', 'හරි', 'ද', 'in', 'is', 'the',
    'how', 'much', 'many', 'left', 'available', 'of', 'for', 'check',
  };

  static Future<NlpQueryResult> _queryProductLookup(
    dynamic db,
    int branchId,
    String rawQuery,
    Stopwatch sw,
  ) async {
    final normalized = _normalize(rawQuery);
    final tokens = normalized
        .split(' ')
        .where((t) => t.length >= 2 && !_productQueryStopWords.contains(t))
        .toList();

    if (tokens.isEmpty) {
      if (sw.isRunning) sw.stop();
      return NlpQueryResult(
        intent: NlpQueryIntent.productLookup,
        title: 'භාණ්ඩ සෙවුම',
        headline: 'භාණ්ඩයක නමක් දාන්න',
        subtitle: 'උදා: "සීනි කීයක් තියෙනවද?", "panadol මිල කීයද?"',
        rows: const [],
        elapsedMs: sw.elapsedMilliseconds,
        isEmpty: true,
      );
    }

    final searchTerm = tokens.join(' ');
    final likeArg = '%$searchTerm%';

    final rows = await db.rawQuery('''
      SELECT id, name, name_sinhala, category, stock, min_stock, unit, price, cost_price, base_barcode
      FROM products
      WHERE branch_id = ? AND deleted = 0
        AND (
          LOWER(name) LIKE ?
          OR LOWER(COALESCE(name_sinhala, '')) LIKE ?
          OR LOWER(COALESCE(name_english, '')) LIKE ?
          OR LOWER(COALESCE(search_aliases, '')) LIKE ?
          OR LOWER(COALESCE(normalized_terms, '')) LIKE ?
          OR LOWER(COALESCE(base_barcode, '')) LIKE ?
        )
      ORDER BY stock DESC
      LIMIT 8
    ''', [branchId, likeArg, likeArg, likeArg, likeArg, likeArg, likeArg]) as List<Map<String, dynamic>>;

    if (sw.isRunning) sw.stop();

    if (rows.isEmpty) {
      return NlpQueryResult(
        intent: NlpQueryIntent.productLookup,
        title: 'භාණ්ඩ සෙවුම: "$searchTerm"',
        headline: '"$searchTerm" හමු වුණේ නැහැ',
        subtitle: 'වෙනත් නමකින් හෝ barcode එකෙන් උත්සාහ කරන්න.',
        rows: const [],
        elapsedMs: sw.elapsedMilliseconds,
        actionLabel: 'තොග කළමනාකරණයට යන්න',
        navIndex: 2,
        isEmpty: true,
      );
    }

    final top = rows.first;
    final topStock = (top['stock'] as num?)?.toDouble() ?? 0.0;
    final topPrice = (top['price'] as num?)?.toDouble() ?? 0.0;

    return NlpQueryResult(
      intent: NlpQueryIntent.productLookup,
      title: 'භාණ්ඩ සෙවුම: "$searchTerm"',
      headline: '${top['name']} — ${_fmtQty(topStock, top['unit']?.toString())}',
      subtitle: 'විකුණුම් මිල: ${_fmtRs(topPrice)} • ගැළපෙන භාණ්ඩ ${rows.length} ක් හමු වුණා.',
      rows: rows.map((r) {
        final stock = (r['stock'] as num?)?.toDouble() ?? 0.0;
        final price = (r['price'] as num?)?.toDouble() ?? 0.0;
        final cost = (r['cost_price'] as num?)?.toDouble() ?? 0.0;
        final minStock = (r['min_stock'] as num?)?.toDouble() ?? 5.0;
        final isOut = stock <= 0;
        final isLow = !isOut && stock <= minStock;
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail: 'මිල: ${_fmtRs(price)}${cost > 0 ? ' • ගැණුම්: ${_fmtRs(cost)}' : ''}',
          value: _fmtQty(stock, r['unit']?.toString()),
          badge: isOut ? 'ඉවරයි' : (isLow ? 'අඩුයි' : 'ඇත'),
          badgeColor: isOut
              ? Colors.redAccent
              : (isLow ? Colors.orangeAccent : Colors.greenAccent),
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
    );
  }

  static Future<NlpQueryResult> _queryDeadStock(dynamic db, int branchId, Stopwatch sw) async {
    final since = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT
        p.name,
        p.stock,
        p.unit,
        (p.stock * COALESCE(NULLIF(p.cost_price, 0), p.price)) AS tied_val
      FROM products p
      WHERE p.branch_id = ? AND p.deleted = 0 AND p.stock > 0
        AND NOT EXISTS (
          SELECT 1
          FROM sale_items si
          INNER JOIN sales s ON s.id = si.sale_id
          WHERE si.product_id = p.id
            AND s.branch_id = ?
            AND s.deleted = 0
            AND s.created_at >= ?
        )
      ORDER BY tied_val DESC
      LIMIT 10
    ''', [branchId, branchId, since]) as List<Map<String, dynamic>>;

    final totalTied = rows.fold<double>(
      0.0,
      (sum, r) => sum + ((r['tied_val'] as num?)?.toDouble() ?? 0.0),
    );
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.deadStock,
      title: 'දින 30ක් විකුණුනේ නැති බඩු (Dead Stock)',
      headline: rows.isEmpty
          ? 'සියලුම බඩු හොඳින් විකිණෙනවා ✓'
          : 'භාණ්ඩ ${rows.length}+ ක ${_fmtRs(totalTied)} ක් හිර වෙලා',
      subtitle: rows.isEmpty
          ? 'පසුගිය දින 30 තුළ විකුණුනේ නැති තොග හමු වුණේ නැහැ.'
          : 'පසුගිය දින 30 තුළ එකක්වත් විකුණුනේ නැති, වැඩිම මුදලක් හිර වී ඇති භාණ්ඩ.',
      rows: rows.map((r) {
        return NlpResultRow(
          label: (r['name'] ?? '').toString(),
          detail: 'තොගය: ${_fmtQty((r['stock'] as num?) ?? 0, r['unit']?.toString())}',
          value: _fmtRs((r['tied_val'] as num?) ?? 0),
          badge: '30d 0 sold',
          badgeColor: Colors.orangeAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'තොග කළමනාකරණයට යන්න',
      navIndex: 2,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryBelowCostSales(dynamic db, int branchId, Stopwatch sw) async {
    final since = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT
        s.bill_number,
        si.product_name,
        si.unit_price,
        si.cost_price,
        si.quantity,
        s.created_at
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
        AND si.cost_price > 0
        AND si.unit_price < si.cost_price
      ORDER BY s.created_at DESC
      LIMIT 10
    ''', [branchId, since]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.belowCostSales,
      title: 'පාඩුවට විකුණපු බිල් (Below Cost • දින 30)',
      headline: rows.isEmpty
          ? 'පාඩුවට විකුණුම් නැහැ ✓'
          : 'අවස්ථා ${rows.length} ක් හමු වුණා!',
      subtitle: rows.isEmpty
          ? 'පසුගිය දින 30 තුළ ගැණුම් මිලට වඩා අඩුවෙන් විකුණූ බිල් නැහැ.'
          : 'ගැණුම් මිලට (cost) වඩා අඩු මිලට විකුණූ අවස්ථා.',
      rows: rows.map((r) {
        final unitPrice = (r['unit_price'] as num?)?.toDouble() ?? 0.0;
        final costPrice = (r['cost_price'] as num?)?.toDouble() ?? 0.0;
        final loss = (costPrice - unitPrice) * ((r['quantity'] as num?)?.toDouble() ?? 1.0);
        return NlpResultRow(
          label: '#${r['bill_number']} • ${r['product_name']}',
          detail: 'විකුණුම්: ${_fmtRs(unitPrice)} | Cost: ${_fmtRs(costPrice)}',
          value: '-${_fmtRs(loss)}',
          badge: 'Below Cost',
          badgeColor: Colors.redAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'විකුණුම් වාර්තාවට යන්න',
      navIndex: 3,
      isEmpty: rows.isEmpty,
    );
  }

  static Future<NlpQueryResult> _queryHighDiscountBills(dynamic db, int branchId, Stopwatch sw) async {
    final since = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT
        bill_number,
        total,
        discount,
        cashier_name,
        created_at
      FROM sales
      WHERE branch_id = ? AND deleted = 0 AND created_at >= ?
        AND discount > 0
        AND (total + discount) > 0
        AND (discount / (total + discount)) >= 0.25
      ORDER BY discount DESC
      LIMIT 10
    ''', [branchId, since]) as List<Map<String, dynamic>>;
    sw.stop();

    return NlpQueryResult(
      intent: NlpQueryIntent.highDiscountBills,
      title: 'වැඩි වට්ටම් දුන් බිල් (25%+ • දින 30)',
      headline: rows.isEmpty
          ? 'අසාමාන්‍ය වට්ටම් නැහැ ✓'
          : 'බිල් ${rows.length} ක් හමු වුණා',
      subtitle: rows.isEmpty
          ? 'පසුගිය දින 30 තුළ 25% ට වැඩි වට්ටම් දුන් බිල් නැහැ.'
          : 'මුළු වටිනාකමෙන් 25% හෝ ඊට වැඩි වට්ටම් දුන් බිල්පත්.',
      rows: rows.map((r) {
        final total = (r['total'] as num?)?.toDouble() ?? 0.0;
        final disc = (r['discount'] as num?)?.toDouble() ?? 0.0;
        final pct = (total + disc) > 0 ? (disc / (total + disc) * 100) : 0.0;
        final cashier = (r['cashier_name'] as String?)?.trim();
        return NlpResultRow(
          label: '#${r['bill_number']}',
          detail: 'බිල: ${_fmtRs(total)}${cashier != null && cashier.isNotEmpty ? ' • $cashier' : ''}',
          value: _fmtRs(disc),
          badge: '${pct.toStringAsFixed(0)}% OFF',
          badgeColor: Colors.orangeAccent,
        );
      }).toList(),
      elapsedMs: sw.elapsedMilliseconds,
      actionLabel: 'විකුණුම් වාර්තාවට යන්න',
      navIndex: 3,
      isEmpty: rows.isEmpty,
    );
  }
}
