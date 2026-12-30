import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';

/// Shared dialog shown whenever a user increases a product's or batch/lot's
/// stock quantity in Inventory, asking whether it is a New Restock (`purchase`)
/// or a Count Correction (`adjustment`).
///
/// Returns:
/// - `'purchase'` for New Stock Added
/// - `'adjustment'` for Count Correction
/// - `null` if cancelled
class StockIncreaseReasonDialog {
  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  static Future<String?> show(
    BuildContext context, {
    required String titleItem,
    required double oldStock,
    required double newStock,
    required bool isSi,
    bool isBatch = false,
    bool isBulk = false,
    int? bulkCount,
  }) async {
    final diff = newStock - oldStock;
    final diffStr = _fmt(diff);
    final oldStr = _fmt(oldStock);
    final newStr = _fmt(newStock);

    final heading = isBulk
        ? (isSi
            ? 'තොග වැඩි කිරීම — කුමන ආකාරයේ වෙනසක්ද?'
            : 'Bulk Stock Increase — New Restock or Correction?')
        : isBatch
            ? (isSi
                ? 'Batch තොගය වැඩි වීම — කුමන ආකාරයේ වෙනසක්ද?'
                : 'Batch Stock Increased — New Restock or Correction?')
            : (isSi
                ? 'තොගය වැඩි වීම — කුමන ආකාරයේ වෙනසක්ද?'
                : 'Stock Increased — New Restock or Correction?');

    final subtitle = isBulk
        ? (isSi
            ? 'තෝරාගත් භාණ්ඩ ${bulkCount ?? 0} සඳහා අලුතින් තොග (Stock) එකතු කරනවාද, නැත්නම් කලින් වැරදි ගණන් නිවැරදි කරනවාද?'
            : 'Are you adding newly received stock for the ${bulkCount ?? 0} selected products, or correcting earlier stock count mistakes?')
        : (isSi
            ? 'ඔබ අලුතින් තොග (Stock) එකතු කරනවාද, නැත්නම් කලින් වැරදි ගණනක් නිවැරදි කරනවාද?'
            : 'Are you adding newly received stock, or correcting an earlier stock count mistake?');

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              isBatch ? Icons.layers_rounded : Icons.inventory_2_rounded,
              color: AppTheme.primaryGreen,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                heading,
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 15.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                titleItem,
                style: GoogleFonts.notoSansSinhala(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              if (!isBulk) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$oldStr  ➔  $newStr  (+$diffStr)',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                subtitle,
                style: GoogleFonts.notoSansSinhala(fontSize: 13, height: 1.45),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(
              isSi ? 'අවලංගු කරන්න' : 'Cancel',
              style: GoogleFonts.notoSansSinhala(),
            ),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_note_rounded, size: 17),
            label: Text(
              isSi ? 'ගණන් නිවැරදි කිරීමක්' : 'Count Correction',
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w600),
            ),
            onPressed: () => Navigator.pop(ctx, 'adjustment'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.add_box_rounded, size: 17),
            label: Text(
              isSi ? 'අලුතින් තොග එකතු කිරීමක්' : 'New Stock Added',
              style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, 'purchase'),
          ),
        ],
      ),
    );
  }
}
