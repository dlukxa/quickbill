import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/csv_import_model.dart';
import '../../models/sales_csv_import_model.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// Stateless helper rendering Sales CSV steps inside [CsvImportWizardSheet].
class SalesCsvWizardSteps {
  SalesCsvWizardSteps._();

  static Widget buildMapColumnsStep({
    required BuildContext context,
    required SalesCsvPreviewData previewData,
    required Map<int, SalesCsvColumnType> columnMapping,
    required bool isDark,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
    required bool isParsing,
    required void Function(int colIndex, SalesCsvColumnType newType) onChanged,
    required VoidCallback onBack,
    required VoidCallback onNext,
  }) {
    final scaffoldBg =
        isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final headers = previewData.headers;
    final hasProduct =
        columnMapping.values.contains(SalesCsvColumnType.productName) ||
            columnMapping.values.contains(SalesCsvColumnType.barcode);
    final hasAmount =
        columnMapping.values.contains(SalesCsvColumnType.unitPrice) ||
            columnMapping.values.contains(SalesCsvColumnType.lineTotal);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          color: AppTheme.primaryGreen.withValues(alpha: 0.08),
          child: Row(
            children: [
              const Icon(Icons.receipt_long_rounded,
                  color: AppTheme.primaryGreen, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Map each CSV column to QuickBill Sales fields. Rows sharing the same Bill Number are grouped into one invoice.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(24),
            itemCount: headers.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, colIndex) {
              final headerName = headers[colIndex];
              final currentType =
                  columnMapping[colIndex] ?? SalesCsvColumnType.ignore;

              final sampleValues = previewData.sampleRows
                  .where((r) => colIndex < r.length)
                  .map((r) => r[colIndex].toString())
                  .where((v) => v.trim().isNotEmpty)
                  .take(2)
                  .join('  •  ');

              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: currentType != SalesCsvColumnType.ignore
                        ? AppTheme.primaryGreen.withValues(alpha: 0.5)
                        : border,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(
                        child: Text(
                          '${colIndex + 1}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            headerName.isNotEmpty
                                ? headerName
                                : 'Column ${colIndex + 1}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                          if (sampleValues.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Sample: $sampleValues',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: textSecondary,
                                fontStyle: FontStyle.italic,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Icon(Icons.arrow_forward_rounded,
                        size: 16, color: textSecondary),
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 2),
                        decoration: BoxDecoration(
                          color: scaffoldBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: border),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<SalesCsvColumnType>(
                            value: currentType,
                            isExpanded: true,
                            dropdownColor: cardBg,
                            icon: const Icon(Icons.arrow_drop_down_rounded),
                            items: SalesCsvColumnType.values.map((type) {
                              return DropdownMenuItem<SalesCsvColumnType>(
                                value: type,
                                child: Text(
                                  type.displayLabel,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: type.isRequired
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: type == SalesCsvColumnType.ignore
                                        ? textSecondary
                                        : textPrimary,
                                  ),
                                ),
                              );
                            }).toList(),
                            onChanged: (newType) {
                              if (newType != null) {
                                onChanged(colIndex, newType);
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            border: Border(top: BorderSide(color: border)),
          ),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Back'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(width: 12),
              if (!hasProduct || !hasAmount)
                Expanded(
                  child: Text(
                    !hasProduct
                        ? 'Please map Item / Product Name (or Barcode)'
                        : 'Please map Unit Price or Line Total',
                    style: const TextStyle(
                      color: AppTheme.errorRed,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                const Spacer(),
              ElevatedButton.icon(
                onPressed: (!hasProduct || !hasAmount || isParsing)
                    ? null
                    : onNext,
                icon: isParsing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: const Text('Validate & Preview'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static Widget buildPreviewValidateStep({
    required BuildContext context,
    required PosL10n posL10n,
    required SalesCsvPreviewData previewData,
    required SalesImportConflictStrategy conflictStrategy,
    required bool deductStock,
    required String previewFilter,
    required String searchQuery,
    required bool isDark,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
    required void Function(SalesImportConflictStrategy) onConflictChanged,
    required void Function(bool) onDeductStockChanged,
    required void Function(String) onFilterChanged,
    required void Function(String) onSearchChanged,
    required VoidCallback onBack,
    required VoidCallback onStartImport,
  }) {
    final validBillsCount = previewData.totalBills;
    final filteredBills = previewData.billGroups.where((bill) {
      if (previewFilter == 'duplicates' && !bill.isDuplicateInDb) return false;
      if (previewFilter == 'unmatched' &&
          bill.rows.every((r) => r.matchedProduct != null)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final matchesBill = bill.billNumber.toLowerCase().contains(q) ||
            (bill.sale.customerName?.toLowerCase().contains(q) ?? false);
        final matchesItem =
            bill.rows.any((r) => r.productName.toLowerCase().contains(q));
        return matchesBill || matchesItem;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // 1. KPI Summary Strip
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Row(
            children: [
              _kpiPill(
                label: 'Bills',
                value: '${previewData.totalBills}',
                color: const Color(0xFF10B981),
                isSelected: previewFilter == 'all',
                onTap: () => onFilterChanged('all'),
              ),
              const SizedBox(width: 8),
              _kpiPill(
                label: 'Revenue',
                value: Formatters.currency(previewData.totalRevenue),
                color: AppTheme.primaryGreen,
                isSelected: false,
                onTap: null,
              ),
              const SizedBox(width: 8),
              _kpiPill(
                label: 'Duplicates',
                value: '${previewData.duplicateBillCount}',
                color: const Color(0xFFF59E0B),
                isSelected: previewFilter == 'duplicates',
                onTap: () => onFilterChanged(
                    previewFilter == 'duplicates' ? 'all' : 'duplicates'),
              ),
              const SizedBox(width: 8),
              _kpiPill(
                label: 'Invalid Rows',
                value: '${previewData.errorCount}',
                color: const Color(0xFFEF4444),
                isSelected: false,
                onTap: null,
              ),
            ],
          ),
        ),

        // 2. Options Card (Duplicate Bill Handling + Stock Deduction Safety Switch)
        Container(
          margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _strategyTile(
                      strategy: SalesImportConflictStrategy.skipExisting,
                      isSelected: conflictStrategy ==
                          SalesImportConflictStrategy.skipExisting,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      border: border,
                      onTap: () => onConflictChanged(
                          SalesImportConflictStrategy.skipExisting),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _strategyTile(
                      strategy: SalesImportConflictStrategy.renameDuplicate,
                      isSelected: conflictStrategy ==
                          SalesImportConflictStrategy.renameDuplicate,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      border: border,
                      onTap: () => onConflictChanged(
                          SalesImportConflictStrategy.renameDuplicate),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: (deductStock
                          ? const Color(0xFFF59E0B)
                          : AppTheme.primaryGreen)
                      .withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (deductStock
                            ? const Color(0xFFF59E0B)
                            : AppTheme.primaryGreen)
                        .withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      deductStock
                          ? Icons.inventory_rounded
                          : Icons.history_rounded,
                      size: 18,
                      color: deductStock
                          ? const Color(0xFFF59E0B)
                          : AppTheme.primaryGreen,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            posL10n.salesCsvDeductStockTitle,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                          Text(
                            posL10n.salesCsvDeductStockSubtitle,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: deductStock,
                      activeThumbColor: const Color(0xFFF59E0B),
                      onChanged: onDeductStockChanged,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // 3. Search Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: TextField(
            onChanged: onSearchChanged,
            style: TextStyle(color: textPrimary, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search bill number, customer, or item...',
              hintStyle: TextStyle(color: textSecondary, fontSize: 13),
              prefixIcon:
                  Icon(Icons.search_rounded, size: 18, color: textSecondary),
              filled: true,
              fillColor: cardBg,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: border),
              ),
            ),
          ),
        ),

        // 4. Grouped Bills Preview List
        Expanded(
          child: filteredBills.isEmpty
              ? Center(
                  child: Text(
                    previewData.errorCount > 0 && validBillsCount == 0
                        ? 'All ${previewData.errorCount} CSV rows have validation errors.'
                        : 'No matching bills found.',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: textSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  itemCount: filteredBills.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final group = filteredBills[index];
                    final unmatchedInBill = group.rows
                        .where((r) => r.matchedProduct == null)
                        .length;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: group.isDuplicateInDb
                              ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
                              : border,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryGreen
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.receipt_long_rounded,
                                size: 18, color: AppTheme.primaryGreen),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      group.billNumber,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: textPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryGreen
                                            .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        group.sale.paymentMethod.toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.primaryGreen,
                                        ),
                                      ),
                                    ),
                                    if (group.isDuplicateInDb) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF59E0B)
                                              .withValues(alpha: 0.15),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          conflictStrategy ==
                                                  SalesImportConflictStrategy
                                                      .skipExisting
                                              ? 'WILL SKIP (EXISTS)'
                                              : 'RENAME (-DUP)',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFF59E0B),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${group.rows.length} item${group.rows.length == 1 ? '' : 's'}'
                                  '${group.sale.customerName != null ? ' • ${group.sale.customerName}' : ''}'
                                  '${unmatchedInBill > 0 ? ' • $unmatchedInBill historical/unlinked' : ''}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11,
                                    color: textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                Formatters.currency(group.sale.total),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryGreen,
                                ),
                              ),
                              Text(
                                '${group.sale.createdAt.year}-${group.sale.createdAt.month.toString().padLeft(2, '0')}-${group.sale.createdAt.day.toString().padLeft(2, '0')}',
                                style: TextStyle(
                                    fontSize: 11, color: textSecondary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),

        // 5. Bottom Action Bar
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            border: Border(top: BorderSide(color: border)),
          ),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Remap'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: validBillsCount == 0 ? null : onStartImport,
                icon: const Icon(Icons.bolt_rounded, size: 18),
                label: Text(
                    'Import $validBillsCount Bill${validBillsCount == 1 ? '' : 's'}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static Widget buildImportingStep({
    required CsvImportProgress? progress,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final pct = progress?.progress ?? 0.0;
    final processed = progress?.processed ?? 0;
    final total = progress?.total ?? 0;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 110,
                  height: 110,
                  child: CircularProgressIndicator(
                    value: pct,
                    strokeWidth: 8,
                    backgroundColor: border,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        AppTheme.primaryGreen),
                  ),
                ),
                Text(
                  '${(pct * 100).toInt()}%',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Text(
              'Importing Sales Bills...',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Processing $processed of $total bills',
              style: TextStyle(fontSize: 14, color: textSecondary),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: border),
              ),
              child: Text(
                progress?.currentName ?? 'Starting sales transaction...',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget buildSummaryStep({
    required BuildContext context,
    required PosL10n posL10n,
    required SalesCsvImportSummary summary,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_circle_rounded,
              size: 56,
              color: Color(0xFF10B981),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Sales Import Completed!',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Imported ${summary.billsImported} bills (${summary.itemsImported} line items) in ${summary.duration.inSeconds}.${(summary.duration.inMilliseconds % 1000).toString().padLeft(3, '0')}s',
            style: TextStyle(fontSize: 13, color: textSecondary),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _summaryCard(
                  title: 'Bills Imported',
                  count: summary.billsImported,
                  color: const Color(0xFF10B981),
                  icon: Icons.receipt_long_rounded,
                  cardBg: cardBg,
                  border: border,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _summaryCard(
                  title: 'Items Linked/Saved',
                  count: summary.itemsImported,
                  color: const Color(0xFF3B82F6),
                  icon: Icons.shopping_bag_outlined,
                  cardBg: cardBg,
                  border: border,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _summaryCard(
                  title: 'Skipped / Failed',
                  count: summary.billsSkipped + summary.failed,
                  color: const Color(0xFFF59E0B),
                  icon: Icons.skip_next_rounded,
                  cardBg: cardBg,
                  border: border,
                ),
              ),
            ],
          ),
          if (summary.errorMessages.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.errorRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: AppTheme.errorRed.withValues(alpha: 0.3)),
              ),
              child: Text(
                summary.errorMessages.take(3).join('\n'),
                style: const TextStyle(color: AppTheme.errorRed, fontSize: 12),
              ),
            ),
          ],
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.receipt_long_rounded, size: 20),
              label: Text(posL10n.viewImportedSales),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _kpiPill({
    required String label,
    required String value,
    required Color color,
    required bool isSelected,
    required VoidCallback? onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isSelected ? 0.18 : 0.09),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? color : color.withValues(alpha: 0.3),
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(fontSize: 11, color: color.withValues(alpha: 0.9)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _strategyTile({
    required SalesImportConflictStrategy strategy,
    required bool isSelected,
    required Color textPrimary,
    required Color textSecondary,
    required Color border,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primaryGreen.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppTheme.primaryGreen : border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strategy.title,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isSelected ? AppTheme.primaryGreen : textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              strategy.subtitle,
              style: TextStyle(fontSize: 10.5, color: textSecondary),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  static Widget _summaryCard({
    required String title,
    required int count,
    required Color color,
    required IconData icon,
    required Color cardBg,
    required Color border,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 8),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: GoogleFonts.plusJakartaSans(fontSize: 11, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
