import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';

enum OutOfStockPromptAction {
  cancel,
  restock,
  enableAndProceed,
}

/// Friendly, explanatory dialog shown when a user tries to add or bill an
/// out-of-stock physical product while strict stock protection is enabled.
///
/// Clearly explains:
/// - Why the item cannot be added/billed right now (stock is 0 / insufficient)
/// - Exactly what happens if the shop enables selling out-of-stock items
///   (negative stock tracking, auto-correction on GRN/restock, accurate sales history)
class OutOfStockPromptDialog extends StatelessWidget {
  final String productName;
  final double currentStock;
  final String unit;
  final bool isSi;
  final bool canEnableSetting;
  final bool isCheckoutContext;
  final bool showRestockOption;

  const OutOfStockPromptDialog({
    super.key,
    required this.productName,
    required this.currentStock,
    required this.unit,
    required this.isSi,
    this.canEnableSetting = true,
    this.isCheckoutContext = false,
    this.showRestockOption = false,
  });

  static Future<OutOfStockPromptAction> show(
    BuildContext context, {
    required String productName,
    required double currentStock,
    String unit = 'pcs',
    required bool isSi,
    bool canEnableSetting = true,
    bool isCheckoutContext = false,
    bool showRestockOption = false,
  }) async {
    final result = await showDialog<OutOfStockPromptAction>(
      context: context,
      barrierDismissible: true,
      builder: (_) => OutOfStockPromptDialog(
        productName: productName,
        currentStock: currentStock,
        unit: unit,
        isSi: isSi,
        canEnableSetting: canEnableSetting,
        isCheckoutContext: isCheckoutContext,
        showRestockOption: showRestockOption,
      ),
    );
    return result ?? OutOfStockPromptAction.cancel;
  }

  String _fmtStock(double val) =>
      val == val.roundToDouble() ? val.toStringAsFixed(0) : val.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final stockLabel = '${_fmtStock(currentStock)} $unit';
    final actionVerbSi = isCheckoutContext ? 'බිල සම්පූර්ණ කරන්න' : 'Cart එකට දාන්න';
    final actionVerbEn = isCheckoutContext ? 'complete this bill' : 'add to cart';

    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.inventory_2_outlined, color: Colors.amber, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSi ? 'Stock නැති භාණ්ඩයක්!' : 'Out of Stock Item',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$productName • ${isSi ? "දැනට Stock" : "Available"}: $stockLabel',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.orange.shade400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSi
                  ? 'දැනට Strict Stock Check ON නිසා "$productName" $actionVerbSi බැහැ. '
                      'හැබැයි සීනි, හාල් වගේ භාණ්ඩ Stock 0 වුණත් විකුණන්න ඔබ කැමති නම් "Allow Negative Stock" ON කරන්න පුළුවන්.'
                  : 'Strict stock protection is currently ON, so "$productName" cannot $actionVerbEn with $stockLabel available. '
                      'If you sell loose items like sugar or rice, you can allow selling when out of stock.',
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12.8,
                height: 1.48,
                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isSi
                        ? 'මෙය ON කළොත් මේ Product එකට වෙන දේ:'
                        : 'What happens if you enable this:',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _bullet(
                    isDark,
                    Icons.check_circle_outline_rounded,
                    AppTheme.primaryGreen,
                    isSi
                        ? 'බිල නවතින්නේ නැතුව එවෙලෙම complete වෙනවා.'
                        : 'Sales complete immediately without stopping the queue.',
                  ),
                  const SizedBox(height: 6),
                  _bullet(
                    isDark,
                    Icons.trending_down_rounded,
                    Colors.amber,
                    isSi
                        ? 'Stock එක negative (උදා: -1 $unit) විදියට සටහන් වෙනවා.'
                        : 'Stock is recorded as negative (e.g., -1 $unit) until restocked.',
                  ),
                  const SizedBox(height: 6),
                  _bullet(
                    isDark,
                    Icons.sync_rounded,
                    Colors.lightBlueAccent,
                    isSi
                        ? 'ඊළඟට GRN / Stock දාද්දී හරි ගණන auto හැදෙනවා (උදා: -1 + 50 = 49 $unit).'
                        : 'Next restock / GRN automatically reconciles it (e.g., -1 + 50 = 49 $unit).',
                  ),
                  const SizedBox(height: 6),
                  _bullet(
                    isDark,
                    Icons.analytics_outlined,
                    Colors.purpleAccent,
                    isSi
                        ? 'Sales, ලාභය සහ වාර්තා සියල්ල නිවැරදිව තියෙනවා.'
                        : 'Sales totals, profit, and reports stay completely accurate.',
                  ),
                ],
              ),
            ),
            if (!canEnableSetting) ...[
              const SizedBox(height: 12),
              Text(
                isSi
                    ? '• මේ Setting එක ON කරන්න පුළුවන් Shop Owner ට පමණයි (Settings → Tax / VAT & Inventory).'
                    : '• Only the Shop Owner can enable this in Settings → Tax / VAT & Inventory.',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 11.8,
                  color: Colors.orange.shade400,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(OutOfStockPromptAction.cancel),
          child: Text(
            isSi ? 'අවලංගු කරන්න' : 'Cancel',
            style: GoogleFonts.notoSansSinhala(
              color: isDark ? Colors.white70 : const Color(0xFF475569),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (showRestockOption)
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(OutOfStockPromptAction.restock),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.amber,
              side: BorderSide(color: Colors.amber.withValues(alpha: 0.6)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.add_box_outlined, size: 16),
            label: Text(
              isSi ? '+ Stock දාන්න' : '+ Add Stock',
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.4),
            ),
          ),
        if (canEnableSetting)
          ElevatedButton.icon(
            onPressed: () => Navigator.of(context).pop(OutOfStockPromptAction.enableAndProceed),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(
              isSi
                  ? (isCheckoutContext ? 'ON කරලා බිල දාන්න' : 'ON කරලා Cart එකට දාන්න')
                  : (isCheckoutContext ? 'Enable & Complete Sale' : 'Enable & Add to Cart'),
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.8),
            ),
          ),
      ],
    );
  }

  Widget _bullet(bool isDark, IconData icon, Color color, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.notoSansSinhala(
              fontSize: 12.1,
              height: 1.38,
              color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155),
            ),
          ),
        ),
      ],
    );
  }
}
