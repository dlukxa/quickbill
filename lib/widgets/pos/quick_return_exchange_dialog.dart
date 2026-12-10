import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../models/sale.dart';
import '../../models/sale_item.dart';
import '../../models/sales_return.dart';
import '../../models/sales_return_item.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../providers/sale_provider.dart';
import '../../services/database_service.dart';
import '../../services/return_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../sinhala_input_field.dart';
import 'owner_pin_dialog.dart';

/// Quick Return & Exchange by Bill Number dialog for Desktop POS counters.
/// Search/scan a Bill #, pick items & quantities to return, auto-restock
/// inventory (including batches), and record the refund so Z-Report stays exact.
class QuickReturnExchangeDialog extends ConsumerStatefulWidget {
  final String? initialBillNumber;

  const QuickReturnExchangeDialog({super.key, this.initialBillNumber});

  static Future<void> show(BuildContext context, {String? initialBillNumber}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => QuickReturnExchangeDialog(initialBillNumber: initialBillNumber),
    );
  }

  @override
  ConsumerState<QuickReturnExchangeDialog> createState() =>
      _QuickReturnExchangeDialogState();
}

class _QuickReturnExchangeDialogState
    extends ConsumerState<QuickReturnExchangeDialog> {
  final _billSearchCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();

  List<Sale> _recentSales = [];
  Sale? _selectedSale;
  List<SaleItem> _saleItems = [];
  final Map<int, double> _alreadyReturnedByIndex = {};
  final Map<int, double> _returnQtyByIndex = {};
  final Map<int, String> _conditionByIndex = {}; // 'restockable' | 'damaged'
  String _refundType = 'cash'; // 'cash' | 'credit'
  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    if (widget.initialBillNumber != null && widget.initialBillNumber!.trim().isNotEmpty) {
      _billSearchCtrl.text = widget.initialBillNumber!.trim();
      _loadRecentSales().then((_) {
        if (mounted) _searchByBillNumber();
      });
    } else {
      _loadRecentSales();
    }
  }

  @override
  void dispose() {
    _billSearchCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRecentSales() async {
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    final rows = await db.query(
      'sales',
      where: 'branch_id = ? AND deleted = 0',
      whereArgs: [branchId],
      orderBy: 'created_at DESC',
      limit: 15,
    );
    if (!mounted) return;
    setState(() {
      _recentSales = rows.map(Sale.fromMap).toList();
      _isLoading = false;
    });
  }

  Future<void> _searchByBillNumber() async {
    // Strip scanner wrapper characters like '*' or extra spaces
    final q = _billSearchCtrl.text.replaceAll('*', '').trim();
    if (q.isEmpty) return;
    _billSearchCtrl.text = q;
    setState(() {
      _isLoading = true;
      _searchError = null;
    });
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    // 1. Try exact case-insensitive match on bill_number first (ideal for barcode scans)
    var rows = await db.query(
      'sales',
      where: 'branch_id = ? AND deleted = 0 AND LOWER(TRIM(bill_number)) = LOWER(?)',
      whereArgs: [branchId, q],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    // 2. Fallback to partial bill_number or numeric sale ID
    if (rows.isEmpty) {
      rows = await db.query(
        'sales',
        where: 'branch_id = ? AND deleted = 0 AND (LOWER(bill_number) LIKE LOWER(?) OR CAST(id AS TEXT) = ?)',
        whereArgs: [branchId, '%$q%', q],
        orderBy: 'created_at DESC',
        limit: 1,
      );
    }
    if (!mounted) return;
    if (rows.isEmpty) {
      setState(() {
        _isLoading = false;
        _searchError = 'No bill found matching "$q".';
      });
      return;
    }
    await _selectSale(Sale.fromMap(rows.first));
  }

  Future<void> _selectSale(Sale sale) async {
    if (sale.id == null) return;
    setState(() {
      _isLoading = true;
      _searchError = null;
    });
    final db = await DatabaseService.instance.database;
    final itemRows = await db.query(
      'sale_items',
      where: 'sale_id = ?',
      whereArgs: [sale.id],
    );
    final items = itemRows.map(SaleItem.fromMap).toList();

    final prevReturned = <int, double>{};
    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      final res = await db.rawQuery('''
        SELECT COALESCE(SUM(sri.quantity), 0.0) AS qty
        FROM sales_return_items sri
        INNER JOIN sales_returns sr ON sr.id = sri.return_id
        WHERE sr.sale_id = ? AND sri.product_id = ? AND (sri.batch_id IS ? OR sri.batch_id = ?)
      ''', [sale.id, it.productId, it.batchId, it.batchId]);
      prevReturned[i] = (res.first['qty'] as num?)?.toDouble() ?? 0.0;
    }

    if (!mounted) return;
    setState(() {
      _selectedSale = sale;
      _saleItems = items;
      _alreadyReturnedByIndex
        ..clear()
        ..addAll(prevReturned);
      _returnQtyByIndex.clear();
      _conditionByIndex.clear();
      _refundType = (sale.paymentMethod == 'credit' && sale.customerId != null)
          ? 'credit'
          : 'cash';
      _isLoading = false;
    });
  }

  double get _totalRefund {
    double sum = 0.0;
    for (int i = 0; i < _saleItems.length; i++) {
      final qty = _returnQtyByIndex[i] ?? 0.0;
      if (qty > 0 && _saleItems[i].quantity > 0) {
        final effectiveUnit = _saleItems[i].total / _saleItems[i].quantity;
        sum += qty * effectiveUnit;
      }
    }
    return sum;
  }

  Future<void> _submitReturn() async {
    final sale = _selectedSale;
    if (sale == null || sale.id == null) return;

    final selectedItems = <SalesReturnItem>[];
    for (int i = 0; i < _saleItems.length; i++) {
      final qty = _returnQtyByIndex[i] ?? 0.0;
      if (qty <= 0) continue;
      final si = _saleItems[i];
      if (si.productId == 0) continue;
      final effectiveUnit = si.quantity > 0 ? (si.total / si.quantity) : si.unitPrice;
      selectedItems.add(SalesReturnItem(
        returnId: 0,
        productId: si.productId,
        batchId: si.batchId,
        quantity: qty,
        refundAmount: qty * effectiveUnit,
        condition: _conditionByIndex[i] ?? 'restockable',
      ));
    }

    if (selectedItems.isEmpty) return;

    // Respect Owner PIN setting if configured
    if (ref.read(settingsProvider).requireOwnerPinForVoid && isCurrentStaffCashier(ref)) {
      final ok = await verifyOwnerPin(
        context,
        ref,
        reasonSi: 'භාණ්ඩ ආපසු ගැනීම (Return / Refund) සඳහා Owner PIN අවශ්‍යයි.',
        reasonEn: 'Owner PIN is required to process a bill return/refund.',
      );
      if (!ok || !mounted) return;
    }

    setState(() => _isSubmitting = true);
    try {
      final branchId = ref.read(currentBranchIdProvider);
      final employeeId = ref.read(currentEmployeeProvider).value?.id;
      final ret = SalesReturn(
        saleId: sale.id!,
        branchId: branchId,
        returnDate: DateTime.now(),
        refundAmount: _totalRefund,
        refundType: _refundType,
        reason: _reasonCtrl.text.trim().isEmpty ? 'Customer Return / Exchange' : _reasonCtrl.text.trim(),
        employeeId: employeeId,
      );

      await ReturnService().processReturn(returnData: ret, items: selectedItems);
      ref.invalidate(productsProvider);
      ref.invalidate(salesProvider);
      ref.invalidate(todaySalesProvider);
      ref.invalidate(todayStatsProvider);

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Return processed for ${sale.billNumber.isNotEmpty ? sale.billNumber : '#${sale.id}'} • Refund: ${Formatters.currency(_totalRefund)} (Stock & Z-Report updated)',
            ),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Return failed: $e'), backgroundColor: Colors.redAccent),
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

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 780,
        height: 600,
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
                      color: Colors.teal.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.assignment_return_rounded, color: Colors.teal, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'ඉක්මන් බිල් ආපසු ගැනීම / Exchange'
                              : 'Quick Return & Exchange by Bill #',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'බිල් අංකය සොයා භාණ්ඩය ආපසු ගත් විගස තොගය සහ Z-Report auto නිවැරදි වේ'
                              : 'Find a bill, select returned items to auto-restock inventory & update Z-Report',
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
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _billSearchCtrl,
                      autofocus: true,
                      onSubmitted: (_) => _searchByBillNumber(),
                      decoration: InputDecoration(
                        hintText: l10n.isSi
                            ? 'බිල් අංකය ඇතුළත් කරන්න (උදා: INV000123)...'
                            : 'Enter or scan Bill # (e.g. INV000123)...',
                        prefixIcon: const Icon(Icons.receipt_long_rounded, size: 19),
                        isDense: true,
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _searchByBillNumber,
                    icon: const Icon(Icons.search_rounded, size: 16),
                    label: Text(l10n.isSi ? 'සොයන්න' : 'Find Bill'),
                  ),
                  if (_selectedSale != null) ...[
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: () => setState(() => _selectedSale = null),
                      child: Text(l10n.isSi ? 'වෙන බිලක්' : 'Change Bill'),
                    ),
                  ],
                ],
              ),
              if (_searchError != null) ...[
                const SizedBox(height: 8),
                Text(_searchError!, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _selectedSale == null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.isSi ? 'මෑත බිල්පත් (තෝරාගැනීමට Click කරන්න):' : 'Recent Bills (Click to select):',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: ListView.separated(
                                  itemCount: _recentSales.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, idx) {
                                    final s = _recentSales[idx];
                                    return ListTile(
                                      dense: true,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        side: BorderSide(
                                          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                                        ),
                                      ),
                                      tileColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                      leading: const Icon(Icons.receipt_outlined, color: AppTheme.primaryGreen),
                                      title: Text(
                                        '${s.billNumber.isNotEmpty ? s.billNumber : '#${s.id}'}  •  ${s.customerName ?? 'Walk-in'}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                      ),
                                      subtitle: Text(
                                        '${dateFmt.format(s.createdAt)} • ${s.paymentMethod.toUpperCase()} • ${s.itemsCount} items',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      trailing: Text(
                                        Formatters.currency(s.total),
                                        style: GoogleFonts.plusJakartaSans(
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.primaryGreen,
                                        ),
                                      ),
                                      onTap: () => _selectSale(s),
                                    );
                                  },
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.teal.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      'Bill: ${_selectedSale!.billNumber.isNotEmpty ? _selectedSale!.billNumber : '#${_selectedSale!.id}'}',
                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                    const SizedBox(width: 12),
                                    Text('Total: ${Formatters.currency(_selectedSale!.total)}'),
                                    const Spacer(),
                                    ChoiceChip(
                                      label: Text(l10n.isSi ? 'මුදල් ආපසු (Cash)' : 'Cash Refund'),
                                      selected: _refundType == 'cash',
                                      onSelected: (_) => setState(() => _refundType = 'cash'),
                                    ),
                                    if (_selectedSale!.customerId != null) ...[
                                      const SizedBox(width: 6),
                                      ChoiceChip(
                                        label: Text(l10n.isSi ? 'ණය අඩු කරන්න (Credit)' : 'Credit Account'),
                                        selected: _refundType == 'credit',
                                        onSelected: (_) => setState(() => _refundType = 'credit'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              Expanded(
                                child: ListView.separated(
                                  itemCount: _saleItems.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, idx) {
                                    final item = _saleItems[idx];
                                    final prev = _alreadyReturnedByIndex[idx] ?? 0.0;
                                    final maxRet = (item.quantity - prev).clamp(0.0, double.infinity);
                                    final curRet = _returnQtyByIndex[idx] ?? 0.0;
                                    final cond = _conditionByIndex[idx] ?? 'restockable';
                                    final canReturn = maxRet > 0.0001 && item.productId > 0;

                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: curRet > 0
                                              ? Colors.teal
                                              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.productName,
                                                  style: GoogleFonts.notoSansSinhala(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                Text(
                                                  'Sold: ${item.quantity} • Returned: $prev • Returnable: $maxRet • ${Formatters.currency(item.total)}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (canReturn) ...[
                                            DropdownButton<String>(
                                              value: cond,
                                              underline: const SizedBox.shrink(),
                                              items: [
                                                DropdownMenuItem(
                                                  value: 'restockable',
                                                  child: Text(l10n.isSi ? 'තොගයට දමන්න' : 'Restock', style: const TextStyle(fontSize: 12)),
                                                ),
                                                DropdownMenuItem(
                                                  value: 'damaged',
                                                  child: Text(l10n.isSi ? 'හානි වූ' : 'Damaged', style: const TextStyle(fontSize: 12)),
                                                ),
                                              ],
                                              onChanged: (v) {
                                                if (v != null) setState(() => _conditionByIndex[idx] = v);
                                              },
                                            ),
                                            const SizedBox(width: 8),
                                            IconButton(
                                              icon: const Icon(Icons.remove_circle_outline, size: 20),
                                              onPressed: curRet <= 0
                                                  ? null
                                                  : () => setState(() => _returnQtyByIndex[idx] = (curRet - 1).clamp(0.0, maxRet)),
                                            ),
                                            Text(
                                              curRet.toStringAsFixed(curRet == curRet.roundToDouble() ? 0 : 2),
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.add_circle_outline, size: 20, color: Colors.teal),
                                              onPressed: curRet >= maxRet
                                                  ? null
                                                  : () => setState(() => _returnQtyByIndex[idx] = (curRet + 1).clamp(0.0, maxRet)),
                                            ),
                                          ] else
                                            Text(
                                              l10n.isSi ? 'ආපසු ගෙන ඇත' : 'Unavailable',
                                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(height: 10),
                              SinhalaInputField(
                                controller: _reasonCtrl,
                                initialSinhalaMode: l10n.isSi,
                                decoration: InputDecoration(
                                  labelText: l10n.isSi ? 'හේතුව (අත්‍යවශ්‍ය නැත)' : 'Return Reason (Optional)',
                                  isDense: true,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ],
                          ),
              ),
              if (_selectedSale != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      l10n.isSi
                          ? 'ආපසු ගෙවන මුදල: ${Formatters.currency(_totalRefund)}'
                          : 'Total Refund: ${Formatters.currency(_totalRefund)}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.teal,
                      ),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: (_isSubmitting || _totalRefund <= 0) ? null : _submitReturn,
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 17),
                      label: Text(l10n.isSi ? 'ආපසු ගෙන තොගයට දමන්න' : 'Process Return & Restock'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
