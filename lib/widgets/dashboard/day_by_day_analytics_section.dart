import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/report_provider.dart';
import '../../services/missing_items_service.dart';
import '../../utils/formatters.dart';

/// Plain-language, shopkeeper-friendly Day-by-Day & Today-vs-Yesterday
/// analytics module for DesktopDashboardView (and Reports).
class DayByDayAnalyticsSection extends ConsumerStatefulWidget {
  const DayByDayAnalyticsSection({super.key});

  @override
  ConsumerState<DayByDayAnalyticsSection> createState() =>
      _DayByDayAnalyticsSectionState();
}

class _DayByDayAnalyticsSectionState
    extends ConsumerState<DayByDayAnalyticsSection> {
  int _tableDays = 14;
  bool _showHistorySection = false;
  List<MissingInventoryItem> _missingItems = const [];
  int? _loadedMissingBranchId;
  Map<String, dynamic>? _cachedDeepDive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadMissingIfNeeded();
  }

  Future<void> _loadMissingIfNeeded() async {
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    if (_loadedMissingBranchId == branchId) return;
    _loadedMissingBranchId = branchId;
    final items = await MissingItemsService.instance.getItems(branchId);
    if (mounted) {
      setState(() => _missingItems = items);
    }
  }

  DateTime _normalizeDay(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _dayFriendlyLabel(DateTime date, bool isSi) {
    final now = _normalizeDay(DateTime.now());
    final d = _normalizeDay(date);
    final diff = now.difference(d).inDays;
    final formatted = DateFormat('yyyy MMM dd (EEE)').format(d);
    if (diff == 0) return isSi ? 'අද • $formatted' : 'Today • $formatted';
    if (diff == 1) return isSi ? 'ඊයේ • $formatted' : 'Yesterday • $formatted';
    if (diff == 2) {
      return isSi ? 'පෙරේදා • $formatted' : '2 Days Ago • $formatted';
    }
    return formatted;
  }

  Future<void> _pickDate(BuildContext context, DateTime current) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isAfter(now) ? now : current,
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (picked != null) {
      ref.read(selectedDashboardDateProvider.notifier).state =
          _normalizeDay(picked);
    }
  }

  void _copyWhatsAppSummary(
    BuildContext context,
    DateTime date,
    Map<String, dynamic> deepDive,
    bool isSi,
  ) {
    final sel = Map<String, dynamic>.from(deepDive['selected'] as Map? ?? {});
    final yest =
        Map<String, dynamic>.from(deepDive['yesterday_compare'] as Map? ?? {});
    final topItems = (deepDive['top_items'] as List?) ?? const [];
    final isToday = deepDive['is_today'] == true;

    final rev = (sel['revenue'] as num?)?.toDouble() ?? 0.0;
    final yestRev = (yest['revenue'] as num?)?.toDouble() ?? 0.0;
    final bills = (sel['bill_count'] as num?)?.toInt() ?? 0;
    final netProfit = (sel['net_profit'] as num?)?.toDouble() ?? 0.0;
    final expenses = (sel['expenses'] as num?)?.toDouble() ?? 0.0;
    final cash = (sel['cash'] as num?)?.toDouble() ?? 0.0;
    final card = (sel['card'] as num?)?.toDouble() ?? 0.0;
    final credit = (sel['credit'] as num?)?.toDouble() ?? 0.0;
    final drawer = (sel['expected_drawer_cash'] as num?)?.toDouble() ?? 0.0;

    final diff = rev - yestRev;
    final pct = yestRev > 0 ? (diff / yestRev) * 100.0 : (rev > 0 ? 100.0 : 0.0);
    final sign = diff >= 0 ? '+' : '';
    final topName = topItems.isNotEmpty
        ? (topItems.first['name'] ?? '').toString()
        : (isSi ? 'නැත' : 'None');

    final dateStr = DateFormat('yyyy-MM-dd (EEE)').format(date);
    final shopName = ref.read(settingsProvider).shopName;

    final text = isSi
        ? '''📊 *$shopName — දෛනික වාර්තාව*
📅 දිනය: $dateStr
━━━━━━━━━━━━━━━
💰 මුළු විකුණුම්: ${Formatters.currency(rev)} ($bills බිල්)
${isToday ? '⏱️ ඊයේ මේ වෙලාවට වඩා' : '📉 ඊයේට වඩා'}: $sign${Formatters.currency(diff)} ($sign${pct.toStringAsFixed(1)}%)
📈 ශුද්ධ ලාභය: ${Formatters.currency(netProfit)}
💸 වියදම්: ${Formatters.currency(expenses)}
━━━━━━━━━━━━━━━
💵 Cash: ${Formatters.currency(cash)}
💳 Card: ${Formatters.currency(card)}
📝 ණය (Credit): ${Formatters.currency(credit)}
🗄️ ලාච්චුවේ තියෙන්න ඕන Cash: ${Formatters.currency(drawer)}
🏆 වැඩියෙන්ම ගිය භාණ්ඩය: $topName'''
        : '''📊 *$shopName — Daily Summary*
📅 Date: $dateStr
━━━━━━━━━━━━━━━
💰 Total Sales: ${Formatters.currency(rev)} ($bills bills)
${isToday ? '⏱️ Vs Yesterday (Same Time)' : '📉 Vs Yesterday'}: $sign${Formatters.currency(diff)} ($sign${pct.toStringAsFixed(1)}%)
📈 Net Profit: ${Formatters.currency(netProfit)}
💸 Expenses: ${Formatters.currency(expenses)}
━━━━━━━━━━━━━━━
💵 Cash: ${Formatters.currency(cash)}
💳 Card: ${Formatters.currency(card)}
📝 Credit: ${Formatters.currency(credit)}
🗄️ Expected Drawer Cash: ${Formatters.currency(drawer)}
🏆 Top Item: $topName''';

    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isSi
              ? 'WhatsApp දෛනික වාර්තාව Copy වුණා — WhatsApp එකේ Paste කරන්න!'
              : 'Daily WhatsApp report copied to clipboard!',
        ),
        backgroundColor: AppTheme.primaryGreen,
      ),
    );
  }

  void _copyCsvTable(
    BuildContext context,
    List<Map<String, dynamic>> rows,
    bool isSi,
  ) {
    final buf = StringBuffer();
    buf.writeln(
        'Date,Bills,Revenue,COGS,GrossProfit,MarginPct,Expenses,Refunds,NetProfit,Cash,Card,Credit,Collections');
    for (final r in rows.reversed) {
      buf.writeln([
        r['date'],
        r['bill_count'],
        (r['revenue'] as num).toStringAsFixed(2),
        (r['cogs'] as num).toStringAsFixed(2),
        (r['gross_profit'] as num).toStringAsFixed(2),
        (r['margin_pct'] as num).toStringAsFixed(1),
        (r['expenses'] as num).toStringAsFixed(2),
        (r['refunds'] as num).toStringAsFixed(2),
        (r['net_profit'] as num).toStringAsFixed(2),
        (r['cash_sales'] as num).toStringAsFixed(2),
        (r['card_sales'] as num).toStringAsFixed(2),
        (r['credit_sales'] as num).toStringAsFixed(2),
        (r['collections'] as num).toStringAsFixed(2),
      ].join(','));
    }
    Clipboard.setData(ClipboardData(text: buf.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isSi
              ? 'දවසින් දවස CSV දත්ත Copy වුණා (Excel එකේ Paste කළ හැක).'
              : 'Day-by-day CSV copied to clipboard (paste into Excel).',
        ),
        backgroundColor: AppTheme.primaryBlue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final selectedDate = ref.watch(selectedDashboardDateProvider);
    final deepDiveAsync = ref.watch(dailyDeepDiveProvider);
    final liveDeepDive = deepDiveAsync.valueOrNull;
    if (liveDeepDive != null) {
      _cachedDeepDive = liveDeepDive;
    }
    final activeDeepDive = liveDeepDive ?? _cachedDeepDive;
    final isLoadingDeepDive = deepDiveAsync.isLoading;
    final history30Async = _showHistorySection
        ? ref.watch(dayByDayBreakdownProvider(30))
        : null;

    final now = _normalizeDay(DateTime.now());
    final yesterday = now.subtract(const Duration(days: 1));
    final dayBefore = now.subtract(const Duration(days: 2));
    final canGoNext = _normalizeDay(selectedDate).isBefore(now);

    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── 1. HEADER + DATE STEPPER ──
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isSi
                        ? 'දවසින් දවස ව්‍යාපාර විශ්ලේෂණය (Today vs Yesterday)'
                        : 'Day-by-Day Business Analytics',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isSi
                        ? 'ඕනෑම දවසක් තෝරා එදින ආදායම, ලාභය, වියදම් හා ඊයේ සමඟ වෙනස පහසුවෙන් බලන්න'
                        : 'Compare any day against yesterday & last week with clear money flow',
                    style: GoogleFonts.inter(fontSize: 12, color: textSecondary),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _QuickDayPill(
                    label: isSi ? 'අද' : 'Today',
                    selected: _isSameDay(selectedDate, now),
                    onTap: () => ref
                        .read(selectedDashboardDateProvider.notifier)
                        .state = now,
                    isDark: isDark,
                  ),
                  _QuickDayPill(
                    label: isSi ? 'ඊයේ' : 'Yesterday',
                    selected: _isSameDay(selectedDate, yesterday),
                    onTap: () => ref
                        .read(selectedDashboardDateProvider.notifier)
                        .state = yesterday,
                    isDark: isDark,
                  ),
                  _QuickDayPill(
                    label: isSi ? 'පෙරේදා' : '2 Days Ago',
                    selected: _isSameDay(selectedDate, dayBefore),
                    onTap: () => ref
                        .read(selectedDashboardDateProvider.notifier)
                        .state = dayBefore,
                    isDark: isDark,
                  ),
                  const SizedBox(width: 4),
                  Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: isSi ? 'පෙර දිනය' : 'Previous Day',
                          icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          onPressed: () {
                            ref
                                .read(selectedDashboardDateProvider.notifier)
                                .state = _normalizeDay(selectedDate)
                                .subtract(const Duration(days: 1));
                          },
                        ),
                        InkWell(
                          onTap: () => _pickDate(context, selectedDate),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.calendar_today_rounded,
                                    size: 14, color: AppTheme.primaryBlue),
                                const SizedBox(width: 6),
                                Text(
                                  _dayFriendlyLabel(selectedDate, isSi),
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: isSi ? 'ඊළඟ දිනය' : 'Next Day',
                          icon: Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: canGoNext
                                ? textPrimary
                                : textSecondary.withValues(alpha: 0.35),
                          ),
                          onPressed: canGoNext
                              ? () {
                                  ref
                                      .read(selectedDashboardDateProvider
                                          .notifier)
                                      .state = _normalizeDay(selectedDate)
                                      .add(const Duration(days: 1));
                                }
                              : null,
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: (activeDeepDive == null || isLoadingDeepDive)
                        ? null
                        : () => _copyWhatsAppSummary(
                            context, selectedDate, activeDeepDive, isSi),
                    icon: const Icon(Icons.share_rounded, size: 15),
                    label: Text(
                      isSi ? 'WhatsApp වාර්තාව' : 'WhatsApp Report',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(
          height: 9,
          child: isLoadingDeepDive
              ? const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 5),

        // ── 2. FAIR COMPARISON CARDS + MONEY FLOW ──
        if (deepDiveAsync.hasError && activeDeepDive == null)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Text('Unable to load day analytics: ${deepDiveAsync.error}'),
          )
        else if (activeDeepDive == null)
          _DayAnalyticsSkeleton(
            isDark: isDark,
            cardBg: cardBg,
            border: border,
          )
        else
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: isLoadingDeepDive ? 0.55 : 1.0,
            child: Builder(
              builder: (context) {
                final dd = activeDeepDive;
            final sel =
                Map<String, dynamic>.from(dd['selected'] as Map? ?? {});
            final yestCmp = Map<String, dynamic>.from(
                dd['yesterday_compare'] as Map? ?? {});
            final lwCmp = Map<String, dynamic>.from(
                dd['last_week_compare'] as Map? ?? {});
            final isToday = dd['is_today'] == true;

            final rev = (sel['revenue'] as num?)?.toDouble() ?? 0.0;
            final yestRev = (yestCmp['revenue'] as num?)?.toDouble() ?? 0.0;
            final lwRev = (lwCmp['revenue'] as num?)?.toDouble() ?? 0.0;
            final bills = (sel['bill_count'] as num?)?.toInt() ?? 0;
            final yestBills = (yestCmp['bill_count'] as num?)?.toInt() ?? 0;
            final avgBill = (sel['avg_bill'] as num?)?.toDouble() ?? 0.0;

            final cogs = (sel['cogs'] as num?)?.toDouble() ?? 0.0;
            final grossProfit =
                (sel['gross_profit'] as num?)?.toDouble() ?? 0.0;
            final expenses = (sel['expenses'] as num?)?.toDouble() ?? 0.0;
            final refunds = (sel['refunds'] as num?)?.toDouble() ?? 0.0;
            final netProfit = (sel['net_profit'] as num?)?.toDouble() ?? 0.0;
            final yestNetProfit =
                (yestCmp['net_profit'] as num?)?.toDouble() ?? 0.0;
            final marginPct = (sel['margin_pct'] as num?)?.toDouble() ?? 0.0;

            final cash = (sel['cash'] as num?)?.toDouble() ?? 0.0;
            final card = (sel['card'] as num?)?.toDouble() ?? 0.0;
            final credit = (sel['credit'] as num?)?.toDouble() ?? 0.0;
            final collections = (sel['collections'] as num?)?.toDouble() ?? 0.0;
            final drawerCash =
                (sel['expected_drawer_cash'] as num?)?.toDouble() ?? 0.0;

            final hourlySel = ((dd['hourly_selected'] as List?) ?? const [])
                .map((e) => (e as num).toDouble())
                .toList();
            final hourlyYest = ((dd['hourly_yesterday'] as List?) ?? const [])
                .map((e) => (e as num).toDouble())
                .toList();

            final topItems = ((dd['top_items'] as List?) ?? const [])
                .cast<Map<String, dynamic>>();
            final risers = ((dd['risers'] as List?) ?? const [])
                .cast<Map<String, dynamic>>();
            final droppers = ((dd['droppers'] as List?) ?? const [])
                .cast<Map<String, dynamic>>();
            final discountBills =
                ((dd['high_discount_bills'] as List?) ?? const [])
                    .cast<Map<String, dynamic>>();

            final missingForDay = _missingItems
                .where((m) => _isSameDay(m.lastSoldAt, selectedDate))
                .toList();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 4 Comparison KPI Cards
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 980
                        ? 4
                        : (constraints.maxWidth >= 560 ? 2 : 1);
                    const gap = 12.0;
                    final w =
                        (constraints.maxWidth - (gap * (cols - 1))) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        SizedBox(
                          width: w,
                          child: _CompareKpiCard(
                            title: isSi ? 'මුළු විකුණුම් (Sales)' : 'Total Sales',
                            value: Formatters.currency(rev),
                            icon: Icons.payments_rounded,
                            accent: AppTheme.primaryGreen,
                            deltaLine1: _formatDeltaLine(
                              current: rev,
                              previous: yestRev,
                              label: isToday
                                  ? (isSi
                                      ? 'ඊයේ මේ වෙලාවට වඩා'
                                      : 'vs Yesterday same time')
                                  : (isSi ? 'පෙර දවසට වඩා' : 'vs Previous day'),
                              isCurrency: true,
                            ),
                            deltaPositive1: rev >= yestRev,
                            deltaLine2: _formatDeltaLine(
                              current: rev,
                              previous: lwRev,
                              label: isToday
                                  ? (isSi
                                      ? 'ගිය සතියේ මේ දවසට වඩා'
                                      : 'vs Same weekday last wk')
                                  : (isSi
                                      ? 'සතියකට පෙර දවසට වඩා'
                                      : 'vs 7 days earlier'),
                              isCurrency: true,
                            ),
                            deltaPositive2: rev >= lwRev,
                            cardBg: cardBg,
                            border: border,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                        SizedBox(
                          width: w,
                          child: _CompareKpiCard(
                            title: isSi
                                ? 'බිල් ගණන & සාමාන්‍ය බිල'
                                : 'Bills & Avg Ticket',
                            value: '$bills ${isSi ? "බිල්" : "bills"}',
                            icon: Icons.receipt_long_rounded,
                            accent: AppTheme.primaryBlue,
                            deltaLine1: _formatCountDelta(
                              current: bills,
                              previous: yestBills,
                              label: isToday
                                  ? (isSi
                                      ? 'ඊයේ මේ වෙලාවට වඩා'
                                      : 'vs Yesterday same time')
                                  : (isSi ? 'පෙර දවසට වඩා' : 'vs Previous day'),
                            ),
                            deltaPositive1: bills >= yestBills,
                            deltaLine2: isSi
                                ? 'එක් බිලක සාමාන්‍යය: ${Formatters.currency(avgBill)}'
                                : 'Avg bill: ${Formatters.currency(avgBill)}',
                            deltaPositive2: true,
                            neutralSecondLine: true,
                            cardBg: cardBg,
                            border: border,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                        SizedBox(
                          width: w,
                          child: _CompareKpiCard(
                            title: isSi
                                ? 'සැබෑ ශුද්ධ ලාභය (Net Profit)'
                                : 'True Net Profit',
                            value: Formatters.currency(netProfit),
                            icon: Icons.trending_up_rounded,
                            accent: netProfit >= 0
                                ? const Color(0xFF10B981)
                                : AppTheme.errorRed,
                            deltaLine1: _formatDeltaLine(
                              current: netProfit,
                              previous: yestNetProfit,
                              label: isToday
                                  ? (isSi
                                      ? 'ඊයේ මේ වෙලාවට වඩා'
                                      : 'vs Yesterday same time')
                                  : (isSi ? 'පෙර දවසට වඩා' : 'vs Previous day'),
                              isCurrency: true,
                            ),
                            deltaPositive1: netProfit >= yestNetProfit,
                            deltaLine2: isSi
                                ? 'දළ ලාභ ප්‍රතිශතය: ${marginPct.toStringAsFixed(1)}%'
                                : 'Gross Margin: ${marginPct.toStringAsFixed(1)}%',
                            deltaPositive2: marginPct >= 15,
                            neutralSecondLine: true,
                            cardBg: cardBg,
                            border: border,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                        SizedBox(
                          width: w,
                          child: _CompareKpiCard(
                            title: isSi
                                ? 'ලාච්චුවේ තියෙන්න ඕන Cash'
                                : 'Expected Drawer Cash',
                            value: Formatters.currency(drawerCash),
                            icon: Icons.point_of_sale_rounded,
                            accent: const Color(0xFFF59E0B),
                            deltaLine1: isSi
                                ? 'Cash: ${Formatters.currency(cash)} + ණය එකතු: ${Formatters.currency(collections)}'
                                : 'Cash: ${Formatters.currency(cash)} + Coll: ${Formatters.currency(collections)}',
                            deltaPositive1: true,
                            neutralFirstLine: true,
                            deltaLine2: isSi
                                ? 'අඩු කළ වියදම් + Refunds: ${Formatters.currency(expenses + refunds)}'
                                : 'Less Expenses + Refunds: ${Formatters.currency(expenses + refunds)}',
                            deltaPositive2: false,
                            neutralSecondLine: true,
                            cardBg: cardBg,
                            border: border,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),

                // Simple Daily Money Flow Equation Card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isSi
                            ? '💡 සල්ලි ගලාගිය විදිහ (සරල ගණනය)'
                            : '💡 Daily Money Flow (Simple Breakdown)',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _FlowStepChip(
                            label: isSi ? 'විකුණුම්' : 'Sales',
                            amount: Formatters.currency(rev),
                            color: AppTheme.primaryBlue,
                            isDark: isDark,
                          ),
                          Text('−',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary)),
                          _FlowStepChip(
                            label: isSi ? 'බඩු ගත් මිල' : 'Item Cost',
                            amount: Formatters.currency(cogs),
                            color: textSecondary,
                            isDark: isDark,
                          ),
                          Text('=',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary)),
                          _FlowStepChip(
                            label: isSi ? 'දළ ලාභය' : 'Gross Profit',
                            amount: Formatters.currency(grossProfit),
                            color: const Color(0xFF0EA5E9),
                            isDark: isDark,
                          ),
                          Text('−',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary)),
                          _FlowStepChip(
                            label: isSi ? 'වියදම් & Refunds' : 'Exp & Refunds',
                            amount: Formatters.currency(expenses + refunds),
                            color: AppTheme.errorRed,
                            isDark: isDark,
                          ),
                          Text('=',
                              style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary)),
                          _FlowStepChip(
                            label: isSi ? 'අතේ ඉතිරි ශුද්ධ ලාභය' : 'Net Profit',
                            amount: Formatters.currency(netProfit),
                            color: netProfit >= 0
                                ? AppTheme.primaryGreen
                                : AppTheme.errorRed,
                            isDark: isDark,
                            highlighted: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          _MiniPayBadge(
                            label: isSi ? '💵 Cash විකුණුම්' : '💵 Cash',
                            value: Formatters.currency(cash),
                            color: AppTheme.primaryGreen,
                          ),
                          _MiniPayBadge(
                            label: isSi ? '💳 Card විකුණුම්' : '💳 Card',
                            value: Formatters.currency(card),
                            color: AppTheme.primaryBlue,
                          ),
                          _MiniPayBadge(
                            label: isSi ? '📝 ණය (Credit)' : '📝 Credit',
                            value: Formatters.currency(credit),
                            color: const Color(0xFFF59E0B),
                          ),
                          _MiniPayBadge(
                            label:
                                isSi ? '🤝 පරණ ණය එකතු' : '🤝 Debt Collected',
                            value: Formatters.currency(collections),
                            color: const Color(0xFF8B5CF6),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 3. HOURLY COMPARISON (TODAY vs YESTERDAY) + DRILL-DOWN ──
                LayoutBuilder(
                  builder: (context, constraints) {
                    final sideBySide = constraints.maxWidth >= 900;
                    final hourlyWidget = Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  isSi
                                      ? '⏰ පැයෙන් පැය සංසන්දනය (තෝරාගත් දිනය vs පෙර දිනය)'
                                      : '⏰ Hourly Comparison (Selected vs Previous Day)',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: textPrimary,
                                  ),
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _LegendDot(
                                    color: AppTheme.primaryGreen,
                                    label: isToday
                                        ? (isSi ? 'අද' : 'Today')
                                        : (isSi ? 'තෝරාගත් දිනය' : 'Selected'),
                                    textColor: textSecondary,
                                  ),
                                  const SizedBox(width: 10),
                                  _LegendDot(
                                    color: const Color(0xFF94A3B8),
                                    label: isSi ? 'පෙර දිනය' : 'Prev Day',
                                    textColor: textSecondary,
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          _buildHourlyComparisonChart(
                              hourlySel, hourlyYest, textSecondary),
                        ],
                      ),
                    );

                    final insightsWidget = Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isSi
                                ? '🔍 එදින විශේෂ තොරතුරු (Top Items & වෙනස්කම්)'
                                : '🔍 Day Insights (Top Items & Movers)',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (topItems.isEmpty)
                            Text(
                              isSi
                                  ? 'මෙම දිනයේ විකුණුම් වාර්තා නොමැත.'
                                  : 'No item sales recorded on this day.',
                              style: TextStyle(color: textSecondary, fontSize: 12.5),
                            )
                          else ...[
                            Text(
                              isSi
                                  ? '🏆 වැඩියෙන්ම විකිණුනු භාණ්ඩ'
                                  : '🏆 Top Selling Items',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary),
                            ),
                            const SizedBox(height: 6),
                            ...topItems.take(5).map((item) {
                              final qty = (item['qty'] as num).toDouble();
                              final qtyStr = qty == qty.roundToDouble()
                                  ? qty.toInt().toString()
                                  : qty.toStringAsFixed(2);
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${item['name']} ($qtyStr)',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: textPrimary),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      Formatters.currency(
                                          (item['revenue'] as num).toDouble()),
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryGreen),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                          if (risers.isNotEmpty || droppers.isNotEmpty) ...[
                            const Divider(height: 18),
                            Text(
                              isSi
                                  ? '📊 පෙර දවසට වඩා වෙනස් වූ භාණ්ඩ'
                                  : '📊 Biggest Movers vs Previous Day',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: textSecondary),
                            ),
                            const SizedBox(height: 6),
                            ...risers.take(2).map((m) => Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.arrow_upward_rounded,
                                          size: 14, color: AppTheme.primaryGreen),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(m['name'].toString(),
                                            style: TextStyle(
                                                fontSize: 12, color: textPrimary),
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                      Text(
                                        '+${Formatters.currency((m['diff'] as num).toDouble())}',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.primaryGreen),
                                      ),
                                    ],
                                  ),
                                )),
                            ...droppers.take(2).map((m) => Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.arrow_downward_rounded,
                                          size: 14, color: AppTheme.errorRed),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(m['name'].toString(),
                                            style: TextStyle(
                                                fontSize: 12, color: textPrimary),
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                      Text(
                                        Formatters.currency(
                                            (m['diff'] as num).toDouble()),
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.errorRed),
                                      ),
                                    ],
                                  ),
                                )),
                          ],
                          if (discountBills.isNotEmpty ||
                              missingForDay.isNotEmpty) ...[
                            const Divider(height: 18),
                            if (discountBills.isNotEmpty) ...[
                              Text(
                                isSi
                                    ? '⚠️ වැඩිම Discount දුන් බිල්'
                                    : '⚠️ Top Discounted Bills',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFFF59E0B)),
                              ),
                              const SizedBox(height: 4),
                              ...discountBills.take(2).map((b) => Text(
                                    '• #${b['bill_number']} — Disc: ${Formatters.currency((b['discount'] as num).toDouble())} (Bill: ${Formatters.currency((b['total'] as num).toDouble())})',
                                    style: TextStyle(
                                        fontSize: 11.5, color: textSecondary),
                                    overflow: TextOverflow.ellipsis,
                                  )),
                            ],
                            if (missingForDay.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                isSi
                                    ? '⚡ Stock නැතිව F4 මගින් විකුණු භාණ්ඩ: ${missingForDay.length} (වටිනාකම: ${Formatters.currency(missingForDay.fold(0.0, (s, e) => s + e.price * e.soldQty))})'
                                    : '⚡ Unlisted F4 items sold: ${missingForDay.length}',
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.primaryBlue),
                              ),
                            ],
                          ],
                        ],
                      ),
                    );

                    if (sideBySide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: hourlyWidget),
                          const SizedBox(width: 14),
                          Expanded(flex: 5, child: insightsWidget),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        hourlyWidget,
                        const SizedBox(height: 14),
                        insightsWidget,
                      ],
                    );
                  },
                ),
              ],
            );
              },
            ),
          ),
        const SizedBox(height: 14),

        // ── 4 & 5. LAZY ON-DEMAND 30-DAY HEATMAP + DAY-BY-DAY TABLE ──
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () =>
                    setState(() => _showHistorySection = !_showHistorySection),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_view_month_rounded,
                          size: 20, color: AppTheme.primaryBlue),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isSi
                                  ? '📆 පසුගිය දින 14 / 30 සම්පූර්ණ වාර්තාව සහ Heatmap'
                                  : '📆 14 / 30-Day Heatmap & Day-by-Day Table',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: textPrimary,
                              ),
                            ),
                            Text(
                              isSi
                                  ? (_showHistorySection
                                      ? 'දිනයක් හෝ පේළියක් Click කර එදින විස්තර බලන්න'
                                      : 'බලන්න අවශ්‍ය නම් මෙතැන Click කරන්න (App එක වේගවත්ව තබා ගැනීමට අවශ්‍ය විට පමණක් Load වේ)')
                                  : (_showHistorySection
                                      ? 'Click any day tile or table row to inspect'
                                      : 'Click to expand 30-day heatmap & breakdown table'),
                              style: TextStyle(
                                  fontSize: 11.5, color: textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        _showHistorySection
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showHistorySection && history30Async != null)
                history30Async.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Error loading table: $e'),
                  ),
                  data: (all30Rows) {
                    final tableRows = _tableDays >= all30Rows.length
                        ? all30Rows
                        : all30Rows.sublist(all30Rows.length - _tableDays);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Divider(height: 1),
                          const SizedBox(height: 14),
                          _buildHeatmapGrid(all30Rows, selectedDate, isDark,
                              textPrimary, textSecondary),
                          const SizedBox(height: 18),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                isSi
                                    ? '📋 දවසින් දවස සම්පූර්ණ වාර්තාව'
                                    : '📋 Day-by-Day Performance Table',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _QuickDayPill(
                                    label: isSi ? 'දින 14' : '14 Days',
                                    selected: _tableDays == 14,
                                    onTap: () => setState(() => _tableDays = 14),
                                    isDark: isDark,
                                  ),
                                  const SizedBox(width: 6),
                                  _QuickDayPill(
                                    label: isSi ? 'දින 30' : '30 Days',
                                    selected: _tableDays == 30,
                                    onTap: () => setState(() => _tableDays = 30),
                                    isDark: isDark,
                                  ),
                                  const SizedBox(width: 10),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        _copyCsvTable(context, tableRows, isSi),
                                    icon: const Icon(Icons.download_rounded,
                                        size: 15),
                                    label: Text(
                                      isSi ? 'CSV Copy' : 'Copy CSV',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              showCheckboxColumn: false,
                              headingRowHeight: 38,
                              dataRowMinHeight: 40,
                              dataRowMaxHeight: 44,
                              columnSpacing: 18,
                              columns: [
                                DataColumn(
                                    label: Text(isSi ? 'දිනය' : 'Date')),
                                DataColumn(
                                    numeric: true,
                                    label: Text(isSi ? 'බිල්' : 'Bills')),
                                DataColumn(
                                    numeric: true,
                                    label: Text(isSi ? 'විකුණුම්' : 'Sales')),
                                DataColumn(
                                    numeric: true,
                                    label: Text(
                                        isSi ? 'දළ ලාභය' : 'Gross Profit')),
                                DataColumn(
                                    numeric: true,
                                    label:
                                        Text(isSi ? 'වියදම්' : 'Expenses')),
                                DataColumn(
                                    numeric: true,
                                    label: Text(
                                        isSi ? 'ශුද්ධ ලාභය' : 'Net Profit')),
                                const DataColumn(
                                    numeric: true, label: Text('Cash')),
                                const DataColumn(
                                    numeric: true, label: Text('Card')),
                                DataColumn(
                                    numeric: true,
                                    label: Text(isSi ? 'ණය' : 'Credit')),
                              ],
                              rows: tableRows.reversed.map((r) {
                                final key = (r['date'] ?? '').toString();
                                final parsed = DateTime.tryParse(key);
                                final isSelected = parsed != null &&
                                    _isSameDay(parsed, selectedDate);
                                final net = (r['net_profit'] as num).toDouble();
                                final rev = (r['revenue'] as num).toDouble();
                                return DataRow(
                                  selected: isSelected,
                                  onSelectChanged: parsed == null
                                      ? null
                                      : (_) => ref
                                          .read(selectedDashboardDateProvider
                                              .notifier)
                                          .state = _normalizeDay(parsed),
                                  cells: [
                                    DataCell(Text(
                                      parsed != null
                                          ? DateFormat('MMM dd (EEE)')
                                              .format(parsed)
                                          : key,
                                      style: TextStyle(
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.w500,
                                        color: isSelected
                                            ? AppTheme.primaryBlue
                                            : textPrimary,
                                      ),
                                    )),
                                    DataCell(Text('${r['bill_count']}')),
                                    DataCell(Text(
                                      Formatters.currency(rev),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    )),
                                    DataCell(Text(Formatters.currency(
                                        (r['gross_profit'] as num)
                                            .toDouble()))),
                                    DataCell(Text(
                                      Formatters.currency(
                                          (r['expenses'] as num).toDouble()),
                                      style: TextStyle(
                                          color: (r['expenses'] as num) > 0
                                              ? AppTheme.errorRed
                                              : textSecondary),
                                    )),
                                    DataCell(Text(
                                      Formatters.currency(net),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: net >= 0
                                            ? AppTheme.primaryGreen
                                            : AppTheme.errorRed,
                                      ),
                                    )),
                                    DataCell(Text(Formatters.currency(
                                        (r['cash_sales'] as num).toDouble()))),
                                    DataCell(Text(Formatters.currency(
                                        (r['card_sales'] as num).toDouble()))),
                                    DataCell(Text(Formatters.currency(
                                        (r['credit_sales'] as num)
                                            .toDouble()))),
                                  ],
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHourlyComparisonChart(
    List<double> selectedSlots,
    List<double> yesterdaySlots,
    Color textSecondary,
  ) {
    final maxSel = selectedSlots.fold<double>(0.0, (m, v) => v > m ? v : m);
    final maxYest = yesterdaySlots.fold<double>(0.0, (m, v) => v > m ? v : m);
    final maxY = (maxSel > maxYest ? maxSel : maxYest).clamp(100.0, double.infinity);

    const labels = ['<10am', '10-12', '12-2', '2-4', '4-6', '6-8', '8pm+'];

    return SizedBox(
      height: 215,
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: maxY * 1.18,
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                return BarTooltipItem(
                  Formatters.currency(rod.toY),
                  const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11.5),
                );
              },
            ),
          ),
          titlesData: FlTitlesData(
            show: true,
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (val, meta) {
                  final i = val.toInt();
                  if (i < 0 || i >= labels.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(labels[i],
                        style: TextStyle(fontSize: 11, color: textSecondary)),
                  );
                },
              ),
            ),
            leftTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) => FlLine(
              color: Colors.grey.withValues(alpha: 0.14),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(show: false),
          barGroups: List.generate(7, (i) {
            final selVal = i < selectedSlots.length ? selectedSlots[i] : 0.0;
            final yestVal =
                i < yesterdaySlots.length ? yesterdaySlots[i] : 0.0;
            return BarChartGroupData(
              x: i,
              barsSpace: 4,
              barRods: [
                BarChartRodData(
                  toY: yestVal,
                  color: const Color(0xFF94A3B8).withValues(alpha: 0.55),
                  width: 12,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(4)),
                ),
                BarChartRodData(
                  toY: selVal,
                  color: AppTheme.primaryGreen,
                  width: 12,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(4)),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildHeatmapGrid(
    List<Map<String, dynamic>> rows,
    DateTime selectedDate,
    bool isDark,
    Color textPrimary,
    Color textSecondary,
  ) {
    final maxRev = rows.fold<double>(
        1.0, (m, r) => (r['revenue'] as num).toDouble() > m ? (r['revenue'] as num).toDouble() : m);

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: rows.map((r) {
        final key = (r['date'] ?? '').toString();
        final parsed = DateTime.tryParse(key);
        final rev = (r['revenue'] as num).toDouble();
        final bills = (r['bill_count'] as num).toInt();
        final ratio = (rev / maxRev).clamp(0.0, 1.0);
        final isSelected = parsed != null && _isSameDay(parsed, selectedDate);

        final baseBg = rev <= 0
            ? (isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF1F5F9))
            : AppTheme.primaryGreen
                .withValues(alpha: 0.18 + (ratio * 0.65));

        return Tooltip(
          message:
              '$key • ${Formatters.currency(rev)} ($bills bills)',
          child: InkWell(
            onTap: parsed == null
                ? null
                : () => ref
                    .read(selectedDashboardDateProvider.notifier)
                    .state = _normalizeDay(parsed),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 58,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: BoxDecoration(
                color: baseBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isSelected
                      ? AppTheme.primaryBlue
                      : Colors.transparent,
                  width: isSelected ? 2 : 1,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    parsed != null ? DateFormat('dd').format(parsed) : key,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: ratio > 0.55 ? Colors.white : textPrimary,
                    ),
                  ),
                  Text(
                    parsed != null ? DateFormat('EEE').format(parsed) : '',
                    style: TextStyle(
                      fontSize: 9.5,
                      color: ratio > 0.55 ? Colors.white70 : textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  String _formatDeltaLine({
    required double current,
    required double previous,
    required String label,
    bool isCurrency = false,
  }) {
    final diff = current - previous;
    final pct = previous > 0
        ? (diff / previous) * 100.0
        : (current > 0 ? 100.0 : 0.0);
    final arrow = diff >= 0 ? '▲' : '▼';
    final sign = diff >= 0 ? '+' : '';
    final diffStr = isCurrency
        ? '$sign${Formatters.currency(diff)}'
        : '$sign${diff.toStringAsFixed(0)}';
    return '$arrow $diffStr ($sign${pct.toStringAsFixed(0)}%) • $label';
  }

  String _formatCountDelta({
    required int current,
    required int previous,
    required String label,
  }) {
    final diff = current - previous;
    final arrow = diff >= 0 ? '▲' : '▼';
    final sign = diff >= 0 ? '+' : '';
    return '$arrow $sign$diff • $label';
  }
}

class _QuickDayPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isDark;

  const _QuickDayPill({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryBlue
              : (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected
                ? Colors.white
                : (isDark ? Colors.white70 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }
}

class _CompareKpiCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color accent;
  final String deltaLine1;
  final bool deltaPositive1;
  final String deltaLine2;
  final bool deltaPositive2;
  final bool neutralFirstLine;
  final bool neutralSecondLine;
  final Color cardBg;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;

  const _CompareKpiCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.accent,
    required this.deltaLine1,
    required this.deltaPositive1,
    required this.deltaLine2,
    required this.deltaPositive2,
    this.neutralFirstLine = false,
    this.neutralSecondLine = false,
    required this.cardBg,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final c1 = neutralFirstLine
        ? textSecondary
        : (deltaPositive1 ? AppTheme.primaryGreen : AppTheme.errorRed);
    final c2 = neutralSecondLine
        ? textSecondary
        : (deltaPositive2 ? AppTheme.primaryGreen : AppTheme.errorRed);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 17, color: accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: textPrimary,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            deltaLine1,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: c1,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            deltaLine2,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: c2,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _FlowStepChip extends StatelessWidget {
  final String label;
  final String amount;
  final Color color;
  final bool isDark;
  final bool highlighted;

  const _FlowStepChip({
    required this.label,
    required this.amount,
    required this.color,
    required this.isDark,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: highlighted
            ? color.withValues(alpha: 0.14)
            : (isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF8FAFC)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlighted
              ? color.withValues(alpha: 0.5)
              : color.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: color)),
          Text(amount,
              style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: color)),
        ],
      ),
    );
  }
}

class _MiniPayBadge extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniPayBadge({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final Color textColor;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 11, color: textColor)),
      ],
    );
  }
}

class _DayAnalyticsSkeleton extends StatefulWidget {
  final bool isDark;
  final Color cardBg;
  final Color border;

  const _DayAnalyticsSkeleton({
    required this.isDark,
    required this.cardBg,
    required this.border,
  });

  @override
  State<_DayAnalyticsSkeleton> createState() => _DayAnalyticsSkeletonState();
}

class _DayAnalyticsSkeletonState extends State<_DayAnalyticsSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shimmerBase = widget.isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFE2E8F0);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final barColor = shimmerBase.withValues(
            alpha: (widget.isDark ? 0.05 : 0.45) + (_ctrl.value * 0.25));
        return Column(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 980
                    ? 4
                    : (constraints.maxWidth >= 560 ? 2 : 1);
                const gap = 12.0;
                final w = (constraints.maxWidth - (gap * (cols - 1))) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: List.generate(
                    4,
                    (_) => Container(
                      width: w,
                      height: 126,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: widget.cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: widget.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                              width: 110,
                              height: 14,
                              decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(6))),
                          const SizedBox(height: 14),
                          Container(
                              width: 150,
                              height: 24,
                              decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(6))),
                          const SizedBox(height: 12),
                          Container(
                              width: 180,
                              height: 12,
                              decoration: BoxDecoration(
                                  color: barColor,
                                  borderRadius: BorderRadius.circular(6))),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              height: 120,
              decoration: BoxDecoration(
                color: widget.cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: widget.border),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                      width: 220,
                      height: 14,
                      decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(6))),
                  const SizedBox(height: 14),
                  Container(
                      width: double.infinity,
                      height: 46,
                      decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(10))),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              height: 260,
              decoration: BoxDecoration(
                color: widget.cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: widget.border),
              ),
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                      width: 240,
                      height: 15,
                      decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(6))),
                  const SizedBox(height: 18),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: barColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
