import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/product_batch.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/inventory/barcode_batch_lookup_dialog.dart';
import '../../widgets/inventory/supplier_return_dialog.dart';

class DesktopBatchManagementView extends ConsumerStatefulWidget {
  const DesktopBatchManagementView({super.key});

  @override
  ConsumerState<DesktopBatchManagementView> createState() =>
      _DesktopBatchManagementViewState();
}

class _DesktopBatchManagementViewState
    extends ConsumerState<DesktopBatchManagementView> {
  String _searchQuery = '';
  String _statusFilter = 'all'; // all, active, expiring, expired, low, depleted
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadAllBatches(int branchId) async {
    final db = await DatabaseService.instance.database;
    return await db.rawQuery('''
      SELECT b.*, p.name AS product_name, p.base_barcode, p.unit, p.min_stock, p.price AS product_price
      FROM product_batches b
      INNER JOIN products p ON p.id = b.product_id
      WHERE b.deleted = 0 AND p.deleted = 0 AND (? = 0 OR b.branch_id = ?)
      ORDER BY CASE WHEN b.expiry_date IS NULL THEN 1 ELSE 0 END ASC, b.expiry_date ASC
    ''', [branchId, branchId]);
  }

  String _computeStatus(ProductBatch batch, double minStock) {
    if (batch.stock <= 0) return 'depleted';
    if (batch.isExpired) return 'expired';
    if (batch.expiresSoon) return 'expiring';
    if (batch.stock < minStock) return 'low';
    return 'active';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ref.watch(settingsProvider).isDarkMode;
    final branchId = ref.watch(currentBranchIdProvider);
    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: bg,
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Batch Management',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Track manufacture/expiry dates, batch-specific prices, and stock levels',
                      style:
                          GoogleFonts.inter(fontSize: 13, color: textSecondary),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'Refresh Batches',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: () => setState(() {}),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) =>
                        setState(() => _searchQuery = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText:
                          'Search by product, barcode, batch number, or supplier...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      filled: true,
                      fillColor: cardBg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: border),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: _statusFilter,
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'active', child: Text('Active')),
                    DropdownMenuItem(
                        value: 'expiring', child: Text('Expiring Soon')),
                    DropdownMenuItem(value: 'expired', child: Text('Expired')),
                    DropdownMenuItem(value: 'low', child: Text('Low Stock')),
                    DropdownMenuItem(
                        value: 'depleted', child: Text('Depleted')),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v ?? 'all'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border),
                ),
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: _loadAllBatches(branchId),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(
                          child:
                              Text('Error loading batches: ${snapshot.error}'));
                    }
                    final rows = snapshot.data ?? [];
                    final filtered = rows.where((r) {
                      final batch = ProductBatch.fromMap(r);
                      final minStock =
                          (r['min_stock'] as num?)?.toDouble() ?? 10.0;
                      final status = _computeStatus(batch, minStock);
                      if (_statusFilter != 'all' && status != _statusFilter)
                        return false;
                      if (_searchQuery.isEmpty) return true;
                      final pName =
                          (r['product_name'] as String? ?? '').toLowerCase();
                      final bCode =
                          (r['base_barcode'] as String? ?? batch.barcode)
                              .toLowerCase();
                      final bNum = batch.batchNumber.toLowerCase();
                      final sup = (batch.supplierName ?? '').toLowerCase();
                      return pName.contains(_searchQuery) ||
                          bCode.contains(_searchQuery) ||
                          bNum.contains(_searchQuery) ||
                          sup.contains(_searchQuery);
                    }).toList();

                    if (filtered.isEmpty) {
                      return Center(
                        child: Text('No batches match the current filters.',
                            style: TextStyle(color: textSecondary)),
                      );
                    }

                    return SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          showCheckboxColumn: false,
                          columns: const [
                            DataColumn(label: Text('Product')),
                            DataColumn(label: Text('Barcode')),
                            DataColumn(label: Text('Batch #')),
                            DataColumn(label: Text('MFD')),
                            DataColumn(label: Text('EXP')),
                            DataColumn(label: Text('Cost')),
                            DataColumn(label: Text('Selling')),
                            DataColumn(label: Text('Discount')),
                            DataColumn(label: Text('Stock')),
                            DataColumn(label: Text('Supplier')),
                            DataColumn(label: Text('Status')),
                            DataColumn(label: Text('Action')),
                          ],
                          rows: filtered.map((r) {
                            final batch = ProductBatch.fromMap(r);
                            final minStock =
                                (r['min_stock'] as num?)?.toDouble() ?? 10.0;
                            final status = _computeStatus(batch, minStock);
                            final unit = r['unit'] as String? ?? 'pcs';
                            final sellPrice = batch.sellingPrice ??
                                (r['product_price'] as num?)?.toDouble() ??
                                0.0;
                            final netSellPrice = batch.netSellingPrice(
                                (r['product_price'] as num?)?.toDouble() ??
                                    0.0);
                            final discountLabel = !batch.hasBatchDiscount
                                ? '-'
                                : (batch.discountType == 'percentage'
                                    ? '${Formatters.number(batch.discountValue)}%'
                                    : 'Rs. ${Formatters.number(batch.discountValue)}');
                            void openHistory() => _showBatchHistoryDialog(
                                  context,
                                  batch,
                                  r['product_name'] as String? ?? '',
                                  unit,
                                );
                            return DataRow(
                                cells: [
                                  DataCell(
                                      Text(r['product_name'] as String? ?? ''),
                                      onTap: openHistory),
                                  DataCell(
                                      Text(r['base_barcode'] as String? ??
                                          batch.barcode),
                                      onTap: openHistory),
                                  DataCell(Text(batch.batchNumber),
                                      onTap: openHistory),
                                  DataCell(Text(batch.productionDate != null
                                      ? Formatters.date(batch.productionDate!)
                                      : '-')),
                                  DataCell(Text(batch.expiryDate != null
                                      ? Formatters.date(batch.expiryDate!)
                                      : '-')),
                                  DataCell(Text(batch.purchasePrice != null
                                      ? Formatters.currency(
                                          batch.purchasePrice!)
                                      : '-')),
                                  DataCell(
                                      Text(batch.hasBatchDiscount
                                          ? '${Formatters.currency(netSellPrice)} (${Formatters.currency(sellPrice)})'
                                          : Formatters.currency(sellPrice))),
                                  DataCell(Text(
                                    discountLabel,
                                    style: TextStyle(
                                      fontWeight: batch.hasBatchDiscount
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      color: batch.hasBatchDiscount
                                          ? Colors.orange.shade700
                                          : null,
                                    ),
                                  )),
                                  DataCell(Text(
                                      '${Formatters.quantity(batch.stock)} $unit')),
                                  DataCell(Text(batch.supplierName ?? '-')),
                                  DataCell(Text(status.toUpperCase())),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Edit Batch',
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                            color: AppTheme.primaryBlue,
                                          ),
                                          onPressed: () async {
                                            final changed =
                                                await showDialog<bool>(
                                              context: context,
                                              builder: (_) =>
                                                  QuickEditBatchDialog(
                                                      batch: batch),
                                            );
                                            if (changed == true && mounted) {
                                              setState(() {});
                                            }
                                          },
                                        ),
                                        if (batch.stock > 0)
                                          TextButton.icon(
                                            onPressed: () async {
                                              final prod = await DatabaseService
                                                  .instance
                                                  .getProductById(
                                                      batch.productId);
                                              if (!context.mounted ||
                                                  prod == null) {
                                                return;
                                              }
                                              final changed =
                                                  await showDialog<bool>(
                                                context: context,
                                                builder: (_) =>
                                                    SupplierReturnDialog(
                                                  initialProduct: prod,
                                                  initialBatch: batch,
                                                  initialReason: batch.isExpired
                                                      ? 'expired'
                                                      : 'damaged',
                                                ),
                                              );
                                              if (changed == true && mounted) {
                                                setState(() {});
                                              }
                                            },
                                            icon: const Icon(
                                              Icons.assignment_return_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Return'),
                                          ),
                                      ],
                                    ),
                                  ),
                                ]);
                          }).toList(),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBatchHistoryDialog(
    BuildContext context,
    ProductBatch batch,
    String productName,
    String unit,
  ) async {
    final db = await DatabaseService.instance.database;
    final history = await db.query(
      'batch_stock_history',
      where: 'batch_id = ?',
      whereArgs: [batch.id],
      orderBy: 'created_at DESC',
      limit: 50,
    );
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$productName — Batch ${batch.batchNumber}'),
        content: SizedBox(
          width: 520,
          height: 360,
          child: history.isEmpty
              ? const Center(
                  child: Text('No stock movements recorded for this batch.'))
              : ListView.separated(
                  itemCount: history.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final h = history[i];
                    final delta =
                        (h['quantity_change'] as num?)?.toDouble() ?? 0.0;
                    final type =
                        (h['type'] as String? ?? 'unknown').toUpperCase();
                    final refId = h['reference_id'];
                    return ListTile(
                      dense: true,
                      title:
                          Text('$type${refId != null ? ' (Ref #$refId)' : ''}'),
                      subtitle: Text(h['notes'] as String? ??
                          (h['created_at'] as String? ?? '')),
                      trailing: Text(
                        '${delta >= 0 ? '+' : ''}${Formatters.quantity(delta)} $unit',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: delta >= 0
                              ? AppTheme.primaryGreen
                              : AppTheme.errorRed,
                        ),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }
}
