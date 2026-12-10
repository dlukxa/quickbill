import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/database_service.dart';
import '../../services/sinhala_search_service.dart';
import '../../utils/pos_l10n.dart';

/// Item Stock Card / Movement Ledger Dialog.
/// Shows every stock movement (Sale, GRN/Purchase, Return, Audit, Wastage, Adjustment)
/// for any selected product so shopkeepers can trace exact stock changes.
class ItemStockLedgerDialog extends ConsumerStatefulWidget {
  final List<Product> products;
  final Product? initialProduct;

  const ItemStockLedgerDialog({
    super.key,
    required this.products,
    this.initialProduct,
  });

  static Future<void> show(
    BuildContext context,
    List<Product> products, {
    Product? initialProduct,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => ItemStockLedgerDialog(
        products: products,
        initialProduct: initialProduct,
      ),
    );
  }

  @override
  ConsumerState<ItemStockLedgerDialog> createState() =>
      _ItemStockLedgerDialogState();
}

class _ItemStockLedgerDialogState extends ConsumerState<ItemStockLedgerDialog> {
  final _searchCtrl = TextEditingController();
  Product? _selectedProduct;
  bool _isLoading = false;
  List<Map<String, dynamic>> _movements = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialProduct != null) {
      _selectProduct(widget.initialProduct!);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectProduct(Product p) async {
    if (p.id == null) return;
    setState(() {
      _selectedProduct = p;
      _isLoading = true;
    });
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    final rows = await db.query(
      'stock_history',
      where: 'branch_id = ? AND product_id = ?',
      whereArgs: [branchId, p.id],
      orderBy: 'created_at DESC',
      limit: 100,
    );
    if (!mounted) return;
    setState(() {
      _movements = rows;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final dateFmt = DateFormat('yyyy-MM-dd HH:mm');
    final activeProducts = widget.products
        .where((p) => !p.deleted && p.type == 'product' && p.id != null)
        .toList();
    final filtered = _searchCtrl.text.trim().isEmpty
        ? activeProducts.take(40).toList()
        : SinhalaSearchService.filterAndRank(activeProducts, _searchCtrl.text.trim())
            .take(40)
            .toList();

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 740,
        height: 590,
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
                      color: AppTheme.primaryBlue.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.history_rounded, color: AppTheme.primaryBlue, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'භාණ්ඩ තොග ඉතිහාසය (Item Stock Card / Ledger)'
                              : 'Item Stock Card / Movement Ledger',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'විකුණුම්, GRN, Return, Audit සහ Wastage සියල්ල දිනය හා වේලාව එක්ක බලන්න'
                              : 'Trace every sale, purchase, return, audit, and wastage movement for an item',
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
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_selectedProduct == null) ...[
                TextField(
                  controller: _searchCtrl,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: l10n.isSi ? 'තොග ඉතිහාසය බලන්න භාණ්ඩය සොයන්න...' : 'Search product to inspect stock ledger...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 5),
                    itemBuilder: (_, idx) {
                      final p = filtered[idx];
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        tileColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        title: Text(p.name, style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 13)),
                        subtitle: Text('${p.baseBarcode ?? 'No Barcode'} • Current Stock: ${p.formattedStock}', style: const TextStyle(fontSize: 11.5)),
                        trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                        onTap: () => _selectProduct(p),
                      );
                    },
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_selectedProduct!.name}  •  ${l10n.isSi ? 'වත්මන් තොගය' : 'Current Stock'}: ${_selectedProduct!.formattedStock}',
                          style: GoogleFonts.notoSansSinhala(fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selectedProduct = null),
                        child: Text(l10n.isSi ? 'වෙන භාණ්ඩයක්' : 'Change Item'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _movements.isEmpty
                          ? Center(
                              child: Text(
                                l10n.isSi ? 'මෙම භාණ්ඩයට තොග වෙනස්කම් සටහන් නැත.' : 'No stock movement history recorded yet.',
                                style: TextStyle(color: isDark ? Colors.white54 : Colors.black45),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _movements.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (_, idx) {
                                final m = _movements[idx];
                                final qty = (m['quantity_change'] as num?)?.toDouble() ?? 0.0;
                                final type = (m['type'] ?? 'adjustment').toString().toUpperCase();
                                final notes = (m['notes'] ?? '').toString();
                                final dt = DateTime.tryParse((m['created_at'] ?? '').toString());
                                final isPlus = qty >= 0;
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: (isPlus ? AppTheme.primaryGreen : Colors.redAccent)
                                              .withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          type,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: isPlus ? AppTheme.primaryGreen : Colors.redAccent,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              notes.isNotEmpty ? notes : type,
                                              style: GoogleFonts.notoSansSinhala(fontSize: 12.5, fontWeight: FontWeight.w600),
                                            ),
                                            if (dt != null)
                                              Text(
                                                dateFmt.format(dt),
                                                style: TextStyle(fontSize: 11, color: isDark ? Colors.white54 : Colors.black54),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        '${isPlus ? '+' : ''}${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 2)} ${_selectedProduct!.unit}',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                          color: isPlus ? AppTheme.primaryGreen : Colors.redAccent,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
