import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// Bulk Price Update Dialog by Category (Percentage or Fixed Rs. increase/decrease).
/// Shows a live before → after preview before applying changes transactionally.
class BulkPriceUpdateDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const BulkPriceUpdateDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BulkPriceUpdateDialog(products: products),
    );
  }

  @override
  ConsumerState<BulkPriceUpdateDialog> createState() =>
      _BulkPriceUpdateDialogState();
}

class _BulkPriceUpdateDialogState extends ConsumerState<BulkPriceUpdateDialog> {
  String _selectedCategory = '__ALL__';
  String _priceTarget = 'selling'; // 'selling' | 'wholesale' | 'cost'
  String _mode = 'percent'; // 'percent' | 'fixed'
  bool _isIncrease = true;
  final _valueCtrl = TextEditingController(text: '5');
  bool _isApplying = false;

  @override
  void dispose() {
    _valueCtrl.dispose();
    super.dispose();
  }

  double get _deltaValue =>
      double.tryParse(_valueCtrl.text.replaceAll(',', '').trim()) ?? 0.0;

  List<Product> _getTargetedProducts() {
    return widget.products.where((p) {
      if (p.deleted || p.id == null) return false;
      if (_selectedCategory == '__ALL__') return true;
      return (p.category ?? '').trim() == _selectedCategory;
    }).toList();
  }

  double _currentPriceOf(Product p) {
    switch (_priceTarget) {
      case 'wholesale':
        return p.wholesalePrice ?? p.price;
      case 'cost':
        return p.costPrice ?? 0.0;
      default:
        return p.price;
    }
  }

  double _computeNewPrice(double base) {
    if (_deltaValue <= 0) return base;
    final sign = _isIncrease ? 1.0 : -1.0;
    final next = _mode == 'percent'
        ? base * (1.0 + (sign * _deltaValue / 100.0))
        : base + (sign * _deltaValue);
    return next.clamp(0.0, double.infinity).roundToDouble();
  }

  Future<void> _applyBulkUpdate() async {
    final targets = _getTargetedProducts();
    if (targets.isEmpty || _deltaValue <= 0) return;

    setState(() => _isApplying = true);
    try {
      final db = await DatabaseService.instance.database;
      final nowIso = DateTime.now().toIso8601String();
      final col = _priceTarget == 'wholesale'
          ? 'wholesale_price'
          : (_priceTarget == 'cost' ? 'cost_price' : 'price');

      await db.transaction((txn) async {
        for (final p in targets) {
          final oldVal = _currentPriceOf(p);
          if (_priceTarget == 'cost' && oldVal <= 0) continue;
          final newVal = _computeNewPrice(oldVal);
          await txn.update(
            'products',
            {
              col: newVal,
              'updated_at': nowIso,
              'synced': 0,
            },
            where: 'id = ?',
            whereArgs: [p.id],
          );
        }
      });

      ref.invalidate(productsProvider);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated $_priceTarget price for ${targets.length} product(s).'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk update failed: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isApplying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);

    final categories = <String>{};
    for (final p in widget.products) {
      if (!p.deleted && p.category != null && p.category!.trim().isNotEmpty) {
        categories.add(p.category!.trim());
      }
    }
    final sortedCategories = categories.toList()..sort();
    final targets = _getTargetedProducts();

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 680,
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
                      color: AppTheme.primaryGreen.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.price_change_rounded, color: AppTheme.primaryGreen, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'එකපාර මිල වෙනස් කිරීම (Bulk Price Update)'
                              : 'Bulk Price Update by Category',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'කාණ්ඩයක් තෝරා % හෝ Rs. ගාණෙන් එක click එකෙන් මිල වැඩි/අඩු කරන්න'
                              : 'Adjust prices across an entire category by % or fixed Rs. with live preview',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 11.5,
                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _isApplying ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedCategory,
                      decoration: InputDecoration(
                        labelText: l10n.isSi ? 'කාණ්ඩය (Category)' : 'Category',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: '__ALL__',
                          child: Text(l10n.isSi ? 'සියලුම භාණ්ඩ (All)' : 'All Products'),
                        ),
                        ...sortedCategories.map((c) => DropdownMenuItem(value: c, child: Text(c))),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedCategory = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _priceTarget,
                      decoration: InputDecoration(
                        labelText: l10n.isSi ? 'වෙනස් කරන මිල' : 'Target Price',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: [
                        DropdownMenuItem(value: 'selling', child: Text(l10n.isSi ? 'විකුණුම් මිල (Selling)' : 'Selling Price')),
                        DropdownMenuItem(value: 'wholesale', child: Text(l10n.isSi ? 'තොග මිල (Wholesale)' : 'Wholesale Price')),
                        DropdownMenuItem(value: 'cost', child: Text(l10n.isSi ? 'ගැනුම් මිල (Cost)' : 'Cost Price')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _priceTarget = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'වැඩි කරන්න (+)' : 'Increase (+)'),
                    selected: _isIncrease,
                    selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _isIncrease = true),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'අඩු කරන්න (-)' : 'Decrease (-)'),
                    selected: !_isIncrease,
                    selectedColor: Colors.redAccent.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _isIncrease = false),
                  ),
                  const SizedBox(width: 12),
                  ChoiceChip(
                    label: const Text('%'),
                    selected: _mode == 'percent',
                    onSelected: (_) => setState(() => _mode = 'percent'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Rs.'),
                    selected: _mode == 'fixed',
                    onSelected: (_) => setState(() => _mode = 'fixed'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _valueCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: _mode == 'percent' ? 'Percentage (%)' : 'Amount (Rs.)',
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                l10n.isSi
                    ? 'පෙරදසුන — වෙනස් වන භාණ්ඩ (${targets.length}):'
                    : 'Live Preview — Affected Products (${targets.length}):',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.separated(
                  itemCount: targets.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 5),
                  itemBuilder: (_, idx) {
                    final p = targets[idx];
                    final oldP = _currentPriceOf(p);
                    final newP = _computeNewPrice(oldP);
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.name,
                              style: GoogleFonts.notoSansSinhala(fontSize: 13, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            Formatters.currency(oldP),
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black45,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(Icons.arrow_forward_rounded, size: 14, color: Colors.grey),
                          ),
                          Text(
                            Formatters.currency(newP),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: _isIncrease ? AppTheme.primaryGreen : Colors.orange,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Spacer(),
                  TextButton(
                    onPressed: _isApplying ? null : () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: (_isApplying || targets.isEmpty || _deltaValue <= 0)
                        ? null
                        : _applyBulkUpdate,
                    icon: _isApplying
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_circle_rounded, size: 17),
                    label: Text(
                      l10n.isSi
                          ? 'භාණ්ඩ ${targets.length} ක මිල යාවත්කාලීන කරන්න'
                          : 'Apply to ${targets.length} Products',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
