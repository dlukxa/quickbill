import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../config/theme.dart';
import '../../providers/preference_provider.dart';
import '../../providers/report_provider.dart';
import '../../providers/sale_provider.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../../widgets/sales_chart.dart';
import '../reports/analytics_dashboard_screen.dart';
import '../reports/profit_loss_screen.dart';
import '../reports/peak_hours_screen.dart';
import '../reports/reports_screen.dart';
import '../reports/employee_reports_screen.dart';
import '../reports/vat_report_screen.dart';
import '../reports/inventory_report_screen.dart';
import '../reports/category_dashboard_screen.dart';
import '../../providers/expiry_provider.dart';
import '../../providers/product_provider.dart';
import '../../models/product.dart';
import '../../widgets/inventory/dead_stock_report_dialog.dart';
import '../../widgets/inventory/expiry_clearance_dialog.dart';
import '../../widgets/inventory/stock_take_audit_dialog.dart';
import '../../widgets/pos/shift_close_z_report_dialog.dart';
import '../../providers/smart_intelligence_provider.dart';
import '../../widgets/dashboard/smart_intelligence_dashboard_section.dart';
import '../../widgets/dashboard/day_by_day_analytics_section.dart';
import '../inventory/expiry_management_screen.dart';

class DesktopDashboardView extends ConsumerStatefulWidget {
  final Function(int viewIndex)? onNavigateTo;

  const DesktopDashboardView({super.key, this.onNavigateTo});

  @override
  ConsumerState<DesktopDashboardView> createState() =>
      _DesktopDashboardViewState();
}

class _DesktopDashboardViewState extends ConsumerState<DesktopDashboardView> {
  bool _showSevenDayChart = false;
  int _dashboardTab = 0; // 0: Overview, 1: Day-by-Day Analytics

  void _refreshAll() {
    ref.invalidate(todayStatsProvider);
    ref.invalidate(todayTopProductsProvider);
    ref.invalidate(topProductsProvider);
    ref.invalidate(profitLossProvider);
    ref.invalidate(todaySalesProvider);
    ref.invalidate(stockExpiryItemsProvider);
    ref.invalidate(shopDashboardPulseProvider);
    ref.invalidate(smartDashboardBundleProvider);
    ref.invalidate(dailyDeepDiveProvider);
    ref.invalidate(dayByDayBreakdownProvider);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final isDark = settings.isDarkMode;
    final todayStatsAsync = ref.watch(todayStatsProvider);
    final topProductsAsync = ref.watch(todayTopProductsProvider);
    final todaySalesAsync = ref.watch(todaySalesProvider);
    final pulseAsync = ref.watch(shopDashboardPulseProvider);
    final expirySummary = ref.watch(expirySummaryProvider);

    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    final pulse = pulseAsync.valueOrNull ?? const <String, dynamic>{};
    final lowStockCount = (pulse['low_stock_count'] as num?)?.toInt() ?? 0;
    final outOfStockCount = (pulse['out_of_stock_count'] as num?)?.toInt() ?? 0;

    return Scaffold(
      backgroundColor: bg,
      body: RefreshIndicator(
        onRefresh: () async => _refreshAll(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header Row ──
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          posL10n.storeDashboardTitle,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          posL10n.dashboardSubtitle,
                          style: GoogleFonts.inter(fontSize: 13, color: textSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _refreshAll,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                      const SizedBox(width: 4),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.bar_chart_rounded, size: 16),
                        label: Text(posL10n.allReports),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ReportsScreen()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.point_of_sale_rounded, size: 16),
                        label: Text(posL10n.goToPos),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => widget.onNavigateTo?.call(0),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // ── Clean 2-Tab Switcher (Zero layout jump, zero overload) ──
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : const Color(0xFFE2E8F0).withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildChartTab(
                      label: settings.languageCode == 'si'
                          ? '📊 අද සාරාංශය (Overview)'
                          : '📊 Today Overview',
                      selected: _dashboardTab == 0,
                      onTap: () => setState(() => _dashboardTab = 0),
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                    _buildChartTab(
                      label: settings.languageCode == 'si'
                          ? '📅 දවසින් දවස විශ්ලේෂණය (Today vs Yesterday)'
                          : '📅 Day-by-Day Analytics',
                      selected: _dashboardTab == 1,
                      onTap: () => setState(() => _dashboardTab = 1),
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              if (_dashboardTab == 1) ...[
                const DayByDayAnalyticsSection(),
                const SizedBox(height: 24),
              ] else ...[
              // ── 0. Smart Intelligence Briefing, Run-Out, Expiry & Watchdog ──
              SmartIntelligenceDashboardSection(
                  onNavigateTo: widget.onNavigateTo),
              const SizedBox(height: 20),

              // ── 1. Shopkeeper KPI Row ──
              todayStatsAsync.when(
                data: (stats) {
                  final totalRevenue =
                      (stats['totalSales'] as num?)?.toDouble() ??
                          (stats['total_sales'] as num?)?.toDouble() ??
                          0.0;
                  final totalInvoices =
                      (stats['totalOrders'] as num?)?.toInt() ??
                          (stats['bill_count'] as num?)?.toInt() ??
                          0;
                  final totalProfit =
                      (stats['totalProfit'] as num?)?.toDouble() ??
                          (stats['total_profit'] as num?)?.toDouble() ??
                          0.0;
                  final avgOrder =
                      (stats['averageTicket'] as num?)?.toDouble() ??
                          (totalInvoices > 0 ? totalRevenue / totalInvoices : 0.0);
                  final grossMarginPct =
                      totalRevenue > 0 ? (totalProfit / totalRevenue) * 100 : 0.0;

                  final drawerCash =
                      (pulse['estimated_drawer_cash'] as num?)?.toDouble() ??
                          totalRevenue;
                  final todayExp =
                      (pulse['today_expenses'] as num?)?.toDouble() ?? 0.0;
                  final custDue =
                      (pulse['customer_credit_due'] as num?)?.toDouble() ?? 0.0;
                  final custCnt =
                      (pulse['customer_credit_count'] as num?)?.toInt() ?? 0;
                  final supDue =
                      (pulse['supplier_pending_due'] as num?)?.toDouble() ?? 0.0;

                  return Row(
                    children: [
                      Expanded(
                        child: _buildKpiCard(
                          title: posL10n.todaysRevenue,
                          value: Formatters.currency(totalRevenue),
                          subtitle:
                              '${posL10n.billsInvoices}: $totalInvoices • Avg ${Formatters.currency(avgOrder)}',
                          icon: Icons.payments_rounded,
                          color: AppTheme.primaryGreen,
                          cardBg: cardBg,
                          border: border,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _buildKpiCard(
                          title: posL10n.grossProfit,
                          value: Formatters.currency(totalProfit),
                          subtitle:
                              '${grossMarginPct.toStringAsFixed(1)}% • ${posL10n.todayExpensesShort}: ${Formatters.currency(todayExp)}',
                          icon: totalProfit < 0
                              ? Icons.trending_down_rounded
                              : Icons.trending_up_rounded,
                          color: totalProfit < 0
                              ? AppTheme.errorRed
                              : AppTheme.primaryBlue,
                          valueColor:
                              totalProfit < 0 ? AppTheme.errorRed : null,
                          cardBg: cardBg,
                          border: border,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _buildKpiCard(
                          title: posL10n.estDrawerCashLabel,
                          value: Formatters.currency(drawerCash),
                          subtitle: posL10n.drawerCashSub,
                          icon: Icons.point_of_sale_rounded,
                          color: Colors.teal,
                          cardBg: cardBg,
                          border: border,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _buildCreditPayablesCard(
                          posL10n: posL10n,
                          custDue: custDue,
                          custCnt: custCnt,
                          supDue: supDue,
                          cardBg: cardBg,
                          border: border,
                          textPrimary: textPrimary,
                          textSecondary: textSecondary,
                        ),
                      ),
                    ],
                  );
                },
                loading: () => const SizedBox(
                    height: 112,
                    child: Center(child: CircularProgressIndicator())),
                error: (e, _) => Center(child: Text('Error loading stats: $e')),
              ),
              const SizedBox(height: 16),

              // ── Actionable Stock & Expiry Alert Banners ──
              if (lowStockCount > 0 || outOfStockCount > 0) ...[
                _buildStockAlertBanner(
                  posL10n: posL10n,
                  lowCount: lowStockCount,
                  outCount: outOfStockCount,
                  textSecondary: textSecondary,
                ),
                const SizedBox(height: 12),
              ],
              if (expirySummary.totalExpiredProducts > 0 ||
                  expirySummary.expiringSoonProducts > 0) ...[
                _buildExpiryAlertBanner(
                  context,
                  expirySummary,
                  cardBg,
                  border,
                  textPrimary,
                  textSecondary,
                ),
                const SizedBox(height: 16),
              ] else
                const SizedBox(height: 4),

              // ── 2. Middle Row: Sales Velocity / 7-Day Chart + Payment & Cash Mix ──
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Left: Hourly Today OR Last 7 Days Bar Chart
                  Expanded(
                    flex: 6,
                    child: Container(
                      padding: const EdgeInsets.all(20),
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
                                  _showSevenDayChart
                                      ? posL10n.dailySalesChartTitle
                                      : posL10n.hourlySalesVelocity,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: textPrimary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _buildChartTab(
                                      label: posL10n.todayHourlyTab,
                                      selected: !_showSevenDayChart,
                                      onTap: () => setState(
                                          () => _showSevenDayChart = false),
                                      textPrimary: textPrimary,
                                      textSecondary: textSecondary,
                                    ),
                                    _buildChartTab(
                                      label: posL10n.last7DaysTab,
                                      selected: _showSevenDayChart,
                                      onTap: () => setState(
                                          () => _showSevenDayChart = true),
                                      textPrimary: textPrimary,
                                      textSecondary: textSecondary,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (_showSevenDayChart)
                            pulseAsync.when(
                              data: (p) {
                                final rows = (p['last_7_days'] as List?)
                                        ?.cast<Map<String, dynamic>>() ??
                                    const [];
                                return SalesChart(
                                  data: rows,
                                  height: 220,
                                  emptyText: posL10n.noSalesTodayText,
                                );
                              },
                              loading: () => const SizedBox(
                                  height: 220,
                                  child: Center(
                                      child: CircularProgressIndicator())),
                              error: (_, __) => const SizedBox(
                                  height: 220,
                                  child: Center(
                                      child: Text('Chart unavailable'))),
                            )
                          else
                            todaySalesAsync.when(
                              data: (sales) {
                                if (sales.isEmpty) {
                                  return SizedBox(
                                    height: 220,
                                    child: Center(
                                      child: Text(posL10n.noSalesTodayText,
                                          style: TextStyle(color: textSecondary)),
                                    ),
                                  );
                                }

                                final slots = List.generate(7, (_) => 0.0);
                                for (final s in sales) {
                                  final hour = s.createdAt.hour;
                                  if (hour < 10) {
                                    slots[0] += s.total;
                                  } else if (hour < 12) {
                                    slots[1] += s.total;
                                  } else if (hour < 14) {
                                    slots[2] += s.total;
                                  } else if (hour < 16) {
                                    slots[3] += s.total;
                                  } else if (hour < 18) {
                                    slots[4] += s.total;
                                  } else if (hour < 20) {
                                    slots[5] += s.total;
                                  } else {
                                    slots[6] += s.total;
                                  }
                                }

                                final maxVal =
                                    slots.fold(100.0, (m, v) => v > m ? v : m);

                                return SizedBox(
                                  height: 220,
                                  child: BarChart(
                                    BarChartData(
                                      alignment: BarChartAlignment.spaceAround,
                                      maxY: maxVal * 1.15,
                                      barTouchData: BarTouchData(
                                        touchTooltipData: BarTouchTooltipData(
                                          getTooltipItem: (group, groupIndex,
                                              rod, rodIndex) {
                                            return BarTooltipItem(
                                              Formatters.currency(rod.toY),
                                              const TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.bold),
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
                                              const labels = [
                                                '<10am',
                                                '10am',
                                                '12pm',
                                                '2pm',
                                                '4pm',
                                                '6pm',
                                                '8pm+'
                                              ];
                                              final idx = val.toInt();
                                              if (idx >= 0 &&
                                                  idx < labels.length) {
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 6),
                                                  child: Text(labels[idx],
                                                      style: TextStyle(
                                                          fontSize: 11,
                                                          color:
                                                              textSecondary)),
                                                );
                                              }
                                              return const SizedBox.shrink();
                                            },
                                          ),
                                        ),
                                        leftTitles: const AxisTitles(
                                            sideTitles:
                                                SideTitles(showTitles: false)),
                                        topTitles: const AxisTitles(
                                            sideTitles:
                                                SideTitles(showTitles: false)),
                                        rightTitles: const AxisTitles(
                                            sideTitles:
                                                SideTitles(showTitles: false)),
                                      ),
                                      gridData: FlGridData(
                                        show: true,
                                        drawVerticalLine: false,
                                        getDrawingHorizontalLine: (_) => FlLine(
                                          color: Colors.grey
                                              .withValues(alpha: 0.14),
                                          strokeWidth: 1,
                                        ),
                                      ),
                                      borderData: FlBorderData(show: false),
                                      barGroups:
                                          List.generate(slots.length, (i) {
                                        return BarChartGroupData(
                                          x: i,
                                          barRods: [
                                            BarChartRodData(
                                              toY: slots[i],
                                              color: AppTheme.primaryGreen,
                                              width: 28,
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                      top: Radius.circular(6)),
                                            ),
                                          ],
                                        );
                                      }),
                                    ),
                                  ),
                                );
                              },
                              loading: () => const SizedBox(
                                  height: 220,
                                  child: Center(
                                      child: CircularProgressIndicator())),
                              error: (_, __) => const SizedBox(
                                  height: 220,
                                  child: Center(
                                      child: Text('Chart unavailable'))),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),

                  // Right: Payment Breakdown, Collections/Expenses & Quick Analysis
                  Expanded(
                    flex: 4,
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            posL10n.paymentMethodsBreakdown,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: textPrimary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          todaySalesAsync.when(
                            data: (sales) {
                              double cashTotal = 0;
                              double cardTotal = 0;
                              double creditTotal = 0;
                              double otherTotal = 0;

                              for (final s in sales) {
                                switch (s.paymentMethod.toLowerCase()) {
                                  case 'cash':
                                    cashTotal += s.total;
                                    break;
                                  case 'card':
                                    cardTotal += s.total;
                                    break;
                                  case 'credit':
                                    creditTotal += s.total;
                                    break;
                                  default:
                                    otherTotal += s.total;
                                    break;
                                }
                              }

                              final grandTotal = cashTotal +
                                  cardTotal +
                                  creditTotal +
                                  otherTotal;
                              final collectedToday =
                                  (pulse['today_credit_collected'] as num?)
                                          ?.toDouble() ??
                                      0.0;
                              final expensesToday =
                                  (pulse['today_expenses'] as num?)
                                          ?.toDouble() ??
                                      0.0;

                              return Column(
                                children: [
                                  _buildPaymentRow(
                                      posL10n.cash,
                                      cashTotal,
                                      grandTotal,
                                      AppTheme.primaryGreen,
                                      textPrimary),
                                  const SizedBox(height: 8),
                                  _buildPaymentRow(
                                      posL10n.card,
                                      cardTotal,
                                      grandTotal,
                                      AppTheme.primaryBlue,
                                      textPrimary),
                                  const SizedBox(height: 8),
                                  _buildPaymentRow(
                                      posL10n.credit,
                                      creditTotal,
                                      grandTotal,
                                      Colors.orange.shade700,
                                      textPrimary),
                                  if (otherTotal > 0) ...[
                                    const SizedBox(height: 8),
                                    _buildPaymentRow(
                                        'Other / QR',
                                        otherTotal,
                                        grandTotal,
                                        AppTheme.primaryPurple,
                                        textPrimary),
                                  ],
                                  if (collectedToday > 0 ||
                                      expensesToday > 0) ...[
                                    const SizedBox(height: 10),
                                    const Divider(height: 12),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(posL10n.collectionsTodayLabel,
                                            style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: textSecondary)),
                                        Text(
                                            '+ ${Formatters.currency(collectedToday)}',
                                            style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryGreen)),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(posL10n.todayExpensesShort,
                                            style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: textSecondary)),
                                        Text(
                                            '- ${Formatters.currency(expensesToday)}',
                                            style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.errorRed)),
                                      ],
                                    ),
                                  ],
                                ],
                              );
                            },
                            loading: () => const Center(
                                child: CircularProgressIndicator()),
                            error: (_, __) => const Text(
                                'Unable to load payment breakdown'),
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 8),

                          // Quick Navigation to Specialized Reports
                          Text(posL10n.quickAnalysisLabel,
                              style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: textSecondary)),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'ලාභ-අලාභ (P&L)' : 'P&L Statement',
                                  Icons.account_balance_wallet_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const ProfitLossScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'තොග වටිනාකම් (Audit)' : 'Inventory Audit',
                                  Icons.inventory_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const InventoryReportScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'කාණ්ඩ විශ්ලේෂණය' : 'Categories',
                                  Icons.pie_chart_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const CategoryDashboardScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'ලාභදායීත්වය' : 'Profitability',
                                  Icons.analytics_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const AnalyticsDashboardScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'කාර්යබහුල වේලාවන්' : 'Peak Hours',
                                  Icons.access_time_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const PeakHoursScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'සේවක විකුණුම්' : 'Staff Sales',
                                  Icons.badge_rounded,
                                  () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const EmployeeReportsScreen()));
                              }, isDark),
                              _buildQuickChip(
                                  context,
                                  posL10n.isSi ? 'VAT / බදු වාර්තාව' : 'VAT / Tax Audit',
                                  Icons.receipt_long_rounded, () {
                                Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const VatReportScreen()));
                              }, isDark),
                              _buildQuickChip(
                                context,
                                posL10n.isSi ? 'Z-Report (දවස අවසානය)' : 'Day Close Z-Report',
                                Icons.summarize_rounded,
                                () => ShiftCloseZReportDialog.show(context),
                                isDark,
                              ),
                              _buildQuickChip(
                                context,
                                posL10n.isSi ? 'නොවිකිණෙන බඩු' : 'Dead Stock',
                                Icons.hourglass_empty_rounded,
                                () {
                                  final prods = ref.read(productsProvider).valueOrNull ?? const <Product>[];
                                  DeadStockReportDialog.show(context, prods);
                                },
                                isDark,
                              ),
                              _buildQuickChip(
                                context,
                                posL10n.isSi ? 'කල් ඉකුත්වීම් (Expiry)' : 'Expiry Clearance',
                                Icons.event_busy_rounded,
                                () {
                                  final prods = ref.read(productsProvider).valueOrNull ?? const <Product>[];
                                  ExpiryClearanceDialog.show(context, prods);
                                },
                                isDark,
                              ),
                              _buildQuickChip(
                                context,
                                posL10n.isSi ? 'තොග ගණන් (Audit)' : 'Stock Audit',
                                Icons.fact_check_outlined,
                                () {
                                  final prods = ref.read(productsProvider).valueOrNull ?? const <Product>[];
                                  StockTakeAuditDialog.show(context, prods);
                                },
                                isDark,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // ── 3. Bottom Row: Top Selling Products Leaderboard with Remaining Stock ──
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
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
                            posL10n.topSellingProducts,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          icon: const Icon(Icons.inventory_2_rounded, size: 14),
                          label: Text(posL10n.manageStock),
                          onPressed: () => widget.onNavigateTo?.call(2),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    topProductsAsync.when(
                      data: (items) {
                        if (items.isEmpty) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: Text(
                                  posL10n.isSi
                                      ? 'අද දිනයේ විකුණුම් වාර්තා තවම නොමැත.'
                                      : 'No product sales data available for today.',
                                  style: TextStyle(color: textSecondary)),
                            ),
                          );
                        }

                        return Table(
                          columnWidths: const {
                            0: FixedColumnWidth(48),
                            1: FlexColumnWidth(4),
                            2: FlexColumnWidth(2),
                            3: FlexColumnWidth(2),
                            4: FlexColumnWidth(2),
                          },
                          children: [
                            TableRow(
                              decoration: BoxDecoration(
                                border: Border(
                                    bottom:
                                        BorderSide(color: border, width: 1.5)),
                              ),
                              children: [
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text('#',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: textSecondary,
                                            fontSize: 12))),
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(posL10n.productCol,
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: textSecondary,
                                            fontSize: 12))),
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(posL10n.stockRemainingCol,
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: textSecondary,
                                            fontSize: 12))),
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(posL10n.qtySoldCol,
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: textSecondary,
                                            fontSize: 12))),
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(posL10n.totalRevenueCol,
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: textSecondary,
                                            fontSize: 12))),
                              ],
                            ),
                            ...items.asMap().entries.map((entry) {
                              final idx = entry.key + 1;
                              final item = entry.value;
                              final name = item['product_name'] ??
                                  item['name'] ??
                                  'Unknown Item';
                              final qty = ((item['total_quantity'] ??
                                          item['total_qty']) as num?)
                                      ?.toDouble() ??
                                  0.0;
                              final rev = ((item['total_sales'] ??
                                          item['totalSales']) as num?)
                                      ?.toDouble() ??
                                  0.0;
                              final curStock =
                                  (item['current_stock'] as num?)?.toDouble() ??
                                      0.0;
                              final minStock =
                                  (item['min_stock'] as num?)?.toDouble() ??
                                      10.0;
                              final unit = (item['unit'] as String?) ?? 'pcs';
                              final prodType =
                                  (item['product_type'] as String?) ??
                                      'product';

                              final isOut =
                                  prodType == 'product' && curStock <= 0;
                              final isLow = prodType == 'product' &&
                                  curStock > 0 &&
                                  curStock < minStock;
                              final stockColor = isOut
                                  ? AppTheme.errorRed
                                  : isLow
                                      ? const Color(0xFFF59E0B)
                                      : AppTheme.primaryGreen;

                              return TableRow(
                                decoration: BoxDecoration(
                                  border: Border(
                                      bottom: BorderSide(
                                          color: border.withValues(alpha: 0.5),
                                          width: 0.8)),
                                ),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: Text(idx.toString(),
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: textSecondary)),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: Text(name.toString(),
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: textPrimary)),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: prodType == 'service'
                                          ? Text('—',
                                              style: TextStyle(
                                                  color: textSecondary))
                                          : Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: stockColor.withValues(
                                                    alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '${curStock == curStock.roundToDouble() ? curStock.toInt() : curStock.toStringAsFixed(1)} $unit',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.bold,
                                                  color: stockColor,
                                                ),
                                              ),
                                            ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: Text(
                                      qty == qty.roundToDouble()
                                          ? qty.toInt().toString()
                                          : qty.toStringAsFixed(1),
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: textPrimary),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: Text(
                                      Formatters.currency(rev),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryGreen),
                                    ),
                                  ),
                                ],
                              );
                            }),
                          ],
                        );
                      },
                      loading: () => const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: CircularProgressIndicator())),
                      error: (e, _) => Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text('Error loading top products: $e')),
                    ),
                  ],
                ),
              ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChartTab({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primaryGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    String? subtitle,
    required IconData icon,
    required Color color,
    Color? valueColor,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: textSecondary,
                    letterSpacing: 0.6,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: valueColor ?? textPrimary,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: GoogleFonts.inter(fontSize: 11, color: textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCreditPayablesCard({
    required PosL10n posL10n,
    required double custDue,
    required int custCnt,
    required double supDue,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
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
                  posL10n.receivablesPayablesTitle,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: textSecondary,
                    letterSpacing: 0.6,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.account_balance_wallet_rounded,
                    color: Colors.amber.shade700, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 10),
          InkWell(
            onTap: () => widget.onNavigateTo?.call(4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${posL10n.customerDueLabel} ($custCnt)',
                    style: GoogleFonts.inter(
                        fontSize: 11.5, color: textSecondary)),
                Text(
                  Formatters.currency(custDue),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: custDue > 0 ? Colors.amber.shade700 : textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          InkWell(
            onTap: () => widget.onNavigateTo?.call(5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(posL10n.supplierDueLabel,
                    style: GoogleFonts.inter(
                        fontSize: 11.5, color: textSecondary)),
                Text(
                  Formatters.currency(supDue),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: supDue > 0 ? AppTheme.errorRed : textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStockAlertBanner({
    required PosL10n posL10n,
    required int lowCount,
    required int outCount,
    required Color textSecondary,
  }) {
    final alertColor =
        outCount > 0 ? const Color(0xFFF59E0B) : Colors.amber.shade700;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: alertColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: alertColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.inventory_2_outlined, color: alertColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              posL10n.stockAlertSummary(lowCount, outCount),
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => widget.onNavigateTo?.call(2),
            icon: const Icon(Icons.arrow_forward_rounded, size: 15),
            label: Text(posL10n.reviewInventoryBtn),
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentRow(String method, double amount, double total,
      Color color, Color textPrimary) {
    final pct = total > 0 ? (amount / total) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(method,
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: textPrimary)),
            Text(Formatters.currency(amount),
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: textPrimary)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            backgroundColor: color.withValues(alpha: 0.15),
            color: color,
            minHeight: 6,
          ),
        ),
      ],
    );
  }

  Widget _buildQuickChip(BuildContext context, String label, IconData icon,
      VoidCallback onTap, bool isDark) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: AppTheme.primaryGreen),
            const SizedBox(width: 6),
            Text(label,
                style: GoogleFonts.inter(
                    fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildExpiryAlertBanner(
    BuildContext context,
    ExpirySummary summary,
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSecondary,
  ) {
    final hasExpired = summary.totalExpiredProducts > 0;
    final primaryAlertColor =
        hasExpired ? AppTheme.errorRed : const Color(0xFFF59E0B);
    final bannerBg = hasExpired
        ? AppTheme.errorRed.withValues(alpha: 0.08)
        : const Color(0xFFF59E0B).withValues(alpha: 0.08);
    final bannerBorder = hasExpired
        ? AppTheme.errorRed.withValues(alpha: 0.3)
        : const Color(0xFFF59E0B).withValues(alpha: 0.3);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: bannerBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: bannerBorder, width: 1.5),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: primaryAlertColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              hasExpired ? Icons.warning_rounded : Icons.schedule_rounded,
              color: primaryAlertColor,
              size: 26,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      hasExpired
                          ? 'Expired Stock Alert'
                          : 'Upcoming Expiry Warning',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: primaryAlertColor,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (hasExpired)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.errorRed,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${summary.totalExpiredProducts} Expired',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    if (summary.expiringSoonProducts > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${summary.expiringSoonProducts} Expiring Soon',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hasExpired
                      ? '${summary.totalExpiredProducts} product(s) (${summary.totalExpiredStockQty.toStringAsFixed(0)} units) have passed their expiry date and are automatically blocked from checkout.'
                      : '${summary.expiringSoonProducts} product(s) (${summary.expiringSoonStockQty.toStringAsFixed(0)} units) are approaching expiration.',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.arrow_forward_rounded, size: 16),
            label: Text(hasExpired ? 'Manage Expiries' : 'Review Stock'),
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryAlertColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              elevation: 0,
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpiryManagementScreen(
                    initialTab: hasExpired
                        ? ExpiryTab.expired
                        : ExpiryTab.expiringSoon,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
