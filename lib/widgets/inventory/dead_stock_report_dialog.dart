import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// Dead Stock / Slow-Moving Items Report Dialog.
/// Identifies stocked products with ZERO sales over the last 30 / 60 / 90 days,
/// calculates capital tied up at cost, and supports 1-click clearance markdown or CSV export.
class DeadStockReportDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const DeadStockReportDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      builder: (_) => DeadStockReportDialog(products: products),
    );
  }

  @override
  ConsumerState<DeadStockReportDialog> createState() => _DeadStockReportDialogState();
}

class _DeadStockReportDialogState extends ConsumerState<DeadStockReportDialog> {
  int _windowDays = 30;
  bool _isLoading = true;
  Set<int> _soldProductIds = {};
  final Map<int, double> _discountedPrices = {};

  @override
  void initState() {
    super.initState();
    _loadSoldIds();
  }

  Future<void> _loadSoldIds() async {
    setState(() => _isLoading = true);
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    final cutoff = DateTime.now().subtract(Duration(days: _windowDays)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT DISTINCT si.product_id
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
    ''', [branchId, cutoff]);

    if (!mounted) return;
    setState(() {
      _soldProductIds = rows
          .map((r) => (r['product_id'] as num?)?.toInt())
          .whereType<int>()
          .toSet();
      _isLoading = false;
    });
  }

  List<Product> _getDeadStock() {
    final list = widget.products
        .where((p) =>
            !p.deleted &&
            p.type == 'product' &&
            p.id != null &&
            p.calculatedStock > 0 &&
            !_soldProductIds.contains(p.id))
        .toList();
    list.sort((a, b) {
      final valA = a.calculatedStock * (a.costPrice ?? a.price);
      final valB = b.calculatedStock * (b.costPrice ?? b.price);
      return valB.compareTo(valA);
    });
    return list;
  }

  Future<void> _exportCsv(List<Product> deadStock) async {
    if (deadStock.isEmpty) return;
    final stamp = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Dead Stock CSV',
      fileName: 'dead_stock_${_windowDays}d_$stamp.csv',
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (savePath == null) return;

    String esc(Object? v) {
      final s = (v ?? '').toString();
      if (s.contains(',') || s.contains('"') || s.contains('\n')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    final sb = StringBuffer();
    sb.writeln('Product Name,Barcode,Category,Stock,Unit,Cost Price,Selling Price,Capital Tied Up (Rs.)');
    for (final p in deadStock) {
      final unitVal = p.costPrice ?? p.price;
      final tiedUp = p.calculatedStock * unitVal;
      sb.writeln([
        esc(p.name),
        esc(p.baseBarcode ?? ''),
        esc(p.category ?? ''),
        p.calculatedStock.toStringAsFixed(2),
        esc(p.unit),
        (p.costPrice ?? 0.0).toStringAsFixed(2),
        p.price.toStringAsFixed(2),
        tiedUp.toStringAsFixed(2),
      ].join(','));
    }

    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
    await File(savePath).writeAsBytes(bytes);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Dead stock report exported: $savePath'),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
  }

  Future<void> _applyQuickMarkdown(Product p, int percentOff) async {
    final curPrice = _discountedPrices[p.id!] ?? p.price;
    final nextPrice = (curPrice * (100 - percentOff) / 100.0).roundToDouble();
    if (nextPrice <= 0) return;
    await ref.read(productActionsProvider).updateProduct(p.copyWith(price: nextPrice));
    if (mounted) {
      setState(() => _discountedPrices[p.id!] = nextPrice);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('-$percentOff% applied: ${p.name} → ${Formatters.currency(nextPrice)}'),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final deadStock = _getDeadStock();
    final totalTiedUp = deadStock.fold(
      0.0,
      (sum, p) => sum + (p.calculatedStock * (p.costPrice ?? p.price)),
    );

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 800,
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
                      color: Colors.purpleAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.hourglass_empty_rounded, color: Colors.purpleAccent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'නොවිකිණෙන බඩු වාර්තාව (Dead Stock Report)'
                              : 'Dead Stock / Slow-Moving Items Report',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'තෝරාගත් කාලය තුළ එකක්වත් විකිණී නැති, සල්ලි හිරවී ඇති භාණ්ඩ හඳුනාගන්න'
                              : 'Stocked products with zero sales in the selected period, sorted by capital tied up',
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
              Row(
                children: [
                  Wrap(
                    spacing: 8,
                    children: [30, 60, 90].map((d) {
                      return ChoiceChip(
                        label: Text(l10n.isSi ? 'දින $d ක්' : 'Last $d Days'),
                        selected: _windowDays == d,
                        selectedColor: Colors.purpleAccent.withValues(alpha: 0.2),
                        onSelected: (_) {
                          _windowDays = d;
                          _loadSoldIds();
                        },
                      );
                    }).toList(),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      l10n.isSi
                          ? 'හිරවී ඇති මුදල: ${Formatters.currency(totalTiedUp)} (${deadStock.length} භාණ්ඩ)'
                          : 'Capital Tied Up: ${Formatters.currency(totalTiedUp)} (${deadStock.length} items)',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.redAccent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : deadStock.isEmpty
                        ? Center(
                            child: Text(
                              l10n.isSi
                                  ? 'සුපිරි! පසුගිය දින $_windowDays තුළ නොවිකිණුණු බඩු කිසිවක් නැත.'
                                  : 'Great! No dead stock found for the last $_windowDays days.',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: deadStock.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final p = deadStock[idx];
                              final tiedUp = p.calculatedStock * (p.costPrice ?? p.price);
                              final livePrice = _discountedPrices[p.id!] ?? p.price;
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
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p.name,
                                            style: GoogleFonts.notoSansSinhala(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            'Stock: ${p.formattedStock} • Price: ${Formatters.currency(livePrice)} • Tied Up: ${Formatters.currency(tiedUp)}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isDark ? Colors.white60 : const Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        minimumSize: Size.zero,
                                        side: BorderSide(color: Colors.orange.withValues(alpha: 0.6)),
                                        foregroundColor: Colors.orange,
                                      ),
                                      onPressed: () => _applyQuickMarkdown(p, 20),
                                      child: const Text('-20% Clear', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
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
                  OutlinedButton.icon(
                    onPressed: deadStock.isEmpty ? null : () => _exportCsv(deadStock),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(l10n.isSi ? 'Dead Stock CSV' : 'Export Dead Stock CSV'),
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
