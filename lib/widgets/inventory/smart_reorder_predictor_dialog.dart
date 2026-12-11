import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/theme.dart';
import '../../models/discount.dart';
import '../../providers/discount_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/smart_intelligence_provider.dart';
import '../../services/smart_intelligence_service.dart';

/// Full-featured Smart Stock Run-Out Predictor & Auto-Reorder + Smart Expiry Clearance Advisor.
class SmartReorderPredictorDialog extends ConsumerStatefulWidget {
  final int initialTab; // 0 = Stock Run-Out Predictor, 1 = Expiry Clearance Advisor

  const SmartReorderPredictorDialog({super.key, this.initialTab = 0});

  static Future<void> show(BuildContext context, {int initialTab = 0}) {
    return showDialog<void>(
      context: context,
      builder: (_) => SmartReorderPredictorDialog(initialTab: initialTab),
    );
  }

  @override
  ConsumerState<SmartReorderPredictorDialog> createState() =>
      _SmartReorderPredictorDialogState();
}

class _SmartReorderPredictorDialogState
    extends ConsumerState<SmartReorderPredictorDialog> {
  late int _tabIndex;
  String? _selectedSupplierFilter;
  final Set<int> _appliedExpiryIds = {};

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
  }

  Future<void> _sendWhatsAppOrder(
    List<StockRunoutPrediction> items, {
    String? supplierPhone,
    String? supplierName,
  }) async {
    final settings = ref.read(settingsProvider);
    final isSi = settings.languageCode == 'si';
    final shopName = settings.shopName.isNotEmpty ? settings.shopName : 'QuickBill Store';

    final buffer = StringBuffer();
    if (isSi) {
      buffer.writeln('*ඇණවුම් ලැයිස්තුව (Purchase Order) — $shopName*');
      if (supplierName != null) buffer.writeln('සැපයුම්කරු: $supplierName');
      buffer.writeln('දිනය: ${DateFormat('yyyy-MM-dd').format(DateTime.now())}');
      buffer.writeln('──────────────────');
      for (int i = 0; i < items.length; i++) {
        final it = items[i];
        buffer.writeln(
            '${i + 1}. ${it.displayName} — *${it.recommendedOrderQty.toStringAsFixed(0)} ${it.unit}* (දැනට: ${it.currentStock.toStringAsFixed(0)})');
      }
      buffer.writeln('──────────────────');
      buffer.writeln('කරුණාකර මිල ගණන් සහ ලබා දිය හැකි දිනය දන්වන්න. ස්තූතියි!');
    } else {
      buffer.writeln('*Purchase Order — $shopName*');
      if (supplierName != null) buffer.writeln('Supplier: $supplierName');
      buffer.writeln('Date: ${DateFormat('yyyy-MM-dd').format(DateTime.now())}');
      buffer.writeln('──────────────────');
      for (int i = 0; i < items.length; i++) {
        final it = items[i];
        buffer.writeln(
            '${i + 1}. ${it.displayName} — *${it.recommendedOrderQty.toStringAsFixed(0)} ${it.unit}* (In Stock: ${it.currentStock.toStringAsFixed(0)})');
      }
    }

    final text = buffer.toString();
    final cleanPhone = (supplierPhone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final formattedPhone = cleanPhone.startsWith('0') && cleanPhone.length == 10
        ? '94${cleanPhone.substring(1)}'
        : cleanPhone;

    final uri = formattedPhone.isNotEmpty
        ? Uri.parse('https://wa.me/$formattedPhone?text=${Uri.encodeComponent(text)}')
        : Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi ? 'Order List එක Copy වුණා — WhatsApp හි Paste කරන්න!' : 'Order List copied to clipboard!',
            ),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    }
  }

  Future<void> _applySmartExpiryDiscount(ExpiryClearanceAdvice advice) async {
    final notifier = ref.read(discountsProvider.notifier);
    final existing = notifier.getActiveDiscountSync(advice.productId);
    final disc = Discount(
      id: existing?.id,
      productId: advice.productId,
      discountValue: advice.suggestedDiscountPercent.toDouble(),
      discountType: 'percentage',
      startDate: DateTime.now().subtract(const Duration(hours: 1)),
      endDate: advice.expiryDate.add(const Duration(days: 1)),
      isActive: true,
    );
    if (existing != null) {
      await notifier.updateDiscount(disc);
    } else {
      await notifier.addDiscount(disc);
    }
    if (!mounted) return;
    setState(() => _appliedExpiryIds.add(advice.productId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${advice.displayName} සඳහා ${advice.suggestedDiscountPercent}% Clearance වට්ටම සක්‍රීය කළා!',
        ),
        backgroundColor: AppTheme.primaryGreen,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final bundleAsync = ref.watch(smartDashboardBundleProvider);

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: 820,
        height: 620,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 16, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.auto_awesome_rounded,
                        color: AppTheme.primaryGreen, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isSi
                              ? 'Smart තොග අනාවැකිය & Expire ආරක්ෂකය'
                              : 'Smart Stock Predictor & Expiry Advisor',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          isSi
                              ? 'පසුගිය දින 30 විකුණුම් වේගය මත ඉබේම ගණනය කළ ඇණවුම් සහ වට්ටම් යෝජනා'
                              : 'Calculated automatically from your 30-day sales velocity (100% offline)',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () {
                      ref.invalidate(smartDashboardBundleProvider);
                    },
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // Tabs
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(
                children: [
                  _tabChip(
                    selected: _tabIndex == 0,
                    icon: Icons.trending_down_rounded,
                    label: isSi
                        ? 'තොග ඉවර වන දින අනාවැකිය (Reorder)'
                        : 'Stock Run-Out Predictor',
                    onTap: () => setState(() => _tabIndex = 0),
                  ),
                  const SizedBox(width: 10),
                  _tabChip(
                    selected: _tabIndex == 1,
                    icon: Icons.local_offer_rounded,
                    label: isSi
                        ? 'Expire වීමට පෙර Clearance යෝජනා'
                        : 'Smart Expiry Clearance',
                    onTap: () => setState(() => _tabIndex = 1),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),

            // Body
            Expanded(
              child: bundleAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e')),
                data: (bundle) => _tabIndex == 0
                    ? _buildRunoutTab(bundle.runoutPredictions, isDark, isSi)
                    : _buildExpiryTab(bundle.expiryAdvices, isDark, isSi),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabChip({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryGreen.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppTheme.primaryGreen : Colors.grey.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: selected ? AppTheme.primaryGreen : Colors.grey),
            const SizedBox(width: 7),
            Text(
              label,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? AppTheme.primaryGreen : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRunoutTab(
    List<StockRunoutPrediction> allItems,
    bool isDark,
    bool isSi,
  ) {
    if (allItems.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_outline_rounded,
                size: 52, color: AppTheme.primaryGreen),
            const SizedBox(height: 12),
            Text(
              isSi
                  ? 'ඉදිරි දින 14 ඇතුළත ඉවර වෙන වේගයෙන් විකිණෙන බඩු කිසිවක් නැත!'
                  : 'No fast-moving items predicted to run out in the next 14 days.',
              style: GoogleFonts.notoSansSinhala(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }

    final suppliers = allItems
        .map((e) => e.supplierName)
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final filtered = _selectedSupplierFilter == null
        ? allItems
        : allItems.where((e) => e.supplierName == _selectedSupplierFilter).toList();

    final estCost = filtered.fold<double>(0.0, (s, e) => s + e.estimatedOrderCost);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              if (suppliers.isNotEmpty) ...[
                DropdownButton<String?>(
                  value: _selectedSupplierFilter,
                  hint: Text(isSi ? 'සියලු සැපයුම්කරුවන්' : 'All Suppliers'),
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(isSi ? 'සියලු සැපයුම්කරුවන් (${allItems.length})' : 'All Suppliers'),
                    ),
                    ...suppliers.map((s) => DropdownMenuItem<String?>(value: s, child: Text(s))),
                  ],
                  onChanged: (v) => setState(() => _selectedSupplierFilter = v),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  isSi
                      ? 'ඇස්තමේන්තු මිල: Rs. ${NumberFormat('#,##0').format(estCost)}'
                      : 'Est. Reorder Cost: Rs. ${NumberFormat('#,##0').format(estCost)}',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final firstSup = filtered.firstWhere(
                    (e) => e.supplierPhone != null && e.supplierPhone!.isNotEmpty,
                    orElse: () => filtered.first,
                  );
                  _sendWhatsAppOrder(
                    filtered,
                    supplierName: _selectedSupplierFilter,
                    supplierPhone: _selectedSupplierFilter != null ? firstSup.supplierPhone : null,
                  );
                },
                icon: const Icon(Icons.chat_rounded, size: 16),
                label: Text(
                  isSi ? 'WhatsApp Order යවන්න (${filtered.length})' : 'Send WhatsApp Order',
                  style: GoogleFonts.notoSansSinhala(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, idx) {
              final it = filtered[idx];
              final urgentColor = it.isUrgent ? Colors.redAccent : Colors.orange;
              final daysLabel = it.daysRemaining <= 0.5
                  ? (isSi ? 'අදම ඉවරයි!' : 'Out Today!')
                  : (isSi
                      ? 'තව දින ${it.daysRemaining.toStringAsFixed(1)} කින් ඉවරයි'
                      : '${it.daysRemaining.toStringAsFixed(1)} days left');
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: urgentColor.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: urgentColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        daysLabel,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: urgentColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.displayName,
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            isSi
                                ? 'දැනට තොගය: ${it.currentStock.toStringAsFixed(1)} ${it.unit}  •  දිනකට විකිණේ: ${it.dailyVelocity.toStringAsFixed(1)} ${it.unit}${it.supplierName != null ? "  •  ${it.supplierName}" : ""}'
                                : 'Stock: ${it.currentStock.toStringAsFixed(1)} ${it.unit} • Velocity: ${it.dailyVelocity.toStringAsFixed(1)}/day',
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 11.5,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isSi
                            ? 'Order: ${it.recommendedOrderQty.toStringAsFixed(0)} ${it.unit}'
                            : 'Order ${it.recommendedOrderQty.toStringAsFixed(0)} ${it.unit}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildExpiryTab(
    List<ExpiryClearanceAdvice> advices,
    bool isDark,
    bool isSi,
  ) {
    if (advices.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.verified_rounded, size: 52, color: AppTheme.primaryGreen),
            const SizedBox(height: 12),
            Text(
              isSi
                  ? 'ඉදිරි දින 14 ඇතුළත Expire වී පාඩු වීමට ඉඩ ඇති තොග කිසිවක් නැත!'
                  : 'No expiring stock is at risk of going unsold in the next 14 days!',
              style: GoogleFonts.notoSansSinhala(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: advices.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final a = advices[idx];
        final applied = _appliedExpiryIds.contains(a.productId);
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.orange.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.displayName,
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isSi
                          ? 'තව දින ${a.daysUntilExpiry} කින් Expire වේ (${DateFormat('yyyy-MM-dd').format(a.expiryDate)}) • නොවිකිණී ඉතිරි විය හැකි තොගය: ${a.stockAtRisk.toStringAsFixed(1)} ${a.unit} (පාඩු අවදානම: Rs. ${NumberFormat('#,##0').format(a.potentialLossRs)})'
                          : 'Expires in ${a.daysUntilExpiry}d • ${a.stockAtRisk.toStringAsFixed(1)} ${a.unit} at risk (Est. loss Rs. ${NumberFormat('#,##0').format(a.potentialLossRs)})',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 12,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: applied ? null : () => _applySmartExpiryDiscount(a),
                style: ElevatedButton.styleFrom(
                  backgroundColor: applied ? Colors.grey : Colors.orange.shade700,
                  foregroundColor: Colors.white,
                ),
                icon: Icon(
                  applied ? Icons.check_rounded : Icons.local_offer_rounded,
                  size: 16,
                ),
                label: Text(
                  applied
                      ? (isSi ? 'වට්ටම දැම්මා ✓' : 'Applied ✓')
                      : (isSi
                          ? '${a.suggestedDiscountPercent}% වට්ටමක් දාන්න'
                          : 'Apply ${a.suggestedDiscountPercent}% Off'),
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
