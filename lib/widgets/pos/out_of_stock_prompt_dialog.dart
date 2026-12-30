import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';

enum OutOfStockPromptAction {
  cancel,
  restock,
  allowOnce,
  enableAndProceed,
}

/// Friendly, explanatory dialog shown when a user tries to add or bill an
/// out-of-stock or insufficient-stock product while strict stock check is ON.
///
/// Clearly asks the user whether going negative (-) in inventory is OK for
/// this bill (`allowOnce`), or lets the owner enable it permanently (`enableAndProceed`).
class OutOfStockPromptDialog extends StatelessWidget {
  final String productName;
  final double currentStock;
  final double? requestedQty;
  final String unit;
  final bool isSi;
  final bool canEnableSetting;
  final bool isCheckoutContext;
  final bool showRestockOption;
  final List<String>? affectedItemsSummary;

  const OutOfStockPromptDialog({
    super.key,
    required this.productName,
    required this.currentStock,
    this.requestedQty,
    required this.unit,
    required this.isSi,
    this.canEnableSetting = true,
    this.isCheckoutContext = false,
    this.showRestockOption = false,
    this.affectedItemsSummary,
  });

  static Future<OutOfStockPromptAction> show(
    BuildContext context, {
    required String productName,
    required double currentStock,
    double? requestedQty,
    String unit = 'pcs',
    required bool isSi,
    bool canEnableSetting = true,
    bool isCheckoutContext = false,
    bool showRestockOption = false,
    List<String>? affectedItemsSummary,
  }) async {
    final result = await showDialog<OutOfStockPromptAction>(
      context: context,
      barrierDismissible: true,
      builder: (_) => OutOfStockPromptDialog(
        productName: productName,
        currentStock: currentStock,
        requestedQty: requestedQty,
        unit: unit,
        isSi: isSi,
        canEnableSetting: canEnableSetting,
        isCheckoutContext: isCheckoutContext,
        showRestockOption: showRestockOption,
        affectedItemsSummary: affectedItemsSummary,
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
    final projected = currentStock - (requestedQty ?? 1.0);
    final projectedLabel = '${_fmtStock(projected)} $unit';
    final actionVerbSi = isCheckoutContext ? 'බිල් කළොත්' : 'බිලට දැම්මොත්';
    final actionVerbEn = isCheckoutContext ? 'complete this bill' : 'add this item';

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
                  isSi ? 'Inventory එක Minus (-) වේ!' : 'Inventory Will Go Negative (-)',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$productName • $stockLabel ➔ $projectedLabel',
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
                  ? '"$productName" $actionVerbSi Inventory එක minus ($projectedLabel) වෙනවා. මේ භාණ්ඩය බිල් කරාට අවුලක් නැද්ද?'
                  : 'If you $actionVerbEn, "$productName" will go into negative inventory ($projectedLabel). Is it okay to proceed?',
              style: GoogleFonts.notoSansSinhala(
                fontSize: 13.2,
                fontWeight: FontWeight.w600,
                height: 1.48,
                color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
              ),
            ),
            if (affectedItemsSummary != null && affectedItemsSummary!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: affectedItemsSummary!
                      .take(5)
                      .map((line) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              '• $line',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.orange.shade300,
                              ),
                            ),
                          ))
                      .toList(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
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
                  _bullet(
                    isDark,
                    Icons.trending_down_rounded,
                    Colors.amber,
                    isSi
                        ? 'Stock එක minus ($projectedLabel) ලෙස සටහන් වී බිල සම්පූර්ණ වේ.'
                        : 'Stock is recorded as negative ($projectedLabel) and the bill completes.',
                  ),
                  const SizedBox(height: 6),
                  _bullet(
                    isDark,
                    Icons.sync_rounded,
                    Colors.lightBlueAccent,
                    isSi
                        ? 'ඊළඟට Stock / GRN දැමූ විට හරි ගණන auto නිවැරදි වේ.'
                        : 'Next restock / GRN automatically reconciles the exact stock.',
                  ),
                ],
              ),
            ),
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
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.add_box_outlined, size: 16),
            label: Text(
              isSi ? '+ Stock දාන්න' : '+ Add Stock',
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.2),
            ),
          ),
        if (canEnableSetting)
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(OutOfStockPromptAction.enableAndProceed),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primaryGreen,
              side: BorderSide(color: AppTheme.primaryGreen.withValues(alpha: 0.6)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.all_inclusive_rounded, size: 16),
            label: Text(
              isSi ? 'හැමවිටම ඉඩ දෙන්න' : 'Always Allow',
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.2),
            ),
          ),
        ElevatedButton.icon(
          onPressed: () => Navigator.of(context).pop(OutOfStockPromptAction.allowOnce),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: Text(
            isSi
                ? (isCheckoutContext ? 'ඔව්, බිල දාන්න' : 'ඔව්, අවුලක් නෑ (දාන්න)')
                : (isCheckoutContext ? 'Yes, Complete Bill' : 'Yes, Add Item'),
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
