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
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../services/sinhala_search_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// Fast Physical Stock Take / Inventory Audit Dialog.
/// Scan barcodes or search products to record actual shelf counts, inspect
/// real-time quantity & Rs. variances, apply stock adjustments in 1 click,
/// and export a UTF-8 BOM CSV audit report.
class StockTakeAuditDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const StockTakeAuditDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StockTakeAuditDialog(products: products),
    );
  }

  @override
  ConsumerState<StockTakeAuditDialog> createState() => _StockTakeAuditDialogState();
}

class _StockTakeAuditDialogState extends ConsumerState<StockTakeAuditDialog> {
  final _scanCtrl = TextEditingController();
  final _scanFocus = FocusNode();
  final Map<int, double> _countedMap = {};
  final Map<int, TextEditingController> _rowControllers = {};
  String _filterQuery = '';
  bool _onlyChanged = false;
  bool _isApplying = false;

  late final List<Product> _auditableProducts;

  @override
  void initState() {
    super.initState();
    _auditableProducts = widget.products
        .where((p) => !p.deleted && p.type == 'product' && p.id != null)
        .toList();
  }

  @override
  void dispose() {
    _scanCtrl.dispose();
    _scanFocus.dispose();
    for (final c in _rowControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(Product p) {
    return _rowControllers.putIfAbsent(p.id!, () {
      final val = _countedMap[p.id!];
      return TextEditingController(
        text: val == null
            ? ''
            : val.toStringAsFixed(val == val.roundToDouble() ? 0 : 2),
      );
    });
  }

  void _handleScanOrSubmit(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;

    // Exact barcode match → increment physical count by 1 (standard rapid stock-take scan!)
    final barcodeMatch = _auditableProducts
        .where((p) => (p.baseBarcode ?? '').trim().toLowerCase() == q.toLowerCase())
        .firstOrNull;
    if (barcodeMatch != null) {
      final id = barcodeMatch.id!;
      final nextCount = (_countedMap[id] ?? 0.0) + 1.0;
      setState(() {
        _countedMap[id] = nextCount;
        _controllerFor(barcodeMatch).text =
            nextCount.toStringAsFixed(nextCount == nextCount.roundToDouble() ? 0 : 2);
        _scanCtrl.clear();
        _filterQuery = '';
      });
      _scanFocus.requestFocus();
      return;
    }

    setState(() => _filterQuery = q);
  }

  Future<void> _exportAuditCsv() async {
    final countedProducts =
        _auditableProducts.where((p) => _countedMap.containsKey(p.id!)).toList();
    if (countedProducts.isEmpty) return;

    final stamp = DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now());
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Stock Audit CSV',
      fileName: 'stock_audit_$stamp.csv',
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
    sb.writeln('Product Name,Barcode,Unit,System Stock,Counted Stock,Variance Qty,Unit Cost,Variance Value (Rs.)');
    for (final p in countedProducts) {
      final sys = p.calculatedStock;
      final cnt = _countedMap[p.id!]!;
      final diff = cnt - sys;
      final unitCost = p.costPrice ?? p.price;
      final valDiff = diff * unitCost;
      sb.writeln([
        esc(p.name),
        esc(p.baseBarcode ?? ''),
        esc(p.unit),
        sys.toStringAsFixed(2),
        cnt.toStringAsFixed(2),
        diff.toStringAsFixed(2),
        unitCost.toStringAsFixed(2),
        valDiff.toStringAsFixed(2),
      ].join(','));
    }

    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
    await File(savePath).writeAsBytes(bytes);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Audit report exported: $savePath'),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
  }

  Future<void> _applyAdjustments() async {
    final changed = _auditableProducts.where((p) {
      final cnt = _countedMap[p.id!];
      return cnt != null && (cnt - p.calculatedStock).abs() > 0.0001;
    }).toList();

    if (changed.isEmpty) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isApplying = true);
    try {
      final db = await DatabaseService.instance.database;
      final branchId = ref.read(currentBranchIdProvider);
      final employeeId = ref.read(currentEmployeeProvider).value?.id;
      final nowIso = DateTime.now().toIso8601String();

      await db.transaction((txn) async {
        for (final p in changed) {
          final counted = _countedMap[p.id!]!;
          final diff = counted - p.calculatedStock;
          await txn.update(
            'products',
            {
              'stock': counted,
              'updated_at': nowIso,
              'synced': 0,
            },
            where: 'id = ?',
            whereArgs: [p.id],
          );
          await txn.insert('stock_history', {
            'branch_id': branchId,
            'product_id': p.id,
            'quantity_change': diff,
            'type': 'audit',
            'employee_id': employeeId,
            'notes': 'Physical Stock Audit (System: ${p.calculatedStock} → Counted: $counted)',
            'created_at': nowIso,
          });
        }
      });

      ref.invalidate(productsProvider);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated stock for ${changed.length} audited product(s).'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Stock audit error: $e'), backgroundColor: Colors.redAccent),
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

    List<Product> visible = _filterQuery.isEmpty
        ? _auditableProducts
        : SinhalaSearchService.filterAndRank(_auditableProducts, _filterQuery);
    if (_onlyChanged) {
      visible = visible.where((p) => _countedMap.containsKey(p.id!)).toList();
    }
    // Sort counted items to the top so cashiers see what they just scanned
    visible = [...visible]..sort((a, b) {
        final ac = _countedMap.containsKey(a.id!) ? 0 : 1;
        final bc = _countedMap.containsKey(b.id!) ? 0 : 1;
        if (ac != bc) return ac.compareTo(bc);
        return a.name.compareTo(b.name);
      });

    int countedCount = 0;
    double netVarianceVal = 0.0;
    for (final p in _auditableProducts) {
      final cnt = _countedMap[p.id!];
      if (cnt != null) {
        countedCount++;
        final diff = cnt - p.calculatedStock;
        netVarianceVal += diff * (p.costPrice ?? p.price);
      }
    }

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 860,
        height: 620,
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
                    child: const Icon(Icons.fact_check_rounded, color: AppTheme.primaryBlue, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'ඉක්මන් තොග ගණන් කිරීම (Physical Stock Audit)'
                              : 'Fast Stock Take / Physical Inventory Audit',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'Barcode scan කර (+1 ගණන් වේ) හෝ භාණ්ඩය සොයා රාක්කයේ ඇත්ත ගාණ සටහන් කරන්න'
                              : 'Scan barcodes to rapid-count (+1 per scan) or type actual shelf counts below',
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
                    onPressed: _isApplying ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _scanCtrl,
                      focusNode: _scanFocus,
                      autofocus: true,
                      onChanged: (v) => setState(() => _filterQuery = v.trim()),
                      onSubmitted: _handleScanOrSubmit,
                      decoration: InputDecoration(
                        hintText: l10n.isSi
                            ? 'Barcode scan කරන්න (+1) හෝ භාණ්ඩ නම සොයන්න...'
                            : 'Scan barcode (+1 count) or search product name...',
                        prefixIcon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilterChip(
                    label: Text(l10n.isSi ? 'ගණන් කළ ඒවා පමණයි ($countedCount)' : 'Counted Only ($countedCount)'),
                    selected: _onlyChanged,
                    onSelected: (v) => setState(() => _onlyChanged = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final p = visible[idx];
                    final counted = _countedMap[p.id!];
                    final diff = counted == null ? null : (counted - p.calculatedStock);
                    final valDiff = diff == null ? null : diff * (p.costPrice ?? p.price);
                    final ctrl = _controllerFor(p);

                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: counted != null
                            ? AppTheme.primaryBlue.withValues(alpha: isDark ? 0.14 : 0.06)
                            : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: counted != null
                              ? AppTheme.primaryBlue.withValues(alpha: 0.45)
                              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name,
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${p.baseBarcode ?? 'No Barcode'} • ${p.unit}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 100,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  l10n.isSi ? 'System ගාණ' : 'System',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isDark ? Colors.white54 : const Color(0xFF64748B),
                                  ),
                                ),
                                Text(
                                  p.calculatedStock.toStringAsFixed(
                                    p.calculatedStock == p.calculatedStock.roundToDouble() ? 0 : 2,
                                  ),
                                  style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 110,
                            child: TextField(
                              controller: ctrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              textAlign: TextAlign.center,
                              onChanged: (v) {
                                final parsed = double.tryParse(v.trim());
                                setState(() {
                                  if (parsed == null) {
                                    _countedMap.remove(p.id!);
                                  } else {
                                    _countedMap[p.id!] = parsed;
                                  }
                                });
                              },
                              decoration: InputDecoration(
                                hintText: l10n.isSi ? 'ඇත්ත ගාණ' : 'Counted',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 140,
                            child: diff == null
                                ? Text(
                                    '—',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
                                  )
                                : Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '${diff >= 0 ? '+' : ''}${diff.toStringAsFixed(diff == diff.roundToDouble() ? 0 : 2)} ${p.unit}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: diff.abs() < 0.001
                                              ? AppTheme.primaryGreen
                                              : (diff > 0 ? AppTheme.primaryBlue : Colors.redAccent),
                                        ),
                                      ),
                                      Text(
                                        '${valDiff! >= 0 ? '+' : ''}${Formatters.currency(valDiff)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: valDiff < 0
                                              ? Colors.redAccent
                                              : (isDark ? Colors.white60 : const Color(0xFF475569)),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.isSi
                            ? 'ගණන් කළ භාණ්ඩ: $countedCount  •  ශුද්ධ වෙනස: ${netVarianceVal >= 0 ? '+' : ''}${Formatters.currency(netVarianceVal)}'
                            : 'Counted: $countedCount items  •  Net Variance: ${netVarianceVal >= 0 ? '+' : ''}${Formatters.currency(netVarianceVal)}',
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: netVarianceVal < 0 ? Colors.redAccent : AppTheme.primaryGreen,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: countedCount == 0 ? null : _exportAuditCsv,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text(l10n.isSi ? 'Audit CSV' : 'Export Audit CSV'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: (_isApplying || countedCount == 0) ? null : _applyAdjustments,
                      icon: _isApplying
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 16),
                      label: Text(l10n.isSi ? 'තොග නිවැරදි කරන්න' : 'Apply Stock Adjustments'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
