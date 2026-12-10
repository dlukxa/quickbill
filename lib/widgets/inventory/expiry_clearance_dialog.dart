import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../models/product_batch.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

class _ExpiringEntry {
  final Product product;
  final ProductBatch? batch;
  final DateTime expiryDate;
  final double stock;
  final double currentPrice;
  final int daysLeft;

  const _ExpiringEntry({
    required this.product,
    this.batch,
    required this.expiryDate,
    required this.stock,
    required this.currentPrice,
    required this.daysLeft,
  });
}

/// Expiry Watchlist & 1-Click Clearance Discount Dialog.
/// Lists products & batches expiring within 7d / 30d (or already expired) and lets
/// the shop owner apply an instant clearance markdown (-15%, -25%, -50%) in one click.
class ExpiryClearanceDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const ExpiryClearanceDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      builder: (_) => ExpiryClearanceDialog(products: products),
    );
  }

  @override
  ConsumerState<ExpiryClearanceDialog> createState() => _ExpiryClearanceDialogState();
}

class _ExpiryClearanceDialogState extends ConsumerState<ExpiryClearanceDialog> {
  int _windowDays = 30; // 7, 30, or -1 (expired only)
  final Map<String, double> _appliedNewPrices = {};

  List<_ExpiringEntry> _collectEntries() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final entries = <_ExpiringEntry>[];

    for (final p in widget.products) {
      if (p.deleted || p.type != 'product') continue;
      if (p.trackBatches && p.batches != null && p.batches!.isNotEmpty) {
        for (final b in p.batches!) {
          if (b.stock <= 0 || b.expiryDate == null) continue;
          final exp = DateTime(b.expiryDate!.year, b.expiryDate!.month, b.expiryDate!.day);
          final days = exp.difference(today).inDays;
          if (_matchesWindow(days)) {
            entries.add(_ExpiringEntry(
              product: p,
              batch: b,
              expiryDate: exp,
              stock: b.stock,
              currentPrice: b.sellingPrice ?? p.price,
              daysLeft: days,
            ));
          }
        }
      } else if (p.expiryDate != null && p.calculatedStock > 0) {
        final exp = DateTime(p.expiryDate!.year, p.expiryDate!.month, p.expiryDate!.day);
        final days = exp.difference(today).inDays;
        if (_matchesWindow(days)) {
          entries.add(_ExpiringEntry(
            product: p,
            expiryDate: exp,
            stock: p.calculatedStock,
            currentPrice: p.price,
            daysLeft: days,
          ));
        }
      }
    }

    entries.sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
    return entries;
  }

  bool _matchesWindow(int daysLeft) {
    if (_windowDays == -1) return daysLeft < 0;
    return daysLeft >= 0 && daysLeft <= _windowDays;
  }

  String _entryKey(_ExpiringEntry e) => '${e.product.id}_${e.batch?.id ?? 0}';

  Future<void> _applyClearanceDiscount(_ExpiringEntry entry, int percentOff) async {
    final basePrice = _appliedNewPrices[_entryKey(entry)] ?? entry.currentPrice;
    final discounted = ((basePrice * (100 - percentOff) / 100.0)).roundToDouble();
    if (discounted <= 0) return;

    try {
      if (entry.batch != null && entry.batch!.id != null) {
        final db = await DatabaseService.instance.database;
        await db.update(
          'product_batches',
          {
            'selling_price': discounted,
            'updated_at': DateTime.now().toIso8601String(),
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [entry.batch!.id],
        );
        ref.invalidate(productsProvider);
      } else {
        final updated = entry.product.copyWith(price: discounted);
        await ref.read(productActionsProvider).updateProduct(updated);
      }

      if (mounted) {
        setState(() => _appliedNewPrices[_entryKey(entry)] = discounted);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Clearance -$percentOff% applied: ${entry.product.name} → ${Formatters.currency(discounted)}',
            ),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating price: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final entries = _collectEntries();
    final dateFmt = DateFormat('yyyy-MM-dd');

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 780,
        height: 580,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.event_busy_rounded, color: Colors.orange, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'කල් ඉකුත් වෙන්න ළඟ භාණ්ඩ සහ Clearance වට්ටම්'
                              : 'Expiry Watchlist & 1-Click Clearance Discount',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'පාඩු නොවී ඉක්මනින් විකුණගන්න එක click එකෙන් Clearance මිල අඩු කරන්න'
                              : 'Mark down near-expiry stock in 1 click to recover capital before expiry',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'තව දින 7 ඇතුළත' : 'Next 7 Days'),
                    selected: _windowDays == 7,
                    selectedColor: Colors.deepOrange.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _windowDays = 7),
                  ),
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'තව දින 30 ඇතුළත' : 'Next 30 Days'),
                    selected: _windowDays == 30,
                    selectedColor: Colors.amber.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _windowDays = 30),
                  ),
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'කල් ඉකුත් වූ (Expired)' : 'Already Expired'),
                    selected: _windowDays == -1,
                    selectedColor: Colors.redAccent.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _windowDays = -1),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.verified_rounded, size: 48, color: AppTheme.primaryGreen),
                            const SizedBox(height: 10),
                            Text(
                              l10n.isSi
                                  ? 'මෙම කාල සීමාව තුළ කල් ඉකුත් වන භාණ්ඩ කිසිවක් නැත!'
                                  : 'No expiring items found in this window!',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : const Color(0xFF475569),
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          final livePrice = _appliedNewPrices[_entryKey(e)] ?? e.currentPrice;
                          final isExpired = e.daysLeft < 0;
                          final badgeColor = isExpired
                              ? Colors.redAccent
                              : (e.daysLeft <= 7 ? Colors.deepOrange : Colors.amber.shade700);
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.product.name,
                                        style: GoogleFonts.notoSansSinhala(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        children: [
                                          if (e.batch != null)
                                            Text(
                                              'Batch: ${e.batch!.batchNumber}',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: isDark ? Colors.white60 : const Color(0xFF475569),
                                              ),
                                            ),
                                          Text(
                                            'Stock: ${e.stock.toStringAsFixed(e.stock == e.stock.roundToDouble() ? 0 : 2)} ${e.product.unit}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: isDark ? Colors.white70 : const Color(0xFF334155),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: badgeColor.withValues(alpha: 0.16),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              isExpired
                                                  ? 'EXPIRED ${dateFmt.format(e.expiryDate)}'
                                                  : '${e.daysLeft}d left (${dateFmt.format(e.expiryDate)})',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: badgeColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      Formatters.currency(livePrice),
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryGreen,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    if (!isExpired)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [15, 25, 50].map((pct) {
                                          return Padding(
                                            padding: const EdgeInsets.only(left: 5),
                                            child: OutlinedButton(
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                side: BorderSide(color: Colors.orange.withValues(alpha: 0.6)),
                                                foregroundColor: Colors.orange,
                                              ),
                                              onPressed: () => _applyClearanceDiscount(e, pct),
                                              child: Text(
                                                '-$pct%',
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
