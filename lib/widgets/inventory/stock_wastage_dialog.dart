import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../services/sinhala_search_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../sinhala_input_field.dart';

/// Damaged / Spoiled / Wastage Stock Write-Off Dialog.
/// Deducts damaged stock, logs `stock_history` (`type = 'wastage'`), and shows
/// the 30-day wastage loss summary.
class StockWastageDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const StockWastageDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      builder: (_) => StockWastageDialog(products: products),
    );
  }

  @override
  ConsumerState<StockWastageDialog> createState() => _StockWastageDialogState();
}

class _StockWastageDialogState extends ConsumerState<StockWastageDialog> {
  final _searchCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '1');
  final _reasonCtrl = TextEditingController();

  Product? _selectedProduct;
  bool _isSubmitting = false;
  bool _isLoadingHistory = true;
  List<Map<String, dynamic>> _recentWastage = [];
  double _total30dLoss = 0.0;

  @override
  void initState() {
    super.initState();
    _loadRecentWastage();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _qtyCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRecentWastage() async {
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    final cutoff = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT sh.id, sh.quantity_change, sh.notes, sh.created_at,
             p.name AS product_name, p.unit, p.cost_price, p.price
      FROM stock_history sh
      INNER JOIN products p ON p.id = sh.product_id
      WHERE sh.branch_id = ? AND sh.type = 'wastage' AND sh.created_at >= ?
      ORDER BY sh.created_at DESC
      LIMIT 30
    ''', [branchId, cutoff]);

    double loss = 0.0;
    for (final r in rows) {
      final qty = ((r['quantity_change'] as num?)?.toDouble() ?? 0.0).abs();
      final unitCost = (r['cost_price'] as num?)?.toDouble() ??
          (r['price'] as num?)?.toDouble() ??
          0.0;
      loss += qty * unitCost;
    }

    if (!mounted) return;
    setState(() {
      _recentWastage = rows;
      _total30dLoss = loss;
      _isLoadingHistory = false;
    });
  }

  Future<void> _recordWastage() async {
    final product = _selectedProduct;
    final qty = double.tryParse(_qtyCtrl.text.trim()) ?? 0.0;
    if (product == null || product.id == null || qty <= 0) return;

    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final reason = _reasonCtrl.text.trim().isEmpty
        ? (isSi ? 'හානි වූ / නාස්ති වූ තොගය' : 'Damaged / Wastage')
        : _reasonCtrl.text.trim();

    setState(() => _isSubmitting = true);
    try {
      final db = await DatabaseService.instance.database;
      final branchId = ref.read(currentBranchIdProvider);
      final employeeId = ref.read(currentEmployeeProvider).value?.id;
      final nowIso = DateTime.now().toIso8601String();
      final newStock = (product.calculatedStock - qty).clamp(0.0, double.infinity);

      await db.transaction((txn) async {
        await txn.update(
          'products',
          {
            'stock': newStock,
            'updated_at': nowIso,
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [product.id],
        );
        await txn.insert('stock_history', {
          'branch_id': branchId,
          'product_id': product.id,
          'quantity_change': -qty,
          'type': 'wastage',
          'employee_id': employeeId,
          'notes': reason,
          'created_at': nowIso,
        });
      });

      ref.invalidate(productsProvider);
      _qtyCtrl.text = '1';
      _reasonCtrl.clear();
      setState(() => _selectedProduct = null);
      await _loadRecentWastage();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Wastage recorded: ${product.name} (-$qty ${product.unit})'),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final dateFmt = DateFormat('MM-dd HH:mm');
    final activeProducts = widget.products
        .where((p) => !p.deleted && p.type == 'product' && p.id != null && p.calculatedStock > 0)
        .toList();
    final filtered = _searchCtrl.text.trim().isEmpty
        ? activeProducts.take(25).toList()
        : SinhalaSearchService.filterAndRank(activeProducts, _searchCtrl.text.trim())
            .take(25)
            .toList();

    final quickReasons = l10n.isSi
        ? ['බිඳුණා / හානි වුණා', 'නරක් වුණා', 'කල් ඉකුත් වුණා', 'පැකට් ඉරුණා']
        : ['Broken / Damaged', 'Spoiled', 'Expired', 'Torn Pack'];

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 700,
        height: 610,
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
                      color: Colors.redAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.broken_image_outlined, color: Colors.redAccent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'හානි වූ / නාස්ති වූ බඩු සටහන් කිරීම (Wastage)'
                              : 'Damaged / Wastage Stock Write-Off',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'බිඳුණු/නරක් වූ බඩු තොගයෙන් අඩු කර පාඩුව වෙනම සටහන් කරන්න'
                              : 'Deduct broken/spoiled stock and track total monthly wastage loss',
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
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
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
                    hintText: l10n.isSi ? 'භාණ්ඩය සොයන්න...' : 'Search product by name or barcode...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 160,
                  child: ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (_, idx) {
                      final p = filtered[idx];
                      return ListTile(
                        dense: true,
                        title: Text(p.name, style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 13)),
                        subtitle: Text('Stock: ${p.formattedStock} • Cost: ${Formatters.currency(p.costPrice ?? p.price)}', style: const TextStyle(fontSize: 11.5)),
                        trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                        onTap: () => setState(() => _selectedProduct = p),
                      );
                    },
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.redAccent.withValues(alpha: 0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_selectedProduct!.name}  (${l10n.isSi ? 'තොගය' : 'Stock'}: ${_selectedProduct!.formattedStock})',
                              style: GoogleFonts.notoSansSinhala(fontSize: 14, fontWeight: FontWeight.w800),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() => _selectedProduct = null),
                            child: Text(l10n.isSi ? 'වෙනස් කරන්න' : 'Change'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          SizedBox(
                            width: 140,
                            child: TextField(
                              controller: _qtyCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: l10n.isSi ? 'ප්‍රමාණය' : 'Qty',
                                suffixText: _selectedProduct!.unit,
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SinhalaInputField(
                              controller: _reasonCtrl,
                              initialSinhalaMode: l10n.isSi,
                              decoration: InputDecoration(
                                labelText: l10n.isSi ? 'හේතුව (සිං / EN)' : 'Reason',
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: quickReasons.map((r) {
                          return ActionChip(
                            label: Text(r, style: GoogleFonts.notoSansSinhala(fontSize: 11)),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() => _reasonCtrl.text = r),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.redAccent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _isSubmitting ? null : _recordWastage,
                          icon: const Icon(Icons.remove_circle_outline_rounded, size: 17),
                          label: Text(l10n.isSi ? 'නාස්ති / හානි සටහන් කරන්න' : 'Record Wastage Write-Off'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    l10n.isSi ? 'පසුගිය දින 30 නාස්ති සටහන්' : 'Last 30 Days Wastage Log',
                    style: GoogleFonts.notoSansSinhala(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${l10n.isSi ? 'මුළු පාඩුව' : '30d Loss'}: ${Formatters.currency(_total30dLoss)}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.redAccent),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _isLoadingHistory
                    ? const Center(child: CircularProgressIndicator())
                    : _recentWastage.isEmpty
                        ? Center(
                            child: Text(
                              l10n.isSi ? 'පසුගිය දින 30 තුළ හානි/නාස්ති සටහන් නැත' : 'No wastage recorded in the last 30 days',
                              style: TextStyle(color: isDark ? Colors.white54 : Colors.black45),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _recentWastage.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final r = _recentWastage[idx];
                              final qty = ((r['quantity_change'] as num?)?.toDouble() ?? 0.0).abs();
                              final unitCost = (r['cost_price'] as num?)?.toDouble() ??
                                  (r['price'] as num?)?.toDouble() ??
                                  0.0;
                              final dt = DateTime.tryParse((r['created_at'] ?? '').toString());
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${r['product_name']}',
                                            style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.5),
                                          ),
                                          Text(
                                            '${r['notes'] ?? ''} • ${dt != null ? dateFmt.format(dt) : ''}',
                                            style: TextStyle(fontSize: 11, color: isDark ? Colors.white54 : Colors.black54),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '-${qty.toStringAsFixed(qty == qty.roundToDouble() ? 0 : 2)} ${r['unit'] ?? ''}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.redAccent, fontSize: 12.5),
                                        ),
                                        Text(
                                          Formatters.currency(qty * unitCost),
                                          style: TextStyle(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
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
