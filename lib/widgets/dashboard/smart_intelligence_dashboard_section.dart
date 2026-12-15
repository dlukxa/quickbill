import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/smart_intelligence_provider.dart';
import '../../services/smart_intelligence_service.dart';
import '../inventory/smart_reorder_predictor_dialog.dart';

/// Displays Smart Features #7 (Mudalali Daily Briefing), #1 (Stock Run-Out Predictor),
/// #5 (Smart Expiry Clearance), and #4 (Owner Security Watchdog) right on DesktopDashboardView.
class SmartIntelligenceDashboardSection extends ConsumerWidget {
  final Function(int viewIndex)? onNavigateTo;

  const SmartIntelligenceDashboardSection({super.key, this.onNavigateTo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final currentEmp = ref.watch(currentEmployeeProvider).valueOrNull;
    final isOwnerOrManager = currentEmp == null ||
        currentEmp.role.name.toLowerCase() == 'owner' ||
        currentEmp.role.name.toLowerCase() == 'manager';

    final bundleAsync = ref.watch(smartDashboardBundleProvider);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return bundleAsync.when(
      loading: () => Container(
        width: double.infinity,
        height: 248,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 240,
              height: 16,
              decoration: BoxDecoration(
                color: textSecondary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              height: 64,
              decoration: BoxDecoration(
                color: textSecondary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: Row(
                children: List.generate(
                  3,
                  (i) => Expanded(
                    child: Container(
                      margin: EdgeInsets.only(right: i < 2 ? 12 : 0),
                      decoration: BoxDecoration(
                        color: textSecondary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (bundle) {
        final insights = isSi ? bundle.briefing.insightsSi : bundle.briefing.insightsEn;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── #7: Mudalali Daily Smart Briefing ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? [const Color(0xFF1E293B), const Color(0xFF0F2922)]
                      : [const Color(0xFFF0FDF4), const Color(0xFFEFF6FF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppTheme.primaryGreen.withValues(alpha: isDark ? 0.35 : 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreen.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.auto_awesome_rounded,
                            color: AppTheme.primaryGreen, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isSi
                              ? 'අද කඩේ තත්ත්වය — Smart ව්‍යාපාරික සාරාංශය'
                              : 'Today’s Smart Business Briefing',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => SmartReorderPredictorDialog.show(context),
                        icon: const Icon(Icons.insights_rounded, size: 16),
                        label: Text(
                          isSi ? 'Smart ඇණවුම් & Expire' : 'Smart Reorder & Expiry',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ...insights.map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Icon(Icons.bolt_rounded,
                                size: 14, color: AppTheme.primaryGreen),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              line,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white.withValues(alpha: 0.9) : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // ── Smart Action Cards Row (#1 Run-Out + #5 Expiry + #4 Owner Watchdog) ──
            LayoutBuilder(
              builder: (context, constraints) {
                final cards = <Widget>[
                  _buildRunoutCard(
                    context,
                    bundle.runoutPredictions,
                    cardBg,
                    border,
                    textPrimary,
                    textSecondary,
                    isSi,
                  ),
                  _buildExpiryAdvisorCard(
                    context,
                    bundle.expiryAdvices,
                    cardBg,
                    border,
                    textPrimary,
                    textSecondary,
                    isSi,
                  ),
                  if (isOwnerOrManager)
                    _buildWatchdogCard(
                      bundle.watchdog,
                      cardBg,
                      border,
                      textPrimary,
                      textSecondary,
                      isSi,
                    ),
                ];

                if (constraints.maxWidth < 920) {
                  return Column(
                    children: [
                      for (int i = 0; i < cards.length; i++) ...[
                        cards[i],
                        if (i < cards.length - 1) const SizedBox(height: 12),
                      ],
                    ],
                  );
                }

                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < cards.length; i++) ...[
                        Expanded(child: cards[i]),
                        if (i < cards.length - 1) const SizedBox(width: 14),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildRunoutCard(
    BuildContext context,
    List<StockRunoutPrediction> list,
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSecondary,
    bool isSi,
  ) {
    final top = list.take(3).toList();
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
              const Icon(Icons.trending_down_rounded, color: Colors.orange, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi ? 'ඉක්මනින් ඉවර වෙන තොග' : 'Predicted Stock Run-Out',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => SmartReorderPredictorDialog.show(context, initialTab: 0),
                child: Text(isSi ? 'ඔක්කොම (${list.length})' : 'All (${list.length})'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (top.isEmpty)
            Text(
              isSi ? 'සියලු වේගවත් භාණ්ඩ ප්‍රමාණවත්ව ඇත ✓' : 'All fast-moving stock looks healthy ✓',
              style: GoogleFonts.notoSansSinhala(fontSize: 12, color: AppTheme.primaryGreen),
            )
          else
            ...top.map(
              (it) => Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        it.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: (it.isUrgent ? Colors.redAccent : Colors.orange)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isSi
                            ? 'දින ${it.daysRemaining.toStringAsFixed(1)} • +${it.recommendedOrderQty.toStringAsFixed(0)}'
                            : '${it.daysRemaining.toStringAsFixed(1)}d • +${it.recommendedOrderQty.toStringAsFixed(0)}',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: it.isUrgent ? Colors.redAccent : Colors.orange,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildExpiryAdvisorCard(
    BuildContext context,
    List<ExpiryClearanceAdvice> list,
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSecondary,
    bool isSi,
  ) {
    final top = list.take(3).toList();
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
              const Icon(Icons.local_offer_rounded, color: Colors.amber, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi ? 'Expire Clearance යෝජනා' : 'Smart Expiry Clearance',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => SmartReorderPredictorDialog.show(context, initialTab: 1),
                child: Text(isSi ? 'වට්ටම් දාන්න (${list.length})' : 'Clear (${list.length})'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (top.isEmpty)
            Text(
              isSi ? 'දින 14ක් ඇතුළත පාඩු වන Expire තොග නැත ✓' : 'No expiring items at risk in 14d ✓',
              style: GoogleFonts.notoSansSinhala(fontSize: 12, color: AppTheme.primaryGreen),
            )
          else
            ...top.map(
              (a) => Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        a.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isSi
                          ? 'දින ${a.daysUntilExpiry} • -${a.suggestedDiscountPercent}%'
                          : '${a.daysUntilExpiry}d • -${a.suggestedDiscountPercent}%',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.amber.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWatchdogCard(
    SecurityWatchdogSummary w,
    Color cardBg,
    Color border,
    Color textPrimary,
    Color textSecondary,
    bool isSi,
  ) {
    final alerts = isSi ? w.recentAlertsSi : w.recentAlertsEn;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: w.hasAlerts ? Colors.redAccent.withValues(alpha: 0.45) : border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.shield_rounded,
                color: w.hasAlerts ? Colors.redAccent : AppTheme.primaryGreen,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi ? 'කැෂියර් ආරක්ෂක අවධානය' : 'Owner Security Watchdog',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (w.hasAlerts ? Colors.redAccent : AppTheme.primaryGreen)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  w.hasAlerts
                      ? (isSi
                          ? 'සිදුවීම් ${w.totalFlaggedEvents}'
                          : '${w.totalFlaggedEvents} events')
                      : 'OK',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: w.hasAlerts ? Colors.redAccent : AppTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!w.hasAlerts)
            Text(
              isSi
                  ? 'අද කිසිම සැකසහිත ගනුදෙනුවක් නැත ✓'
                  : 'No suspicious cashier activity today ✓',
              style: GoogleFonts.notoSansSinhala(fontSize: 12, color: AppTheme.primaryGreen),
            )
          else
            ...alerts.take(3).map(
              (a) => Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  '• $a',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12,
                    color: textSecondary,
                  ),
                ),
              ),
            ),
          if (w.highDiscountTotalToday > 0) ...[
            const SizedBox(height: 4),
            Text(
              isSi
                  ? 'අද ලොකු වට්ටම් එකතුව: Rs. ${NumberFormat('#,##0').format(w.highDiscountTotalToday)}'
                  : 'High discounts total: Rs. ${NumberFormat('#,##0').format(w.highDiscountTotalToday)}',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.redAccent,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
