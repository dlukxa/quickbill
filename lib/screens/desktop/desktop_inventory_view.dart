import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/export_service.dart';
import '../../services/sinhala_search_service.dart';
import '../../widgets/sinhala_input_field.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../../widgets/inventory/barcode_label_print_dialog.dart';
import '../../widgets/inventory/bulk_stock_adjustment_dialog.dart';
import '../../widgets/inventory/low_stock_order_dialog.dart';
import '../../widgets/inventory/smart_reorder_predictor_dialog.dart';
import '../../widgets/inventory/expiry_clearance_dialog.dart';
import '../../widgets/inventory/stock_take_audit_dialog.dart';
import '../../widgets/inventory/dead_stock_report_dialog.dart';
import '../../widgets/inventory/zero_stock_cleanup_dialog.dart';
import '../../widgets/inventory/stock_wastage_dialog.dart';
import '../../widgets/inventory/bulk_price_update_dialog.dart';
import '../../widgets/inventory/item_stock_ledger_dialog.dart';
import '../../widgets/inventory/min_stock_settings_dialog.dart';
import '../../widgets/inventory/excel_inventory_table.dart';
import '../../widgets/pos/owner_pin_dialog.dart';
import '../stock/add_product_screen.dart';
import '../stock/product_price_manager_screen.dart';
import '../stock/archived_products_screen.dart';
import '../../providers/expiry_provider.dart';
import '../inventory/expiry_management_screen.dart';
import '../stock/csv_import_wizard_sheet.dart';
import '../../utils/l10n_extensions.dart';

class DesktopInventoryView extends ConsumerStatefulWidget {
  const DesktopInventoryView({super.key});

  @override
  ConsumerState<DesktopInventoryView> createState() =>
      _DesktopInventoryViewState();
}

class _DesktopInventoryViewState extends ConsumerState<DesktopInventoryView> {
  String _searchQuery = '';
  Timer? _searchDebounce;
  bool _isExcelEditMode = false;
  List<Product>? _cachedProducts;
  final _searchController = TextEditingController();
  final _searchSinhalaFormatter = SinhalaInputFormatter(enabled: false);
  String _statusFilter = 'all'; // 'all', 'low', 'out'
  String? _selectedCategory;

  // Memoized stats & filtered-list caches to avoid re-scanning 4,500+ products every rebuild
  List<Product>? _statsSource;
  List<Product> _activeProductsCache = const [];
  List<Product> _lowStockCache = const [];
  List<Product> _outOfStockCache = const [];
  double _totalValuationCache = 0.0;
  List<String> _sortedCategoriesCache = const [];

  List<Product>? _filterSource;
  String _filterStatusKey = '';
  String? _filterCategoryKey;
  String _filterQueryKey = '';
  String _filterSortColKey = '';
  bool _filterSortAscKey = true;
  List<Product> _displayedCache = const [];

  // Selection state for bulk operations
  final Set<int> _selectedProductIds = {};

  // Sorting state
  String _sortColumn = 'name';
  bool _sortAscending = true;

  // Pagination state
  int _currentPage = 1;
  int _pageSize = 50; // 25, 50, 100, or -1 for All

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _openAddProduct([Product? product]) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddProductScreen(product: product),
      ),
    );
  }

  void _openBulkAdjust(List<Product> allProducts) async {
    final selected = allProducts
        .where((p) => p.id != null && _selectedProductIds.contains(p.id))
        .toList();

    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least one product first')),
      );
      return;
    }

    final res = await BulkStockAdjustmentDialog.show(
      context,
      selectedProducts: selected,
    );

    if (res == true) {
      ref.invalidate(productsProvider);
      setState(() => _selectedProductIds.clear());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Successfully updated ${selected.length} products'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    }
  }

  Future<void> _bulkArchive(List<Product> allProducts) async {
    final selected = allProducts
        .where((p) => p.id != null && _selectedProductIds.contains(p.id))
        .toList();

    if (selected.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Archive Selected Products'),
        content: Text(
          'Are you sure you want to archive ${selected.length} selected products? They will be hidden from billing.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Archive All'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final productActions = ref.read(productActionsProvider);
      final ids = selected.map((p) => p.id).whereType<int>().toList();
      await productActions.bulkArchiveProducts(ids);
      setState(() => _selectedProductIds.clear());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archived ${selected.length} products')),
        );
      }
    }
  }

  List<Product> _sortProducts(List<Product> list) {
    final sorted = List<Product>.from(list);
    sorted.sort((a, b) {
      int cmp = 0;
      switch (_sortColumn) {
        case 'name':
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case 'nameSinhala':
          final sA = a.nameSinhala ?? '';
          final sB = b.nameSinhala ?? '';
          cmp = sA.compareTo(sB);
          break;
        case 'barcode':
          final bA = a.baseBarcode ?? '';
          final bB = b.baseBarcode ?? '';
          cmp = bA.compareTo(bB);
          break;
        case 'category':
          final cA = a.category ?? '';
          final cB = b.category ?? '';
          cmp = cA.compareTo(cB);
          break;
        case 'stock':
          cmp = a.calculatedStock.compareTo(b.calculatedStock);
          break;
        case 'minStock':
          cmp = a.minStock.compareTo(b.minStock);
          break;
        case 'costPrice':
          final cA = a.costPrice ?? 0.0;
          final cB = b.costPrice ?? 0.0;
          cmp = cA.compareTo(cB);
          break;
        case 'price':
          cmp = a.price.compareTo(b.price);
          break;
        default:
          cmp = a.name.compareTo(b.name);
      }
      return _sortAscending ? cmp : -cmp;
    });
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final isDark = settings.isDarkMode;
    final productsAsync = ref.watch(productsProvider);
    final expirySummary = ref.watch(expirySummaryProvider);
    final alertCount = expirySummary.totalExpiredProducts + expirySummary.expiringSoonProducts;

    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    final liveProducts = productsAsync.valueOrNull;
    if (liveProducts != null) {
      _cachedProducts = liveProducts;
    }
    final resolvedProducts = liveProducts ?? _cachedProducts;

    return Container(
      color: bg,
      child: resolvedProducts == null
          ? (productsAsync.hasError
              ? Center(
                  child: Text('Error loading inventory: ${productsAsync.error}'))
              : const Center(child: CircularProgressIndicator()))
          : Builder(
              builder: (context) {
                final allProducts = resolvedProducts;
          if (!identical(_statsSource, allProducts)) {
            _statsSource = allProducts;
            final active = <Product>[];
            final low = <Product>[];
            final out = <Product>[];
            final cats = <String>{};
            double valuation = 0.0;

            for (final p in allProducts) {
              if (p.deleted == true) continue;
              active.add(p);
              if (p.category != null && p.category!.trim().isNotEmpty) {
                cats.add(p.category!.trim());
              }
              if (p.type == 'product') {
                final st = p.calculatedStock;
                if (st <= 0) {
                  out.add(p);
                } else if (st < p.minStock) {
                  low.add(p);
                }
                valuation += st * (p.costPrice ?? 0.0);
              }
            }
            _activeProductsCache = active;
            _lowStockCache = low;
            _outOfStockCache = out;
            _totalValuationCache = valuation;
            _sortedCategoriesCache = cats.toList()..sort();
          }

          final activeProducts = _activeProductsCache;
          final totalCount = activeProducts.length;
          final lowStockList = _lowStockCache;
          final outOfStockList = _outOfStockCache;
          final totalValuation = _totalValuationCache;
          final sortedCategories = _sortedCategoriesCache;

          final trimmedQuery = _searchQuery.trim();
          final filterDirty = !identical(_filterSource, allProducts) ||
              _filterStatusKey != _statusFilter ||
              _filterCategoryKey != _selectedCategory ||
              _filterQueryKey != trimmedQuery ||
              _filterSortColKey != _sortColumn ||
              _filterSortAscKey != _sortAscending;

          if (filterDirty) {
            List<Product> filtered = activeProducts;
            if (_statusFilter == 'low') {
              filtered = lowStockList;
            } else if (_statusFilter == 'out') {
              filtered = outOfStockList;
            }

            if (_selectedCategory != null) {
              filtered = filtered
                  .where((p) => p.category == _selectedCategory)
                  .toList();
            }

            if (trimmedQuery.isNotEmpty) {
              filtered =
                  SinhalaSearchService.filterAndRank(filtered, trimmedQuery);
            }

            _displayedCache = _sortProducts(filtered);
            _filterSource = allProducts;
            _filterStatusKey = _statusFilter;
            _filterCategoryKey = _selectedCategory;
            _filterQueryKey = trimmedQuery;
            _filterSortColKey = _sortColumn;
            _filterSortAscKey = _sortAscending;
          }

          final displayed = _displayedCache;

          // Pagination
          final totalFiltered = displayed.length;
          final effectivePageSize =
              _pageSize == -1 ? totalFiltered : _pageSize;
          final totalPages = effectivePageSize > 0
              ? (totalFiltered / effectivePageSize).ceil().clamp(1, 9999)
              : 1;
          final clampedPage = _currentPage.clamp(1, totalPages);

          final startIndex = (clampedPage - 1) * effectivePageSize;
          final endIndex = (startIndex + effectivePageSize) > totalFiltered
              ? totalFiltered
              : (startIndex + effectivePageSize);

          final pageItems = (startIndex < totalFiltered)
              ? displayed.sublist(startIndex, endIndex)
              : <Product>[];

          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Top Header & Actions ──
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            runSpacing: 4,
                            children: [
                              Text(
                                posL10n.inventoryCatalog,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                ),
                              ),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.table_chart_rounded,
                                        size: 14,
                                        color: AppTheme.primaryGreen,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        posL10n.isSi
                                            ? 'Excel සංස්කරණ ප්‍රකාරය'
                                            : 'Excel Edit Mode',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryGreen,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            posL10n.isSi
                                ? 'ඕනෑම කොටුවක් click කර වෙනස් කරන්න. Enter ඔබා save කර පහළට යන්න, Tab ඔබා දකුණට යන්න.'
                                : 'Click any cell to edit inline. Press Enter to save and move down, Tab to move across.',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Flexible(
                      flex: 3,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                              if (_selectedProductIds.isNotEmpty)
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.tune_rounded, size: 16),
                                  label: Text('Bulk Adjust (${_selectedProductIds.length})'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryGreen,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  onPressed: () => _openBulkAdjust(activeProducts),
                                ),
                              OutlinedButton.icon(
                                icon: Badge(
                                  isLabelVisible: alertCount > 0,
                                  backgroundColor: expirySummary.totalExpiredProducts > 0
                                      ? AppTheme.errorRed
                                      : const Color(0xFFF59E0B),
                                  label: Text(
                                    '$alertCount',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.event_busy_rounded,
                                    size: 16,
                                    color: alertCount > 0
                                        ? (expirySummary.totalExpiredProducts > 0
                                            ? AppTheme.errorRed
                                            : const Color(0xFFF59E0B))
                                        : null,
                                  ),
                                ),
                                label: Text(posL10n.isSi
                                    ? 'කල් ඉකුත්වීම්'
                                    : 'Expiry Alerts'),
                                style: alertCount > 0
                                    ? OutlinedButton.styleFrom(
                                        side: BorderSide(
                                          color: (expirySummary.totalExpiredProducts > 0
                                                  ? AppTheme.errorRed
                                                  : const Color(0xFFF59E0B))
                                              .withValues(alpha: 0.5),
                                        ),
                                        foregroundColor: expirySummary.totalExpiredProducts > 0
                                            ? AppTheme.errorRed
                                            : const Color(0xFFF59E0B),
                                      )
                                    : null,
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ExpiryManagementScreen(),
                                  ),
                                ),
                              ),
                              // Consolidated Inventory Tools dropdown (no horizontal scroll!)
                              PopupMenuButton<String>(
                                tooltip: posL10n.isSi ? 'තොග මෙවලම්' : 'Inventory Tools',
                                offset: const Offset(0, 42),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                onSelected: (val) async {
                                  switch (val) {
                                    case 'smart_reorder':
                                      await SmartReorderPredictorDialog.show(context);
                                      break;
                                    case 'prices_units':
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => const ProductPriceManagerScreen(),
                                        ),
                                      );
                                      break;
                                    case 'archived':
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => const ArchivedProductsScreen(),
                                        ),
                                      );
                                      break;
                                    case 'audit':
                                      await StockTakeAuditDialog.show(context, activeProducts);
                                      break;
                                    case 'expiry_clearance':
                                      await ExpiryClearanceDialog.show(context, activeProducts);
                                      break;
                                    case 'dead_stock':
                                      await DeadStockReportDialog.show(context, activeProducts);
                                      break;
                                    case 'zero_cleanup':
                                      await ZeroStockCleanupDialog.show(context, activeProducts);
                                      break;
                                    case 'wastage':
                                      await StockWastageDialog.show(context, activeProducts);
                                      break;
                                    case 'bulk_price':
                                      await BulkPriceUpdateDialog.show(context, activeProducts);
                                      break;
                                    case 'stock_ledger':
                                      await ItemStockLedgerDialog.show(context, activeProducts);
                                      break;
                                    case 'order_list':
                                      await LowStockOrderDialog.show(context);
                                      break;
                                    case 'min_stock':
                                      await MinStockSettingsDialog.show(
                                        context,
                                        lowStockCount: lowStockList.length,
                                        onViewLowStock: () => setState(() {
                                          _statusFilter = 'low';
                                          _currentPage = 1;
                                        }),
                                      );
                                      break;
                                    case 'stickers':
                                      final allProds = ref.read(productsProvider).valueOrNull ?? const <Product>[];
                                      if (allProds.isEmpty) return;
                                      final picked = await showDialog<Product>(
                                        context: context,
                                        builder: (ctx) {
                                          String q = '';
                                          return StatefulBuilder(
                                            builder: (ctx, setModalState) {
                                              final filtered = q.isEmpty
                                                  ? allProds.take(40).toList()
                                                  : allProds
                                                      .where((p) =>
                                                          p.name.toLowerCase().contains(q) ||
                                                          (p.baseBarcode?.toLowerCase().contains(q) ?? false) ||
                                                          (p.nameSinhala?.toLowerCase().contains(q) ?? false))
                                                      .take(40)
                                                      .toList();
                                              return AlertDialog(
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                                title: const Text('Select Product for Barcode Labels'),
                                                content: SizedBox(
                                                  width: 420,
                                                  height: 400,
                                                  child: Column(
                                                    children: [
                                                      TextField(
                                                        autofocus: true,
                                                        onChanged: (v) => setModalState(() => q = v.trim().toLowerCase()),
                                                        decoration: const InputDecoration(
                                                          hintText: 'Search product name or barcode...',
                                                          prefixIcon: Icon(Icons.search_rounded),
                                                          border: OutlineInputBorder(),
                                                          isDense: true,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 10),
                                                      Expanded(
                                                        child: ListView.builder(
                                                          itemCount: filtered.length,
                                                          itemBuilder: (_, idx) {
                                                            final p = filtered[idx];
                                                            return ListTile(
                                                              dense: true,
                                                              title: Text(p.sinhalaOrName),
                                                              subtitle: Text('${p.baseBarcode ?? 'Auto'} • ${Formatters.currency(p.price)}'),
                                                              trailing: const Icon(Icons.qr_code_2_rounded, size: 18),
                                                              onTap: () => Navigator.pop(ctx, p),
                                                            );
                                                          },
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          );
                                        },
                                      );
                                      if (picked != null && context.mounted) {
                                        await BarcodeLabelPrintDialog.show(context, picked);
                                      }
                                      break;
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'smart_reorder',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.primaryGreen),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi
                                                ? 'Smart තොග අනාවැකිය (Reorder & Expire)'
                                                : 'Smart Stock Predictor & Expiry',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'prices_units',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.price_change_outlined, size: 18, color: Colors.teal),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.pricesAndUnits,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'archived',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.archive_outlined, size: 18, color: Colors.amber),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'සංරක්ෂිත භාණ්ඩ (Archived)' : posL10n.archived,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'audit',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.fact_check_outlined, size: 18, color: AppTheme.primaryBlue),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'තොග ගණන් කිරීම (Audit)' : 'Fast Stock Take / Audit',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'expiry_clearance',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.event_busy_rounded, size: 18, color: Colors.orange),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'කල් ඉකුත් වන භාණ්ඩ (Clearance)' : 'Expiry Watchlist & Clearance',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'dead_stock',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.hourglass_empty_rounded, size: 18, color: Colors.purpleAccent),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'නොවිකිණෙන බඩු (Dead Stock)' : 'Dead Stock Report',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'zero_cleanup',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.archive_rounded, size: 18, color: Colors.orange),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? '0-තොග Archive කරන්න' : 'Clean Up 0-Stock Items',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'wastage',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.broken_image_outlined, size: 18, color: Colors.redAccent),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'හානි / නාස්ති සටහන් (Wastage)' : 'Damaged / Wastage Log',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'bulk_price',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.price_change_rounded, size: 18, color: AppTheme.primaryGreen),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'එකපාර මිල වෙනස් (Bulk Price)' : 'Bulk Price Update',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'stock_ledger',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.history_rounded, size: 18, color: AppTheme.primaryBlue),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'භාණ්ඩ තොග ඉතිහාසය (Ledger)' : 'Item Stock Card / Ledger',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'order_list',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.local_shipping_outlined, size: 18, color: AppTheme.primaryGreen),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'සැපයුම්කරු Order List' : 'Low-Stock Order List',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'stickers',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.qr_code_2_rounded, size: 18),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.isSi ? 'බාර්කෝඩ් ස්ටිකර් (Stickers)' : 'Print Barcode Labels',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'min_stock',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.notifications_active_outlined, size: 18, color: Color(0xFFF59E0B)),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            posL10n.minStockAlertsBtn,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (lowStockList.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF59E0B),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              '${lowStockList.length}',
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.handyman_rounded, size: 16),
                                      const SizedBox(width: 6),
                                      Text(
                                        posL10n.isSi ? 'තොග මෙවලම්' : 'Tools',
                                        style: GoogleFonts.notoSansSinhala(fontSize: 12.5, fontWeight: FontWeight.w700),
                                      ),
                                      if (lowStockList.isNotEmpty) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF59E0B),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            '${lowStockList.length}',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(width: 2),
                                      const Icon(Icons.arrow_drop_down_rounded, size: 18),
                                    ],
                                  ),
                                ),
                              ),
                              // Compact CSV Import/Export dropdown
                              PopupMenuButton<String>(
                                tooltip: 'CSV Import / Export',
                                offset: const Offset(0, 42),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                onSelected: (val) async {
                                  if (val == 'export') {
                                    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
                                    try {
                                      await ExportService.instance.exportProducts(branchId);
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Full Inventory CSV (with batches & expiry dates) exported!'),
                                            backgroundColor: AppTheme.primaryGreen,
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text('Export failed: $e'),
                                            backgroundColor: Colors.redAccent,
                                          ),
                                        );
                                      }
                                    }
                                  } else if (val == 'import') {
                                    CsvImportWizardSheet.show(context);
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'export',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.file_download_outlined, size: 18, color: AppTheme.primaryGreen),
                                        const SizedBox(width: 10),
                                        Text(posL10n.isSi ? 'Export CSV (තොග බාගන්න)' : 'Export CSV'),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'import',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.file_upload_outlined, size: 18, color: AppTheme.primaryBlue),
                                        const SizedBox(width: 10),
                                        Text(posL10n.isSi ? 'Import CSV (තොග ඇතුළත් කරන්න)' : 'Import CSV'),
                                      ],
                                    ),
                                  ),
                                ],
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.table_chart_outlined, size: 16),
                                      const SizedBox(width: 5),
                                      Text(
                                        'CSV',
                                        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(Icons.arrow_drop_down_rounded, size: 18),
                                    ],
                                  ),
                                ),
                              ),
                              ElevatedButton.icon(
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: Text(posL10n.newProduct),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () => _openAddProduct(),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),

                // ── KPI Summary Cards ──
                Row(
                  children: [
                    Expanded(
                      child: _buildMetricCard(
                        title: posL10n.totalItems,
                        value: totalCount.toString(),
                        subtitle: posL10n.isSi ? 'ක්‍රියාකාරී භාණ්ඩ' : 'Active SKUs',
                        color: AppTheme.primaryBlue,
                        cardBg: cardBg,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildMetricCard(
                        title: posL10n.lowStockAlert,
                        value: lowStockList.length.toString(),
                        subtitle: posL10n.isSi
                            ? 'අවම සීමාවට වඩා අඩුයි'
                            : 'Below reorder threshold',
                        color: Colors.amber.shade700,
                        cardBg: cardBg,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildMetricCard(
                        title: posL10n.outOfStockBadge,
                        value: outOfStockList.length.toString(),
                        subtitle: posL10n.isSi
                            ? 'වහාම තොග ගෙන ආ යුතුයි'
                            : 'Needs immediate restock',
                        color: AppTheme.errorRed,
                        cardBg: cardBg,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _buildMetricCard(
                        title: posL10n.totalValuation,
                        value: (ref.watch(settingsProvider).hideCostPriceFromCashier &&
                                isCurrentStaffCashier(ref))
                            ? '•••'
                            : Formatters.currency(totalValuation),
                        subtitle: (ref.watch(settingsProvider).hideCostPriceFromCashier &&
                                isCurrentStaffCashier(ref))
                            ? (posL10n.isSi ? 'කැෂියර් සඳහා සඟවා ඇත' : 'Hidden for cashier role')
                            : (posL10n.isSi ? 'ගත් මිල අනුව මුළු වටිනාකම' : 'Inventory valuation at cost'),
                        color: AppTheme.primaryGreen,
                        cardBg: cardBg,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── Search & Filter Controls ──
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border),
                  ),
                  child: Row(
                    children: [
                      // Search Input
                      Expanded(
                        flex: 4,
                        child: TextField(
                          controller: _searchController,
                          inputFormatters: [_searchSinhalaFormatter],
                          onChanged: (val) {
                            _searchDebounce?.cancel();
                            if (val.trim().isEmpty) {
                              if (_searchQuery.isNotEmpty || _currentPage != 1) {
                                setState(() {
                                  _searchQuery = '';
                                  _currentPage = 1;
                                });
                              }
                            } else {
                              _searchDebounce = Timer(const Duration(milliseconds: 120), () {
                                if (mounted && _searchQuery != val) {
                                  setState(() {
                                    _searchQuery = val;
                                    _currentPage = 1;
                                  });
                                }
                              });
                            }
                          },
                          decoration: InputDecoration(
                            hintText: posL10n.isSi
                                ? 'නම හෝ Barcode මගින් සොයන්න (Singlish වලින්ද පුළුවන්)...'
                                : 'Search by Name or Barcode (Singlish supported)...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 20),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  waitDuration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  message: singlishTypingGuideTooltip(
                                    isSinhalaMode: _searchSinhalaFormatter.enabled,
                                  ),
                                  child: InkWell(
                                    onTap: () => setState(() {
                                      _searchSinhalaFormatter.enabled =
                                          !_searchSinhalaFormatter.enabled;
                                    }),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      margin: const EdgeInsets.only(right: 6),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _searchSinhalaFormatter.enabled
                                            ? Colors.teal.withValues(alpha: 0.15)
                                            : Colors.grey.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _searchSinhalaFormatter.enabled
                                              ? Colors.teal
                                              : Colors.grey.shade400,
                                        ),
                                      ),
                                      child: Text(
                                        _searchSinhalaFormatter.enabled ? 'සිං' : 'EN',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: _searchSinhalaFormatter.enabled
                                              ? Colors.teal.shade800
                                              : Colors.grey.shade700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_searchQuery.isNotEmpty)
                                  IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 18),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {
                                        _searchQuery = '';
                                        _currentPage = 1;
                                      });
                                    },
                                  ),
                              ],
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _isExcelEditMode = !_isExcelEditMode),
                        icon: Icon(
                          _isExcelEditMode ? Icons.edit_outlined : Icons.visibility_outlined,
                          size: 18,
                        ),
                        label: Text(
                          posL10n.isSi
                              ? (_isExcelEditMode ? 'Edit කරන්න' : 'බලන්න පමණයි')
                              : (_isExcelEditMode ? 'Edit Mode' : 'View Only'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => _showInventoryGuideDialog(context, posL10n.isSi),
                        icon: const Icon(Icons.help_outline_rounded, size: 18, color: AppTheme.primaryBlue),
                        label: Text(posL10n.isSi ? 'උදව් / Guide' : 'Guide'),
                      ),
                      const SizedBox(width: 12),

                      // Category Dropdown
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String?>(
                          value: _selectedCategory,
                          isDense: true,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: posL10n.categoryCol,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(posL10n.allItems),
                            ),
                            ...sortedCategories.map((c) => DropdownMenuItem<String?>(
                                  value: c,
                                  child: Text(
                                    context.getLocalizedCategory(c),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                )),
                          ],
                          onChanged: (val) => setState(() {
                            _selectedCategory = val;
                            _currentPage = 1;
                          }),
                        ),
                      ),
                      const SizedBox(width: 12),

                      // Status Segmented Filter
                      Expanded(
                        flex: 3,
                        child: SegmentedButton<String>(
                          segments: [
                            ButtonSegment(
                              value: 'all',
                              label: Text(
                                posL10n.allItems,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ButtonSegment(
                              value: 'low',
                              label: Text(
                                '${posL10n.lowStock} (${lowStockList.length})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            ButtonSegment(
                              value: 'out',
                              label: Text(
                                '${posL10n.outOfStock} (${outOfStockList.length})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          selected: {_statusFilter},
                          onSelectionChanged: (set) => setState(() {
                            _statusFilter = set.first;
                            _currentPage = 1;
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── Bulk Actions Floating Bar ──
                if (_selectedProductIds.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.primaryBlue.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_outline_rounded,
                          color: AppTheme.primaryBlue,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          posL10n.isSi
                              ? 'භාණ්ඩ ${_selectedProductIds.length} ක් තෝරා ඇත'
                              : '${_selectedProductIds.length} products selected',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold,
                            color: textPrimary,
                          ),
                        ),
                        const Spacer(),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: Text(posL10n.isSi
                              ? 'තොග වෙනස් කරන්න (+/-)'
                              : 'Adjust Stock (+/-)'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          onPressed: () => _openBulkAdjust(activeProducts),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.archive_outlined, size: 16),
                          label: Text(posL10n.isSi
                              ? 'තෝරාගත් ඒවා ඉවත් කරන්න'
                              : 'Archive Selected'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.errorRed,
                            side: const BorderSide(color: AppTheme.errorRed),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          onPressed: () => _bulkArchive(activeProducts),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () =>
                              setState(() => _selectedProductIds.clear()),
                          child: Text(posL10n.isSi
                              ? 'තේරීම් ඉවත් කරන්න'
                              : 'Deselect All'),
                        ),
                      ],
                    ),
                  ),

                // ── Excel Data Table Viewport ──
                Expanded(
                  child: displayed.isEmpty
                      ? Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: border),
                          ),
                          padding: const EdgeInsets.all(48),
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.inventory_2_outlined,
                                  size: 48,
                                  color: textSecondary,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _searchQuery.isNotEmpty
                                      ? 'No products match "$_searchQuery"'
                                      : posL10n.noProductsFound,
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    color: textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: Text(posL10n.newProduct),
                                  onPressed: () => _openAddProduct(),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ExcelInventoryTable(
                          isReadOnly: !_isExcelEditMode,
                          products: pageItems,
                          selectedProductIds: _selectedProductIds,
                          onSelectionChanged: (set) =>
                              setState(() => _selectedProductIds..clear()..addAll(set)),
                          sortColumn: _sortColumn,
                          sortAscending: _sortAscending,
                          onSort: (col, asc) => setState(() {
                            _sortColumn = col;
                            _sortAscending = asc;
                          }),
                          onRefresh: () => ref.invalidate(productsProvider),
                        ),
                ),

                // ── Pagination & Summary Footer ──
                if (displayed.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      children: [
                        Text(
                          posL10n.isSi
                              ? 'මුළු භාණ්ඩ $totalFiltered න් ${startIndex + 1}–$endIndex පෙන්වයි'
                              : 'Showing ${startIndex + 1}–$endIndex of $totalFiltered products',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),

                        // Page size selector
                        Text(
                          posL10n.isSi ? 'පිටුවකට පේළි:' : 'Rows per page:',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        DropdownButton<int>(
                          value: _pageSize,
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          items: [
                            const DropdownMenuItem(value: 25, child: Text('25')),
                            const DropdownMenuItem(value: 50, child: Text('50')),
                            const DropdownMenuItem(value: 100, child: Text('100')),
                            DropdownMenuItem(
                                value: -1,
                                child: Text(posL10n.isSi ? 'සියල්ල' : 'All')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _pageSize = val;
                                _currentPage = 1;
                              });
                            }
                          },
                        ),
                        const SizedBox(width: 20),

                        // Page Navigation buttons
                        IconButton(
                          icon: const Icon(Icons.first_page_rounded, size: 18),
                          onPressed: clampedPage > 1
                              ? () => setState(() => _currentPage = 1)
                              : null,
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          onPressed: clampedPage > 1
                              ? () => setState(() => _currentPage = clampedPage - 1)
                              : null,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            posL10n.isSi
                                ? 'පිටුව $clampedPage / $totalPages'
                                : 'Page $clampedPage of $totalPages',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right_rounded, size: 20),
                          onPressed: clampedPage < totalPages
                              ? () => setState(() => _currentPage = clampedPage + 1)
                              : null,
                        ),
                        IconButton(
                          icon: const Icon(Icons.last_page_rounded, size: 18),
                          onPressed: clampedPage < totalPages
                              ? () => setState(() => _currentPage = totalPages)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
              },
            ),
    );
  }

  void _showInventoryGuideDialog(BuildContext context, bool isSi) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.menu_book_rounded, color: AppTheme.primaryBlue),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isSi
                    ? 'තොග කළමනාකරණය (Excel View) — සරල උපදෙස්'
                    : 'Inventory & Excel View — Quick Guide',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _guideStep(
                  icon: Icons.edit_outlined,
                  color: AppTheme.primaryBlue,
                  title: isSi
                      ? '1. Excel වගේ කෙලින්ම Edit කිරීම'
                      : '1. Inline Excel Editing',
                  body: isSi
                      ? 'මුලින්ම "Edit කරන්න" button එක ON කරන්න. ඊටපසු නම, මිල හෝ Stock කොටුව click කරලා අගය වෙනස් කර Enter ඔබන්න (ස්වයංක්‍රීයව Save වේ). Tab ඔබලා ඊළඟ කොටුවට යන්න.'
                      : 'Turn ON "Edit Mode". Click any cell (Name, Price, Stock), type the new value, and press Enter to auto-save. Press Tab to move to the next cell.',
                ),
                const SizedBox(height: 12),
                _guideStep(
                  icon: Icons.add_box_rounded,
                  color: AppTheme.primaryGreen,
                  title: isSi
                      ? '2. තොග (Stock) වැඩි කරද්දී'
                      : '2. Increasing Stock Quantity',
                  body: isSi
                      ? 'Stock ගණන කලින්ට වඩා වැඩි කළොත් "අලුතින් තොග එකතු කිරීමක්ද, නැතිනම් ගණන් නිවැරදි කිරීමක්ද?" කියා අසයි — එවිට වාර්තා නිවැරදිව සටහන් වේ.'
                      : 'When increasing stock, QuickBill asks whether it is a New Restock or a Count Correction so reports stay accurate.',
                ),
                const SizedBox(height: 12),
                _guideStep(
                  icon: Icons.price_change_rounded,
                  color: Colors.orange,
                  title: isSi
                      ? '3. මිල වෙනස් කරද්දී (Batch ක්‍රමය)'
                      : '3. Changing Cost / Selling Price',
                  body: isSi
                      ? 'දැනට තොග ඉතිරිව ඇති භාණ්ඩයක මිල වෙනස් කළොත්, පරණ තොගය පරණ මිලටම තබා අලුත් මිලට නව Batch එකක් හදන්නත්, නැතිනම් සියල්ලටම අලුත් මිල දාන්නත් පුළුවන්.'
                      : 'If stock remains, you can preserve old stock at the old price and create a New Batch at the new price, or update all stock.',
                ),
                const SizedBox(height: 12),
                _guideStep(
                  icon: Icons.layers_rounded,
                  color: Colors.purple,
                  title: isSi
                      ? '4. Batches බැලීම සහ වෙනස් කිරීම'
                      : '4. Viewing & Editing Batches',
                  body: isSi
                      ? 'භාණ්ඩ නම ළඟ ඇති "N Batches ▸" click කළ විට පරණ හා අලුත් Batches සියල්ල වෙන වෙනම පහළින් පෙන්වයි. ඕනෑම Batch එකක Stock හෝ මිල click කර edit කළ හැක.'
                      : 'Click "N Batches ▸" next to a product name to expand all individual batches aligned below and click any batch cell to edit.',
                ),
                const SizedBox(height: 12),
                _guideStep(
                  icon: Icons.search_rounded,
                  color: Colors.teal,
                  title: isSi
                      ? '5. Singlish වලින් ඉක්මන් සෙවීම'
                      : '5. Fast Singlish Search',
                  body: isSi
                      ? 'සිංහල keyboard නැතිව "sini", "kiri", "parippu" වගේ type කරලත් සිංහල භාණ්ඩ ඉක්මනින් සොයාගත හැක.'
                      : 'Type Singlish words like "sini" or "kiri" to find Sinhala-named products instantly.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(isSi ? 'හරි, තේරුණා!' : 'Got it!'),
          ),
        ],
      ),
    );
  }

  Widget _guideStep({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 13.5)),
              const SizedBox(height: 3),
              Text(body,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.grey.shade500,
                      height: 1.35)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required Color color,
    required Color cardBg,
    required Color border,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: color,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11, color: textSecondary),
          ),
        ],
      ),
    );
  }
}
