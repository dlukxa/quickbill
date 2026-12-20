import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/discount.dart';
import '../../models/product.dart';
import '../../models/product_batch.dart';
import '../../services/database_service.dart';
import '../../widgets/inventory/barcode_batch_lookup_dialog.dart';
import '../../providers/batch_provider.dart';
import '../../providers/discount_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../utils/category_constants.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../../utils/l10n_extensions.dart';
import '../add_stock_dialog.dart';
import '../cached_product_image.dart';
import '../../screens/stock/add_product_screen.dart';
import '../../screens/stock/batch_list_screen.dart';
import '../../screens/inventory/stock_history_screen.dart';

/// Position of a cell within the table (0-indexed).
class CellPosition {
  final int row;
  final int col;

  const CellPosition(this.row, this.col);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CellPosition &&
          runtimeType == other.runtimeType &&
          row == other.row &&
          col == other.col;

  @override
  int get hashCode => Object.hash(row, col);

  @override
  String toString() => 'CellPosition($row, $col)';
}

/// Column indices for the Excel Inventory Table:
/// 0: Select Checkbox
/// 1: Product Name
/// 2: Barcode
/// 3: Category
/// 4: Current Stock
/// 5: Minimum Stock
/// 6: Purchase Price (Cost)
/// 7: Selling Price
/// 8: Discount
/// 9: Unit
/// 10: Tax / VAT
/// 11: Actions
class ExcelColumns {
  static const int select = 0;
  static const int name = 1;
  static const int barcode = 2;
  static const int category = 3;
  static const int stock = 4;
  static const int minStock = 5;
  static const int costPrice = 6;
  static const int price = 7;
  static const int discount = 8;
  static const int unit = 9;
  static const int tax = 10;
  static const int actions = 11;

  static const int firstEditable = 1;
  static const int lastEditable = 9;
}

class ExcelInventoryTable extends ConsumerStatefulWidget {
  final List<Product> products;
  final Set<int> selectedProductIds;
  final ValueChanged<Set<int>> onSelectionChanged;
  final String sortColumn;
  final bool sortAscending;
  final Function(String column, bool ascending) onSort;
  final VoidCallback? onRefresh;
  final bool isReadOnly;

  const ExcelInventoryTable({
    super.key,
    required this.products,
    required this.selectedProductIds,
    required this.onSelectionChanged,
    required this.sortColumn,
    required this.sortAscending,
    required this.onSort,
    this.onRefresh,
    this.isReadOnly = false,
  });

  @override
  ConsumerState<ExcelInventoryTable> createState() => _ExcelInventoryTableState();
}

class _ExcelInventoryTableState extends ConsumerState<ExcelInventoryTable> {
  CellPosition? _activeCell;
  CellPosition? _editingCell;
  final TextEditingController _editController = TextEditingController();
  final FocusNode _cellFocusNode = FocusNode();
  final ScrollController _headerScrollCtrl = ScrollController();
  final ScrollController _bodyHScrollCtrl = ScrollController();
  final ScrollController _bodyVScrollCtrl = ScrollController();

  final Set<int> _savingProductIds = {};
  final Set<int> _savingBatchIds = {};
  Map<int, List<ProductBatch>> _batchesByProductId = {};
  final Set<int> _expandedBatchProductIds = {};
  CellPosition? _recentlySavedCell;
  Timer? _savedFeedbackTimer;
  String? _cellErrorMessage;

  static const List<String> _availableUnits = [
    'pcs',
    'kg',
    'g',
    'L',
    'ml',
    'pack',
    'box',
    'bottle',
    'can',
    'm',
    'bundle',
  ];

  @override
  void initState() {
    super.initState();
    // Synchronize horizontal scrolling between header and body
    _bodyHScrollCtrl.addListener(() {
      if (_headerScrollCtrl.hasClients &&
          _headerScrollCtrl.offset != _bodyHScrollCtrl.offset) {
        _headerScrollCtrl.jumpTo(_bodyHScrollCtrl.offset);
      }
    });
    _loadBatches();
  }

  @override
  void didUpdateWidget(covariant ExcelInventoryTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.products.length != widget.products.length) {
      _loadBatches();
    }
  }

  Future<void> _loadBatches() async {
    final map = <int, List<ProductBatch>>{};
    for (final p in widget.products) {
      if (p.id != null && p.trackBatches) {
        try {
          map[p.id!] = await DatabaseService.instance.getProductBatches(p.id!);
        } catch (_) {}
      }
    }
    if (mounted) {
      setState(() => _batchesByProductId = map);
    }
  }

  List<({Product product, ProductBatch? batch, bool isSecondaryBatch})> _buildDisplayRows() {
    final rows = <({Product product, ProductBatch? batch, bool isSecondaryBatch})>[];
    for (final p in widget.products) {
      final batches = p.id != null ? (_batchesByProductId[p.id!] ?? const <ProductBatch>[]) : const <ProductBatch>[];
      final showBatchTree = batches.length > 1 || (p.trackBatches && batches.isNotEmpty);
      if (!showBatchTree) {
        rows.add((product: p, batch: null, isSecondaryBatch: false));
      } else {
        rows.add((product: p, batch: null, isSecondaryBatch: false));
        final isExpanded = p.id != null && _expandedBatchProductIds.contains(p.id!);
        if (isExpanded) {
          for (int i = 0; i < batches.length; i++) {
            rows.add((product: p, batch: batches[i], isSecondaryBatch: true));
          }
        }
      }
    }
    return rows;
  }

  @override
  void dispose() {
    _editController.dispose();
    _cellFocusNode.dispose();
    _headerScrollCtrl.dispose();
    _bodyHScrollCtrl.dispose();
    _bodyVScrollCtrl.dispose();
    _savedFeedbackTimer?.cancel();
    super.dispose();
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Cell Navigation & Editing Engine
  // ──────────────────────────────────────────────────────────────────────────

  bool _isBatchColumnEditable(int col) {
    return col == ExcelColumns.name ||
        col == ExcelColumns.barcode ||
        col == ExcelColumns.stock ||
        col == ExcelColumns.costPrice ||
        col == ExcelColumns.price ||
        col == ExcelColumns.discount;
  }

  void _activateCell(int row, int col) {
    if (widget.isReadOnly) return;
    final displayRows = _buildDisplayRows();
    if (row < 0 || row >= displayRows.length) return;
    if (col < ExcelColumns.firstEditable || col > ExcelColumns.lastEditable) return;
    final targetRow = displayRows[row];
    if (targetRow.isSecondaryBatch && !_isBatchColumnEditable(col)) return;

    if (_editingCell != null && _editingCell != CellPosition(row, col)) {
      _commitEdit();
    }

    setState(() {
      _activeCell = CellPosition(row, col);
    });
  }

  void _startEditing(int row, int col) {
    if (widget.isReadOnly) return;
    final displayRows = _buildDisplayRows();
    if (row < 0 || row >= displayRows.length) return;
    if (col < ExcelColumns.firstEditable || col > ExcelColumns.lastEditable) return;

    final rowData = displayRows[row];
    final product = rowData.product;
    final batch = rowData.batch;
    final isBatchRow = rowData.isSecondaryBatch && batch != null;

    if (isBatchRow && !_isBatchColumnEditable(col)) return;

    String initialText = '';

    if (isBatchRow) {
      switch (col) {
        case ExcelColumns.name:
          initialText = batch.batchNumber;
          break;
        case ExcelColumns.barcode:
          initialText = batch.barcode;
          break;
        case ExcelColumns.stock:
          initialText = batch.stock == batch.stock.roundToDouble()
              ? batch.stock.toInt().toString()
              : batch.stock.toString();
          break;
        case ExcelColumns.costPrice:
          final c = batch.purchasePrice ?? product.costPrice;
          initialText = c != null
              ? (c == c.roundToDouble() ? c.toInt().toString() : c.toString())
              : '';
          break;
        case ExcelColumns.price:
          final s = batch.sellingPrice ?? product.price;
          initialText = s == s.roundToDouble() ? s.toInt().toString() : s.toString();
          break;
        case ExcelColumns.discount:
          if (batch.discountValue > 0) {
            final valStr = batch.discountValue == batch.discountValue.roundToDouble()
                ? batch.discountValue.toInt().toString()
                : batch.discountValue.toString();
            initialText = batch.discountType == 'percentage' ? '$valStr%' : valStr;
          } else {
            initialText = '0';
          }
          break;
        default:
          return;
      }
    } else {
      switch (col) {
        case ExcelColumns.name:
          initialText = product.name;
          break;
        case ExcelColumns.barcode:
          initialText = product.baseBarcode ?? '';
          break;
        case ExcelColumns.stock:
          if (product.trackBatches) {
            if (product.id != null) {
              setState(() {
                if (_expandedBatchProductIds.contains(product.id!)) {
                  _expandedBatchProductIds.remove(product.id!);
                } else {
                  _expandedBatchProductIds.add(product.id!);
                }
              });
            }
            return;
          }
          initialText = product.calculatedStock == product.calculatedStock.roundToDouble()
              ? product.calculatedStock.toInt().toString()
              : product.calculatedStock.toString();
          break;
        case ExcelColumns.minStock:
          initialText = product.minStock == product.minStock.roundToDouble()
              ? product.minStock.toInt().toString()
              : product.minStock.toString();
          break;
        case ExcelColumns.costPrice:
          initialText = product.costPrice != null
              ? (product.costPrice == product.costPrice!.roundToDouble()
                  ? product.costPrice!.toInt().toString()
                  : product.costPrice!.toString())
              : '';
          break;
        case ExcelColumns.price:
          initialText = product.price == product.price.roundToDouble()
              ? product.price.toInt().toString()
              : product.price.toString();
          break;
        case ExcelColumns.discount:
          if (product.trackBatches) {
            if (product.id != null) {
              setState(() => _expandedBatchProductIds.add(product.id!));
            }
            final isSi = ref.read(settingsProvider).languageCode == 'si';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  isSi
                      ? 'Batch එකෙන් Batch එකට වෙන වෙනම වට්ටම් දැමීමට පහත Batch පේළි වල Discount cell එක click කරන්න.'
                      : 'Click the Discount cell on any individual Batch row below to set a batch-specific discount.',
                ),
                duration: const Duration(seconds: 2),
              ),
            );
            return;
          }
          final activeDiscount = ref.read(discountsProvider.notifier).getActiveDiscountSync(product.id ?? 0);
          if (activeDiscount != null) {
            final valStr = activeDiscount.discountValue == activeDiscount.discountValue.roundToDouble()
                ? activeDiscount.discountValue.toInt().toString()
                : activeDiscount.discountValue.toString();
            initialText = activeDiscount.discountType == 'percentage' ? '$valStr%' : valStr;
          } else {
            initialText = '0';
          }
          break;
        default:
          initialText = '';
      }
    }

    setState(() {
      _activeCell = CellPosition(row, col);
      _editingCell = CellPosition(row, col);
      _cellErrorMessage = null;
      _editController.text = initialText;
      _editController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: initialText.length,
      );
    });

    // Request focus
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cellFocusNode.requestFocus();
    });
  }

  void _cancelEdit() {
    setState(() {
      _editingCell = null;
      _cellErrorMessage = null;
    });
  }

  Future<bool> _commitEdit() async {
    if (_editingCell == null) return true;
    final row = _editingCell!.row;
    final col = _editingCell!.col;

    final displayRows = _buildDisplayRows();
    if (row < 0 || row >= displayRows.length) {
      _cancelEdit();
      return true;
    }

    final rowData = displayRows[row];
    final product = rowData.product;
    final batch = rowData.batch;
    final isBatchRow = rowData.isSecondaryBatch && batch != null;
    final text = _editController.text.trim();

    if (isBatchRow) {
      return await _commitBatchCellEdit(
        row: row,
        col: col,
        product: product,
        batch: batch,
        text: text,
      );
    }

    // Validation & Update
    try {
      final productActions = ref.read(productActionsProvider);
      bool changed = false;

      switch (col) {
        case ExcelColumns.name:
          if (text.isEmpty) {
            _showError('Product name cannot be empty');
            return false;
          }
          if (text != product.name) {
            await _runSave(product.id, () async {
              await productActions.updateProduct(product.copyWith(name: text));
            });
            changed = true;
          }
          break;

        case ExcelColumns.barcode:
          final newBarcode = text.isEmpty ? null : text;
          if (newBarcode != product.baseBarcode) {
            await _runSave(product.id, () async {
              await productActions.updateProduct(product.copyWith(baseBarcode: newBarcode));
            });
            changed = true;
          }
          break;

        case ExcelColumns.stock:
          final newStock = double.tryParse(text);
          if (newStock == null || newStock < 0) {
            _showError('Stock must be a non-negative number');
            return false;
          }
          if (newStock != product.stock) {
            final diff = newStock - product.stock;
            String historyType = 'adjustment';
            String historyNotes =
                'Excel View: Stock Correction (${product.stock} -> $newStock)';

            if (diff > 0 && mounted) {
              final isSi = ref.read(settingsProvider).languageCode == 'si';
              final diffStr = diff == diff.roundToDouble()
                  ? diff.toInt().toString()
                  : diff.toStringAsFixed(2);
              final oldStr = product.stock == product.stock.roundToDouble()
                  ? product.stock.toInt().toString()
                  : product.stock.toStringAsFixed(2);
              final newStr = newStock == newStock.roundToDouble()
                  ? newStock.toInt().toString()
                  : newStock.toStringAsFixed(2);

              final choice = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Row(
                    children: [
                      const Icon(Icons.inventory_2_rounded,
                          color: AppTheme.primaryGreen),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isSi
                              ? 'තොගය වැඩි වීම — කුමන ආකාරයේ වෙනසක්ද?'
                              : 'Stock Increased — New Restock or Correction?',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$oldStr  ➔  $newStr  (+$diffStr)',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        isSi
                            ? 'ඔබ අලුතින් තොග (Stock) එකතු කරනවාද, නැත්නම් කලින් වැරදි ගණනක් නිවැරදි කරනවාද?'
                            : 'Are you adding newly received stock, or correcting an earlier stock count mistake?',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, null),
                      child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.edit_note_rounded, size: 17),
                      label: Text(
                        isSi ? 'ගණන් නිවැරදි කිරීමක්' : 'Count Correction',
                      ),
                      onPressed: () => Navigator.pop(ctx, 'adjustment'),
                    ),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_box_rounded, size: 17),
                      label: Text(
                        isSi ? 'අලුතින් තොග එකතු කිරීමක්' : 'New Stock Added',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(ctx, 'purchase'),
                    ),
                  ],
                ),
              );

              if (choice == null) {
                return false;
              }
              historyType = choice;
              if (choice == 'purchase') {
                historyNotes = 'Excel View: New Stock Added (+$diffStr)';
              }
            }

            await _runSave(product.id, () async {
              await productActions.adjustStock(
                productId: product.id!,
                quantityChange: diff,
                type: historyType,
                notes: historyNotes,
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.minStock:
          final newMin = double.tryParse(text);
          if (newMin == null || newMin < 0) {
            _showError('Min stock must be non-negative');
            return false;
          }
          if (newMin != product.minStock) {
            await _runSave(product.id, () async {
              await productActions.updateProduct(product.copyWith(minStock: newMin));
            });
            changed = true;
          }
          break;

        case ExcelColumns.costPrice:
          final newCost = text.isEmpty ? null : double.tryParse(text);
          if (newCost != null && newCost < 0) {
            _showError('Cost price cannot be negative');
            return false;
          }
          if (newCost != product.costPrice) {
            final ok = await _handlePriceChangeWithBatchOption(
              product: product,
              productActions: productActions,
              isCostPrice: true,
              oldValue: product.costPrice ?? 0.0,
              newValue: newCost ?? 0.0,
              newCostNullable: newCost,
            );
            if (!ok) return false;
            changed = true;
          }
          break;

        case ExcelColumns.price:
          final newPrice = double.tryParse(text);
          if (newPrice == null || newPrice < 0) {
            _showError('Selling price must be non-negative');
            return false;
          }
          if (newPrice != product.price) {
            final ok = await _handlePriceChangeWithBatchOption(
              product: product,
              productActions: productActions,
              isCostPrice: false,
              oldValue: product.price,
              newValue: newPrice,
            );
            if (!ok) return false;
            changed = true;
          }
          break;

        case ExcelColumns.discount:
          final rawDisc = text.trim().toLowerCase();
          final isPercentage = rawDisc.contains('%');
          final cleanedDisc = rawDisc
              .replaceAll('%', '')
              .replaceAll('rs.', '')
              .replaceAll('rs', '')
              .trim();
          final discountVal = double.tryParse(cleanedDisc) ?? 0.0;
          if (discountVal < 0) {
            _showError('Discount cannot be negative');
            return false;
          }
          if (isPercentage && discountVal > 100) {
            _showError('Percentage discount cannot exceed 100%');
            return false;
          }
          if (product.id != null) {
            final discountNotifier = ref.read(discountsProvider.notifier);
            final existing = discountNotifier.getActiveDiscountSync(product.id!);
            await _runSave(product.id, () async {
              if (discountVal <= 0) {
                if (existing != null && existing.id != null) {
                  await discountNotifier.deleteDiscount(existing.id!);
                }
              } else {
                final newDiscount = Discount(
                  id: existing?.id,
                  productId: product.id,
                  discountValue: discountVal,
                  discountType: isPercentage ? 'percentage' : 'fixed',
                  startDate: DateTime.now().subtract(const Duration(hours: 1)),
                  endDate: DateTime.now().add(const Duration(days: 365)),
                  isActive: true,
                );
                if (existing != null) {
                  await discountNotifier.updateDiscount(newDiscount);
                } else {
                  await discountNotifier.addDiscount(newDiscount);
                }
              }
            });
            changed = true;
          }
          break;
      }

      if (changed) {
        _triggerSavedFeedback(CellPosition(row, col));
      }

      setState(() {
        _editingCell = null;
        _cellErrorMessage = null;
      });
      return true;
    } catch (e) {
      _showError('Save failed: $e');
      return false;
    }
  }

  Future<bool> _commitBatchCellEdit({
    required int row,
    required int col,
    required Product product,
    required ProductBatch batch,
    required String text,
  }) async {
    if (batch.id == null) {
      _cancelEdit();
      return true;
    }

    try {
      final batchActions = ref.read(batchActionsProvider);
      bool changed = false;

      Future<void> saveBatchUpdate(Future<void> Function() fn) async {
        setState(() => _savingBatchIds.add(batch.id!));
        try {
          await fn();
          await _loadBatches();
          ref.invalidate(productsProvider);
        } finally {
          if (mounted) {
            setState(() => _savingBatchIds.remove(batch.id!));
          }
        }
      }

      switch (col) {
        case ExcelColumns.name:
          if (text.isEmpty) {
            _showError('Batch number cannot be empty');
            return false;
          }
          if (text != batch.batchNumber) {
            await saveBatchUpdate(() async {
              await batchActions.updateBatch(
                batch.copyWith(batchNumber: text, updatedAt: DateTime.now()),
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.barcode:
          if (text.isEmpty) {
            _showError('Batch barcode cannot be empty');
            return false;
          }
          if (text != batch.barcode) {
            await saveBatchUpdate(() async {
              await batchActions.updateBatch(
                batch.copyWith(barcode: text, updatedAt: DateTime.now()),
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.stock:
          final newStock = double.tryParse(text);
          if (newStock == null || newStock < 0) {
            _showError('Batch stock must be non-negative');
            return false;
          }
          if ((newStock - batch.stock).abs() > 0.0001) {
            final diff = newStock - batch.stock;
            String historyType = 'adjustment';
            String historyNotes =
                'Excel View: Batch ${batch.batchNumber} Correction (${batch.stock} -> $newStock)';

            if (diff > 0 && mounted) {
              final isSi = ref.read(settingsProvider).languageCode == 'si';
              final diffStr = diff == diff.roundToDouble()
                  ? diff.toInt().toString()
                  : diff.toStringAsFixed(2);
              final oldStr = batch.stock == batch.stock.roundToDouble()
                  ? batch.stock.toInt().toString()
                  : batch.stock.toStringAsFixed(2);
              final newStr = newStock == newStock.roundToDouble()
                  ? newStock.toInt().toString()
                  : newStock.toStringAsFixed(2);

              final choice = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Row(
                    children: [
                      const Icon(Icons.layers_rounded,
                          color: AppTheme.primaryGreen),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isSi
                              ? 'Batch තොගය වැඩි වීම — කුමන ආකාරයේ වෙනසක්ද?'
                              : 'Batch Stock Increased — New Restock or Correction?',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${product.name} • Batch: ${batch.batchNumber}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$oldStr  ➔  $newStr  (+$diffStr)',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, null),
                      child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.edit_note_rounded, size: 17),
                      label: Text(
                        isSi ? 'ගණන් නිවැරදි කිරීමක්' : 'Count Correction',
                      ),
                      onPressed: () => Navigator.pop(ctx, 'adjustment'),
                    ),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_box_rounded, size: 17),
                      label: Text(
                        isSi ? 'අලුතින් තොග එකතු කිරීමක්' : 'New Stock Added',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(ctx, 'purchase'),
                    ),
                  ],
                ),
              );

              if (choice == null) return false;
              historyType = choice;
              if (choice == 'purchase') {
                historyNotes =
                    'Excel View: Batch ${batch.batchNumber} New Stock Added (+$diffStr)';
              }
            }

            await saveBatchUpdate(() async {
              await batchActions.updateBatchStock(
                batch.id!,
                newStock,
                historyType,
                notes: historyNotes,
                productId: batch.productId,
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.costPrice:
          final newCost = text.isEmpty ? null : double.tryParse(text);
          if (newCost != null && newCost < 0) {
            _showError('Cost price cannot be negative');
            return false;
          }
          if (newCost != batch.purchasePrice) {
            await saveBatchUpdate(() async {
              await batchActions.updateBatch(
                batch.copyWith(
                  purchasePrice: newCost,
                  updatedAt: DateTime.now(),
                ),
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.price:
          final newPrice = double.tryParse(text);
          if (newPrice == null || newPrice < 0) {
            _showError('Selling price must be non-negative');
            return false;
          }
          final curSell = batch.sellingPrice ?? product.price;
          if ((newPrice - curSell).abs() > 0.0001) {
            await saveBatchUpdate(() async {
              await batchActions.updateBatch(
                batch.copyWith(
                  sellingPrice: newPrice,
                  updatedAt: DateTime.now(),
                ),
              );
            });
            changed = true;
          }
          break;

        case ExcelColumns.discount:
          final rawDisc = text.trim().toLowerCase();
          final isPercentage = rawDisc.contains('%');
          final cleanedDisc = rawDisc
              .replaceAll('%', '')
              .replaceAll('rs.', '')
              .replaceAll('rs', '')
              .trim();
          final discountVal = double.tryParse(cleanedDisc) ?? 0.0;
          if (discountVal < 0) {
            _showError('Discount cannot be negative');
            return false;
          }
          if (isPercentage && discountVal > 100) {
            _showError('Percentage discount cannot exceed 100%');
            return false;
          }
          final sellBase = batch.sellingPrice ?? product.price;
          if (!isPercentage && discountVal > sellBase) {
            _showError('Discount cannot exceed batch selling price');
            return false;
          }
          final nextType = isPercentage ? 'percentage' : 'fixed';
          if ((discountVal - batch.discountValue).abs() > 0.0001 ||
              (discountVal > 0 && nextType != batch.discountType)) {
            await saveBatchUpdate(() async {
              await batchActions.updateBatch(
                batch.copyWith(
                  discountValue: discountVal <= 0 ? 0.0 : discountVal,
                  discountType: nextType,
                  updatedAt: DateTime.now(),
                ),
              );
            });
            changed = true;
          }
          break;
      }

      if (changed) {
        _triggerSavedFeedback(CellPosition(row, col));
      }

      setState(() {
        _editingCell = null;
        _cellErrorMessage = null;
      });
      return true;
    } catch (e) {
      _showError('Batch save failed: $e');
      return false;
    }
  }

  Future<bool> _handlePriceChangeWithBatchOption({
    required Product product,
    required dynamic productActions,
    required bool isCostPrice,
    required double oldValue,
    required double newValue,
    double? newCostNullable,
  }) async {
    // If no remaining stock, update price directly without prompting
    if (product.stock <= 0 || !mounted) {
      await _runSave(product.id, () async {
        await productActions.updateProduct(
          isCostPrice
              ? product.copyWith(costPrice: newCostNullable)
              : product.copyWith(price: newValue),
        );
      });
      return true;
    }

    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final costCtrl = TextEditingController(
      text: (isCostPrice ? newCostNullable : product.costPrice)
              ?.toStringAsFixed(2) ??
          '',
    );
    final sellCtrl = TextEditingController(
      text: (isCostPrice ? product.price : newValue).toStringAsFixed(2),
    );
    final qtyCtrl = TextEditingController();
    final stockStr = product.stock == product.stock.roundToDouble()
        ? product.stock.toInt().toString()
        : product.stock.toStringAsFixed(2);
    final fieldLabel = isCostPrice
        ? (isSi ? 'ගත් මිල (Cost)' : 'Cost Price')
        : (isSi ? 'විකුණුම් මිල (Price)' : 'Selling Price');

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.price_change_rounded, color: AppTheme.primaryBlue),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isSi
                    ? 'මිල වෙනස් කිරීම — තොග ඉතිරිව ඇත'
                    : 'Price Changed — Remaining Stock Exists',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$fieldLabel: ${Formatters.currency(oldValue)}  ➔  ${Formatters.currency(newValue)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryBlue,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isSi
                          ? 'දැනට ඉතිරි තොගය: $stockStr ${product.unit}'
                          : 'Remaining stock: $stockStr ${product.unit}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isSi
                    ? 'පරණ තොගය පරණ මිලටම තබා අලුත් මිලට නව Batch එකක් හදන්නද, නැතිනම් දැනට ඇති සියලුම තොගයටම අලුත් මිල දාන්නද?'
                    : 'Keep existing stock at the old price and create a New Batch at the new price, or update all existing stock to the new price?',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: costCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText:
                            isSi ? 'ගත් මිල (Cost)' : 'Cost Price',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: sellCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText:
                            isSi ? 'විකුණුම් මිල (Sell)' : 'Selling Price',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: isSi
                      ? 'නව Batch එකේ තොග ප්‍රමාණය (අවශ්‍ය නම් පමණි)'
                      : 'New Batch Stock Qty (optional if creating New Batch)',
                  hintText: '0',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.sync_rounded, size: 17),
            label: Text(
              isSi ? 'සියල්ලටම අලුත් මිල' : 'Update All Stock',
            ),
            onPressed: () => Navigator.pop(ctx, 'update_all'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.layers_rounded, size: 17),
            label: Text(
              isSi ? 'අලුත් Batch එකක් හදන්න' : 'Create New Batch',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, 'new_batch'),
          ),
        ],
      ),
    );

    final finalCost = costCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(costCtrl.text.trim());
    final finalSell =
        double.tryParse(sellCtrl.text.trim()) ?? product.price;
    final enteredBatchQty = double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
    // Defer disposal until after the dialog pop transition completes to avoid
    // "TextEditingController used after being disposed" in AnimatedDefaultTextStyle.
    Future.delayed(const Duration(milliseconds: 450), () {
      costCtrl.dispose();
      sellCtrl.dispose();
      qtyCtrl.dispose();
    });

    if (choice == null) return false;

    if (finalSell < 0 || (finalCost != null && finalCost < 0)) {
      _showError('Price cannot be negative');
      return false;
    }

    if (choice == 'update_all') {
      await _runSave(product.id, () async {
        await productActions.updateProduct(
          product.copyWith(
            costPrice: finalCost ?? product.costPrice,
            price: finalSell,
          ),
        );
      });
      return true;
    }

    // choice == 'new_batch'
    await _runSave(product.id, () async {
      final db = DatabaseService.instance;
      final now = DateTime.now();

      // If batch tracking wasn't enabled yet, preserve existing stock as OLD batch
      if (!product.trackBatches && product.id != null) {
        final oldBatch = ProductBatch(
          branchId: product.branchId,
          productId: product.id!,
          batchNumber: 'OLD-${now.millisecondsSinceEpoch % 10000}',
          barcode:
              '${product.baseBarcode ?? product.id}-OLD-${now.millisecondsSinceEpoch % 1000}',
          purchasePrice: product.costPrice,
          sellingPrice: product.price,
          stock: product.stock,
          initialStock: product.stock,
          purchaseDate: product.createdAt,
          notes: 'Preserved existing stock at old price before price change',
        );
        await db.addProductBatch(oldBatch);
        await productActions.updateProduct(product.copyWith(trackBatches: true));
      }

      if (product.id != null) {
        final newBatch = ProductBatch(
          branchId: product.branchId,
          productId: product.id!,
          batchNumber:
              'B-${now.year % 100}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}',
          barcode:
              '${product.baseBarcode ?? product.id}-B${now.millisecondsSinceEpoch % 10000}',
          purchasePrice: finalCost ?? product.costPrice,
          sellingPrice: finalSell,
          stock: enteredBatchQty > 0 ? enteredBatchQty : 0.0,
          initialStock: enteredBatchQty > 0 ? enteredBatchQty : 0.0,
          purchaseDate: now,
          notes: 'Created from Excel View price update',
        );
        await db.addProductBatch(newBatch);
        _expandedBatchProductIds.add(product.id!);
        await _loadBatches();
        ref.invalidate(productsProvider);
      }
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isSi
                ? 'නව Batch එක සාදන ලදී — පරණ තොගය පරණ මිලටම සුරැකුණා!'
                : 'New batch created — existing stock preserved at old price!',
          ),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
    return true;
  }

  Future<void> _runSave(int? productId, Future<void> Function() action) async {
    if (productId == null) return;
    setState(() => _savingProductIds.add(productId));
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _savingProductIds.remove(productId));
      }
    }
  }

  void _showError(String message) {
    setState(() => _cellErrorMessage = message);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: AppTheme.errorRed,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _triggerSavedFeedback(CellPosition pos) {
    _savedFeedbackTimer?.cancel();
    setState(() => _recentlySavedCell = pos);
    _savedFeedbackTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() => _recentlySavedCell = null);
      }
    });
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Keyboard Shortcuts (Enter, Tab, Shift-Tab, Esc)
  // ──────────────────────────────────────────────────────────────────────────

  int _findDisplayRowForProduct(int? productId) {
    if (productId == null) return -1;
    final rows = _buildDisplayRows();
    return rows.indexWhere((r) => !r.isSecondaryBatch && r.product.id == productId);
  }

  int? _nextEditableColInRow(int row, int fromCol, {required bool forward}) {
    final rows = _buildDisplayRows();
    if (row < 0 || row >= rows.length) return null;
    final isBatch = rows[row].isSecondaryBatch;
    int c = forward ? fromCol + 1 : fromCol - 1;
    while (c >= ExcelColumns.firstEditable && c <= ExcelColumns.lastEditable) {
      if (isBatch) {
        if (_isBatchColumnEditable(c)) return c;
      } else {
        if (c != ExcelColumns.category && c != ExcelColumns.unit) return c;
      }
      c += forward ? 1 : -1;
    }
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _cancelEdit();
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_editingCell != null) {
        final currentRow = _editingCell!.row;
        final currentCol = _editingCell!.col;
        _commitEdit().then((ok) {
          final totalRows = _buildDisplayRows().length;
          if (ok && currentRow < totalRows - 1) {
            final nextRow = currentRow + 1;
            final nextIsBatch = _buildDisplayRows()[nextRow].isSecondaryBatch;
            if (!nextIsBatch || _isBatchColumnEditable(currentCol)) {
              _activateCell(nextRow, currentCol);
              _startEditing(nextRow, currentCol);
            }
          }
        });
        return KeyEventResult.handled;
      } else if (_activeCell != null) {
        _startEditing(_activeCell!.row, _activeCell!.col);
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey == LogicalKeyboardKey.tab) {
      final isShift = HardwareKeyboard.instance.isShiftPressed;
      final curRow = _editingCell?.row ?? _activeCell?.row ?? 0;
      final curCol = _editingCell?.col ?? _activeCell?.col ?? ExcelColumns.name;

      _commitEdit().then((ok) {
        if (!ok) return;
        final totalRows = _buildDisplayRows().length;
        if (!isShift) {
          final nextCol = _nextEditableColInRow(curRow, curCol, forward: true);
          if (nextCol != null) {
            _activateCell(curRow, nextCol);
            _startEditing(curRow, nextCol);
          } else if (curRow < totalRows - 1) {
            _activateCell(curRow + 1, ExcelColumns.firstEditable);
            _startEditing(curRow + 1, ExcelColumns.firstEditable);
          }
        } else {
          final prevCol = _nextEditableColInRow(curRow, curCol, forward: false);
          if (prevCol != null) {
            _activateCell(curRow, prevCol);
            _startEditing(curRow, prevCol);
          } else if (curRow > 0) {
            final prevRowLast =
                _nextEditableColInRow(curRow - 1, ExcelColumns.lastEditable + 1, forward: false) ??
                    ExcelColumns.price;
            _activateCell(curRow - 1, prevRowLast);
            _startEditing(curRow - 1, prevRowLast);
          }
        }
      });
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Quick Dropdown Updates (Category & Unit)
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> _updateCategory(Product product, String? newCategory) async {
    if (product.id == null || newCategory == product.category) return;
    await _runSave(product.id, () async {
      await ref.read(productActionsProvider).updateProduct(
            product.copyWith(category: newCategory),
          );
    });
    final row = _findDisplayRowForProduct(product.id);
    if (row != -1) {
      _triggerSavedFeedback(CellPosition(row, ExcelColumns.category));
    }
  }

  Future<void> _updateUnit(Product product, String newUnit) async {
    if (product.id == null || newUnit == product.unit) return;
    await _runSave(product.id, () async {
      await ref.read(productActionsProvider).updateProduct(
            product.copyWith(unit: newUnit),
          );
    });
    final row = _findDisplayRowForProduct(product.id);
    if (row != -1) {
      _triggerSavedFeedback(CellPosition(row, ExcelColumns.unit));
    }
  }

  Future<void> _updateTaxStatus(Product product, String newStatus) async {
    if (product.id == null || newStatus == product.taxStatus) return;
    await _runSave(product.id, () async {
      await ref.read(productActionsProvider).updateProduct(
            product.copyWith(taxStatus: newStatus),
          );
    });
    final row = _findDisplayRowForProduct(product.id);
    if (row != -1) {
      _triggerSavedFeedback(CellPosition(row, ExcelColumns.tax));
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Actions Menu Callbacks
  // ──────────────────────────────────────────────────────────────────────────

  void _openRestock(Product product) async {
    final res = await AddStockDialog.show(
      context,
      product: product,
      isDark: Theme.of(context).brightness == Brightness.dark,
    );
    if (res == true) {
      widget.onRefresh?.call();
    }
  }

  void _openEditModal(Product product) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddProductScreen(product: product),
      ),
    ).then((_) {
      ref.invalidate(productsProvider);
      widget.onRefresh?.call();
    });
  }

  Future<void> _archiveProduct(Product product) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        return AlertDialog(
          title: Text(isSi ? 'භාණ්ඩය ඉවත් කරන්නද?' : 'Archive Product'),
          content: Text(isSi
              ? 'ඔබට "${product.name}" තොග ලැයිස්තුවෙන් ඉවත් (Archive) කිරීමට අවශ්‍ය බව විශ්වාසද?'
              : 'Are you sure you want to archive "${product.name}"?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.errorRed,
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isSi ? 'ඉවත් කරන්න' : 'Archive'),
            ),
          ],
        );
      },
    );

    if (confirm == true && product.id != null) {
      await ref.read(productActionsProvider).deleteProduct(product.id!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archived "${product.name}"')),
        );
      }
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Build Method
  // ──────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final isDark = settings.isDarkMode;

    final tableBg = isDark ? const Color(0xFF131E31) : Colors.white;
    final headerBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9);
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);
    const activeBorderColor = AppTheme.primaryGreen;

    // Column widths definition
    const double colSelectWidth = 46;
    const double colNameWidth = 240;
    const double colBarcodeWidth = 140;
    const double colCategoryWidth = 150;
    const double colStockWidth = 135;
    const double colMinStockWidth = 120;
    const double colCostWidth = 110;
    const double colPriceWidth = 120;
    const double colDiscountWidth = 110;
    const double colUnitWidth = 105;
    const double colTaxWidth = 130;
    const double colActionsWidth = 220;

    const double totalTableWidth = colSelectWidth +
        colNameWidth +
        colBarcodeWidth +
        colCategoryWidth +
        colStockWidth +
        colMinStockWidth +
        colCostWidth +
        colPriceWidth +
        colDiscountWidth +
        colUnitWidth +
        colTaxWidth +
        colActionsWidth;

    return TapRegion(
      onTapOutside: (_) {
        if (_editingCell != null) {
          _commitEdit();
        }
        if (_activeCell != null || _editingCell != null) {
          setState(() {
            _activeCell = null;
            _editingCell = null;
          });
        }
      },
      child: Focus(
      focusNode: _cellFocusNode,
      onKeyEvent: _handleKeyEvent,
      child: Container(
        decoration: BoxDecoration(
          color: tableBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Sticky Header ──
              SingleChildScrollView(
                controller: _headerScrollCtrl,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: Container(
                  width: totalTableWidth,
                  height: 48,
                  decoration: BoxDecoration(
                    color: headerBg,
                    border: Border(bottom: BorderSide(color: borderColor, width: 1.5)),
                  ),
                  child: Row(
                    children: [
                      // Selection Header
                      _buildHeaderCell(
                        width: colSelectWidth,
                        child: Center(
                          child: Checkbox(
                            value: widget.products.isNotEmpty &&
                                widget.selectedProductIds.length == widget.products.length,
                            tristate: widget.selectedProductIds.isNotEmpty &&
                                widget.selectedProductIds.length < widget.products.length,
                            onChanged: (val) {
                              if (val == true) {
                                widget.onSelectionChanged(
                                  widget.products.where((p) => p.id != null).map((p) => p.id!).toSet(),
                                );
                              } else {
                                widget.onSelectionChanged({});
                              }
                            },
                          ),
                        ),
                      ),
                      _buildSortableHeader(
                        title: posL10n.productCol,
                        columnKey: 'name',
                        width: colNameWidth,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: posL10n.barcodeCol,
                        columnKey: 'barcode',
                        width: colBarcodeWidth,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: posL10n.categoryCol,
                        columnKey: 'category',
                        width: colCategoryWidth,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: posL10n.stockLevelCol,
                        columnKey: 'stock',
                        width: colStockWidth,
                        alignRight: true,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: posL10n.isSi ? 'අවම තොගය' : 'Min Stock',
                        columnKey: 'minStock',
                        width: colMinStockWidth,
                        alignRight: true,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: '${posL10n.costCol} (Rs.)',
                        columnKey: 'costPrice',
                        width: colCostWidth,
                        alignRight: true,
                        textPrimary: textPrimary,
                      ),
                      _buildSortableHeader(
                        title: '${posL10n.sellingPriceCol} (Rs.)',
                        columnKey: 'price',
                        width: colPriceWidth,
                        alignRight: true,
                        textPrimary: textPrimary,
                      ),
                      _buildHeaderCell(
                        width: colDiscountWidth,
                        child: Center(
                          child: Text(
                            posL10n.discount,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                        ),
                      ),
                      _buildHeaderCell(
                        width: colUnitWidth,
                        child: Center(
                          child: Text(
                            'Unit',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                        ),
                      ),
                      _buildHeaderCell(
                        width: colTaxWidth,
                        child: Center(
                          child: Text(
                            'Tax / VAT',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                        ),
                      ),
                      _buildHeaderCell(
                        width: colActionsWidth,
                        child: Center(
                          child: Text(
                            posL10n.actionsCol,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Data Rows Viewport (with visible horizontal scrollbar & Shift+Wheel) ──
              Expanded(
                child: Scrollbar(
                  controller: _bodyHScrollCtrl,
                  thumbVisibility: true,
                  trackVisibility: true,
                  interactive: true,
                  scrollbarOrientation: ScrollbarOrientation.bottom,
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent &&
                          HardwareKeyboard.instance.isShiftPressed &&
                          _bodyHScrollCtrl.hasClients) {
                        final next = (_bodyHScrollCtrl.offset + event.scrollDelta.dy)
                            .clamp(0.0, _bodyHScrollCtrl.position.maxScrollExtent);
                        _bodyHScrollCtrl.jumpTo(next);
                      }
                    },
                    child: SingleChildScrollView(
                      controller: _bodyHScrollCtrl,
                      scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: totalTableWidth,
                    child: Builder(
                      builder: (context) {
                        final displayRows = _buildDisplayRows();
                        return ListView.builder(
                          controller: _bodyVScrollCtrl,
                          itemCount: displayRows.length,
                          itemBuilder: (context, rowIndex) {
                            final row = displayRows[rowIndex];
                            final product = row.product;
                            final batch = row.batch;
                            final isSecondary = row.isSecondaryBatch;
                            if (isSecondary && batch != null) {
                              return _buildAlignedChildBatchRow(
                                rowIndex: rowIndex,
                                activeBorderColor: activeBorderColor,
                                product: product,
                                batch: batch,
                                isDark: isDark,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                textSecondary: textSecondary,
                                colSelectWidth: colSelectWidth,
                                colNameWidth: colNameWidth,
                                colBarcodeWidth: colBarcodeWidth,
                                colCategoryWidth: colCategoryWidth,
                                colStockWidth: colStockWidth,
                                colMinStockWidth: colMinStockWidth,
                                colCostWidth: colCostWidth,
                                colPriceWidth: colPriceWidth,
                                colDiscountWidth: colDiscountWidth,
                                colUnitWidth: colUnitWidth,
                                colTaxWidth: colTaxWidth,
                                colActionsWidth: colActionsWidth,
                              );
                            }
                        final productBatches = product.id != null
                            ? (_batchesByProductId[product.id!] ?? const <ProductBatch>[])
                            : const <ProductBatch>[];
                        final hasBatchTree = product.trackBatches ||
                            productBatches.length > 1;
                        final isBatchExpanded = product.id != null &&
                            _expandedBatchProductIds.contains(product.id!);
                        final double totalBatchStock = hasBatchTree
                            ? productBatches.fold<double>(0.0, (s, b) => s + b.stock)
                            : product.stock;
                        final isSelected = widget.selectedProductIds.contains(product.id);
                        final isSaving = _savingProductIds.contains(product.id);

                        final isRowDark = isDark
                            ? (rowIndex.isEven ? const Color(0xFF131E31) : const Color(0xFF17243A))
                            : (rowIndex.isEven ? Colors.white : const Color(0xFFF9FAFB));

                        return Container(
                          height: 52,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.primaryGreen.withValues(alpha: 0.1)
                                : isRowDark,
                            border: Border(
                              bottom: BorderSide(color: borderColor, width: 0.8),
                            ),
                          ),
                          child: Row(
                            children: [
                              // Selection Checkbox
                              _buildDataCell(
                                width: colSelectWidth,
                                child: Center(
                                  child: Checkbox(
                                    value: isSelected,
                                    onChanged: (val) {
                                      final newSet = Set<int>.from(widget.selectedProductIds);
                                      if (val == true && product.id != null) {
                                        newSet.add(product.id!);
                                      } else if (product.id != null) {
                                        newSet.remove(product.id!);
                                      }
                                      widget.onSelectionChanged(newSet);
                                    },
                                  ),
                                ),
                              ),

                              // Product Name (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.name,
                                width: colNameWidth,
                                isSaving: isSaving,
                                activeBorderColor: activeBorderColor,
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: SizedBox(
                                        width: 32,
                                        height: 32,
                                        child: CachedProductImage(
                                          imageUrl: product.imageUrl ?? '',
                                          fit: BoxFit.cover,
                                          category: product.category,
                                          productName: product.name,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              product.name,
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: textPrimary,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (hasBatchTree) ...[
                                            const SizedBox(width: 4),
                                            InkWell(
                                              onTap: () {
                                                if (product.id == null) return;
                                                setState(() {
                                                  if (isBatchExpanded) {
                                                    _expandedBatchProductIds
                                                        .remove(product.id!);
                                                  } else {
                                                    _expandedBatchProductIds
                                                        .add(product.id!);
                                                  }
                                                });
                                              },
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: Colors.purple
                                                      .withValues(alpha: 0.14),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: Colors.purple
                                                        .withValues(alpha: 0.35),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      productBatches.isNotEmpty
                                                          ? '${productBatches.length} Batches'
                                                          : 'Batches',
                                                      style: const TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: Colors.purple,
                                                      ),
                                                    ),
                                                    Icon(
                                                      isBatchExpanded
                                                          ? Icons
                                                              .arrow_drop_down_rounded
                                                          : Icons
                                                              .arrow_right_rounded,
                                                      size: 14,
                                                      color: Colors.purple,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Barcode (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.barcode,
                                width: colBarcodeWidth,
                                isSaving: isSaving,
                                activeBorderColor: activeBorderColor,
                                child: Text(
                                  product.baseBarcode?.isNotEmpty == true
                                      ? product.baseBarcode!
                                      : '—',
                                  style: GoogleFonts.jetBrainsMono(
                                    fontSize: 12,
                                    color: textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),

                              // Category (Dropdown picker)
                              _buildCategoryCell(
                                product: product,
                                width: colCategoryWidth,
                                isSaving: isSaving,
                                isDark: isDark,
                                textSecondary: textSecondary,
                              ),

                              // Current Stock (Total summary when batch-tracked, Editable otherwise)
                              hasBatchTree
                                  ? _buildDataCell(
                                      width: colStockWidth,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: Tooltip(
                                          message: posL10n.isSi
                                              ? 'Batches වල මුළු එකතුව (පහත Batch පේළි වලින් වෙනස් කරන්න)'
                                              : 'Total of all batches (edit individual batch rows below)',
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 7, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: AppTheme.primaryBlue
                                                  .withValues(alpha: 0.10),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '${posL10n.isSi ? "මුළු:" : "Total:"} ${Formatters.number(totalBatchStock)} ${product.unit}',
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryBlue,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  : _buildInteractiveCell(
                                      rowIndex: rowIndex,
                                      colIndex: ExcelColumns.stock,
                                      width: colStockWidth,
                                      isSaving: isSaving,
                                      alignRight: true,
                                      activeBorderColor: activeBorderColor,
                                      child: _buildStockDisplay(product),
                                    ),

                              // Minimum Stock (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.minStock,
                                width: colMinStockWidth,
                                isSaving: isSaving,
                                alignRight: true,
                                activeBorderColor: activeBorderColor,
                                child: Text(
                                  '${Formatters.number(product.minStock)} ${product.unit}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    color: textSecondary,
                                  ),
                                ),
                              ),

                              // Purchase Cost (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.costPrice,
                                width: colCostWidth,
                                isSaving: isSaving,
                                alignRight: true,
                                activeBorderColor: activeBorderColor,
                                child: Text(
                                  product.costPrice != null
                                      ? Formatters.number(product.costPrice!, decimalPlaces: 2)
                                      : '—',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    color: textSecondary,
                                  ),
                                ),
                              ),

                              // Selling Price (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.price,
                                width: colPriceWidth,
                                isSaving: isSaving,
                                alignRight: true,
                                activeBorderColor: activeBorderColor,
                                child: Text(
                                  Formatters.number(product.price, decimalPlaces: 2),
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: textPrimary,
                                  ),
                                ),
                              ),

                              // Discount (Editable)
                              _buildInteractiveCell(
                                rowIndex: rowIndex,
                                colIndex: ExcelColumns.discount,
                                width: colDiscountWidth,
                                isSaving: isSaving,
                                activeBorderColor: activeBorderColor,
                                child: _buildDiscountDisplay(product),
                              ),

                              // Unit (Dropdown picker)
                              _buildUnitCell(
                                product: product,
                                width: colUnitWidth,
                                isSaving: isSaving,
                                isDark: isDark,
                                textPrimary: textPrimary,
                              ),

                              // Tax / VAT (Dropdown picker)
                              _buildTaxCell(
                                product: product,
                                width: colTaxWidth,
                                defaultRate: (settings.defaultVatRate as double?) ?? 18.0,
                                isDark: isDark,
                                textPrimary: textPrimary,
                              ),

                              // Actions Row
                              _buildDataCell(
                                width: colActionsWidth,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.add_box_outlined, size: 16),
                                      color: AppTheme.primaryGreen,
                                      tooltip: posL10n.restock,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      onPressed: () => _openRestock(product),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 16),
                                      color: AppTheme.primaryBlue,
                                      tooltip: posL10n.edit,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      onPressed: () => _openEditModal(product),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.layers_outlined, size: 16),
                                      color: Colors.purple,
                                      tooltip: posL10n.batches,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      onPressed: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => BatchListScreen(product: product),
                                        ),
                                      ),
                                    ),
                                    if (product.id != null)
                                      IconButton(
                                        icon: const Icon(Icons.history_rounded, size: 17),
                                        color: Colors.teal,
                                        tooltip: 'Stock History',
                                        onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => StockHistoryScreen(
                                              productId: product.id!,
                                              productName: product.name,
                                            ),
                                          ),
                                        ),
                                      ),
                                    IconButton(
                                      icon: const Icon(Icons.archive_outlined, size: 17),
                                      color: AppTheme.errorRed,
                                      tooltip: 'Archive',
                                      onPressed: () => _archiveProduct(product),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                      },
                    ),
                  ),
                ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Cell Renderers & Editors
  // ──────────────────────────────────────────────────────────────────────────

  Widget _buildInteractiveCell({
    required int rowIndex,
    required int colIndex,
    required double width,
    required bool isSaving,
    required Color activeBorderColor,
    required Widget child,
    bool alignRight = false,
  }) {
    final pos = CellPosition(rowIndex, colIndex);
    final isActive = _activeCell == pos;
    final isEditing = _editingCell == pos;
    final isRecentlySaved = _recentlySavedCell == pos;

    return InkWell(
      onTap: widget.isReadOnly
          ? null
          : () {
              if (!isEditing) {
                _activateCell(rowIndex, colIndex);
                _startEditing(rowIndex, colIndex);
              }
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: width,
        height: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: isRecentlySaved
              ? AppTheme.primaryGreen.withValues(alpha: 0.2)
              : null,
          border: isActive
              ? Border.all(
                  color: _cellErrorMessage != null
                      ? AppTheme.errorRed
                      : activeBorderColor,
                  width: 2,
                )
              : null,
        ),
        alignment: alignRight ? Alignment.centerRight : Alignment.centerLeft,
        child: isEditing
            ? _buildCellEditor(colIndex, alignRight)
            : Row(
                mainAxisAlignment:
                    alignRight ? MainAxisAlignment.end : MainAxisAlignment.start,
                children: [
                  Expanded(child: child),
                  if (isSaving)
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    )
                  else if (isRecentlySaved)
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _buildCellEditor(int colIndex, bool alignRight) {
    final isNumeric = colIndex == ExcelColumns.stock ||
        colIndex == ExcelColumns.minStock ||
        colIndex == ExcelColumns.costPrice ||
        colIndex == ExcelColumns.price ||
        colIndex == ExcelColumns.discount;

    return TextField(
      controller: _editController,
      autofocus: true,
      textAlign: alignRight ? TextAlign.right : TextAlign.left,
      keyboardType: isNumeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      inputFormatters: colIndex == ExcelColumns.discount
          ? [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*%?'))]
          : isNumeric
              ? [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*'))]
          : null,
      style: GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: 8),
        border: InputBorder.none,
      ),
    );
  }

  Widget _buildCategoryCell({
    required Product product,
    required double width,
    required bool isSaving,
    required bool isDark,
    required Color textSecondary,
  }) {
    final categories = <String>{
      ...CategoryConstants.mainCategories,
      if (product.category?.isNotEmpty == true) product.category!,
    }.toList()
      ..sort();

    return Container(
      width: width,
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Center(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            value: product.category?.isNotEmpty == true ? product.category : null,
            isDense: true,
            isExpanded: true,
            icon: const Icon(Icons.arrow_drop_down, size: 16),
            hint: Text(context.getLocalizedCategory('General'), style: TextStyle(fontSize: 11.5, color: textSecondary)),
            items: [
              DropdownMenuItem<String?>(
                value: null,
                child: Text(context.getLocalizedCategory('General'), style: const TextStyle(fontSize: 11.5)),
              ),
              ...categories.map((c) => DropdownMenuItem<String?>(
                    value: c,
                    child: Text(
                      context.getLocalizedCategory(c),
                      style: const TextStyle(fontSize: 11.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  )),
            ],
            onChanged: widget.isReadOnly ? null : (newCat) => _updateCategory(product, newCat),
          ),
        ),
      ),
    );
  }

  Widget _buildUnitCell({
    required Product product,
    required double width,
    required bool isSaving,
    required bool isDark,
    required Color textPrimary,
  }) {
    return Container(
      width: width,
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Center(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _availableUnits.contains(product.unit) ? product.unit : _availableUnits.first,
            isDense: true,
            isExpanded: true,
            icon: const Icon(Icons.arrow_drop_down, size: 16),
            items: _availableUnits
                .map((u) => DropdownMenuItem<String>(
                      value: u,
                      child: Text(u, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ))
                .toList(),
            onChanged: widget.isReadOnly
                ? null
                : (newUnit) {
                    if (newUnit != null) _updateUnit(product, newUnit);
                  },
          ),
        ),
      ),
    );
  }

  Widget _buildTaxCell({
    required Product product,
    required double width,
    required double? defaultRate,
    required bool isDark,
    required Color textPrimary,
  }) {
    Color badgeBg;
    Color badgeText;
    String label;

    switch (product.taxStatus) {
      case 'zero_rated':
        badgeBg = Colors.blue.withValues(alpha: 0.15);
        badgeText = Colors.blue.shade700;
        label = '0% ZERO';
        break;
      case 'taxable':
        badgeBg = const Color(0xFF6366F1).withValues(alpha: 0.15);
        badgeText = const Color(0xFF6366F1);
        final rate = product.customTaxRate ?? defaultRate ?? 18.0;
        label = '${rate.toStringAsFixed(0)}% VAT';
        break;
      case 'exempt':
      default: // null or unknown = not opted-in to VAT = exempt
        badgeBg = Colors.amber.withValues(alpha: 0.15);
        badgeText = Colors.amber.shade800;
        label = 'EXEMPT';
        break;
    }

    return Container(
      width: width,
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Center(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: ['taxable', 'zero_rated', 'exempt'].contains(product.taxStatus)
                ? product.taxStatus
                : 'exempt', // null or unknown = not opted-in = exempt
            isDense: true,
            isExpanded: true,
            icon: const Icon(Icons.arrow_drop_down, size: 16),
            selectedItemBuilder: (ctx) => [
              'taxable',
              'zero_rated',
              'exempt',
            ].map((st) {
              return Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeText,
                    ),
                  ),
                ),
              );
            }).toList(),
            items: const [
              DropdownMenuItem<String>(
                value: 'taxable',
                child: Text('Taxable (VAT)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              DropdownMenuItem<String>(
                value: 'zero_rated',
                child: Text('Zero-Rated (0%)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              DropdownMenuItem<String>(
                value: 'exempt',
                child: Text('Exempt', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ],
            onChanged: widget.isReadOnly
                ? null
                : (newStatus) {
                    if (newStatus != null) _updateTaxStatus(product, newStatus);
                  },
          ),
        ),
      ),
    );
  }

  double _effectiveProductStock(Product product) {
    if (product.trackBatches) {
      final batches = product.id != null ? _batchesByProductId[product.id!] : null;
      if (batches != null && batches.isNotEmpty) {
        return batches.fold<double>(0.0, (sum, b) => sum + b.stock);
      }
      return product.calculatedStock;
    }
    return product.stock;
  }

  Widget _buildAlignedChildBatchRow({
    required int rowIndex,
    required Color activeBorderColor,
    required Product product,
    required ProductBatch batch,
    required bool isDark,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
    required double colSelectWidth,
    required double colNameWidth,
    required double colBarcodeWidth,
    required double colCategoryWidth,
    required double colStockWidth,
    required double colMinStockWidth,
    required double colCostWidth,
    required double colPriceWidth,
    required double colDiscountWidth,
    required double colUnitWidth,
    required double colTaxWidth,
    required double colActionsWidth,
  }) {
    final rowBg = isDark
        ? const Color(0xFF0F172A).withValues(alpha: 0.72)
        : const Color(0xFFF1F5F9);
    final costVal = batch.purchasePrice ?? product.costPrice;
    final sellVal = batch.sellingPrice ?? product.price;
    final netVal = batch.netSellingPrice(product.price);
    final stockColor = batch.stock <= 0
        ? AppTheme.errorRed
        : AppTheme.primaryGreen;
    final isBatchSaving = batch.id != null && _savingBatchIds.contains(batch.id!);
    final isSi = ref.read(settingsProvider).languageCode == 'si';

    Future<void> openQuickEdit() async {
      final updated = await showDialog<bool>(
        context: context,
        builder: (_) => QuickEditBatchDialog(batch: batch),
      );
      if (updated == true) {
        await _loadBatches();
        ref.invalidate(productsProvider);
      }
    }

    Future<void> pickExpiryDate() async {
      if (widget.isReadOnly || batch.id == null) return;
      final picked = await showDatePicker(
        context: context,
        initialDate: batch.expiryDate ?? DateTime.now().add(const Duration(days: 180)),
        firstDate: DateTime(2015),
        lastDate: DateTime(2050),
      );
      if (picked != null && mounted) {
        setState(() => _savingBatchIds.add(batch.id!));
        try {
          await ref.read(batchActionsProvider).updateBatch(
                batch.copyWith(expiryDate: picked, updatedAt: DateTime.now()),
              );
          await _loadBatches();
          ref.invalidate(productsProvider);
        } finally {
          if (mounted) setState(() => _savingBatchIds.remove(batch.id!));
        }
      }
    }

    Future<void> confirmDeleteBatch() async {
      if (batch.id == null || product.id == null) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isSi ? 'Batch එක ඉවත් කරන්නද?' : 'Delete Batch?'),
          content: Text(
            isSi
                ? 'Batch "${batch.batchNumber}" ඉවත් කිරීමට ඔබට විශ්වාසද?'
                : 'Are you sure you want to delete batch "${batch.batchNumber}"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(isSi ? 'නැත' : 'Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isSi ? 'ඉවත් කරන්න' : 'Delete'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) {
        await ref.read(batchActionsProvider).deleteBatch(batch.id!, product.id!);
        await _loadBatches();
      }
    }

    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: rowBg,
        border: Border(
          bottom: BorderSide(color: borderColor, width: 0.8),
        ),
      ),
      child: Row(
        children: [
          SizedBox(width: colSelectWidth),
          // Batch Name / Number (Inline Editable!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.name,
            width: colNameWidth,
            isSaving: isBatchSaving,
            activeBorderColor: activeBorderColor,
            child: Row(
              children: [
                const SizedBox(width: 8),
                const Icon(Icons.subdirectory_arrow_right_rounded,
                    size: 16, color: Colors.purple),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Batch: ${batch.batchNumber}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          // Batch Barcode (Inline Editable!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.barcode,
            width: colBarcodeWidth,
            isSaving: isBatchSaving,
            activeBorderColor: activeBorderColor,
            child: Text(
              batch.barcode,
              style: GoogleFonts.jetBrainsMono(
                  fontSize: 11.5, color: textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // Expiry aligned under Category column (Click to pick date!)
          _buildDataCell(
            width: colCategoryWidth,
            child: InkWell(
              onTap: widget.isReadOnly ? null : pickExpiryDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_outlined,
                      size: 13,
                      color: batch.isExpired
                          ? AppTheme.errorRed
                          : (batch.expiresSoon ? Colors.orange : textSecondary),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        batch.expiryDate != null
                            ? '${batch.expiryDate!.year}-${batch.expiryDate!.month.toString().padLeft(2, '0')}-${batch.expiryDate!.day.toString().padLeft(2, '0')}'
                            : (isSi ? '+ කල් ඉකුත් දිනය' : '+ Set EXP'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: batch.isExpired || batch.expiresSoon
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: batch.isExpired
                              ? AppTheme.errorRed
                              : (batch.expiresSoon
                                  ? Colors.orange
                                  : textSecondary),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Batch Stock (Inline Editable!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.stock,
            width: colStockWidth,
            isSaving: isBatchSaving,
            alignRight: true,
            activeBorderColor: activeBorderColor,
            child: Text(
              '${Formatters.number(batch.stock)} ${product.unit}',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: stockColor,
              ),
            ),
          ),
          SizedBox(width: colMinStockWidth),
          // Batch Cost (Inline Editable!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.costPrice,
            width: colCostWidth,
            isSaving: isBatchSaving,
            alignRight: true,
            activeBorderColor: activeBorderColor,
            child: Text(
              costVal != null
                  ? Formatters.number(costVal, decimalPlaces: 2)
                  : '—',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(fontSize: 12, color: textSecondary),
            ),
          ),
          // Batch Selling Price (Inline Editable!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.price,
            width: colPriceWidth,
            isSaving: isBatchSaving,
            alignRight: true,
            activeBorderColor: activeBorderColor,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Formatters.number(sellVal, decimalPlaces: 2),
                  style: GoogleFonts.inter(
                    fontSize: batch.hasBatchDiscount ? 10.5 : 12.5,
                    fontWeight: batch.hasBatchDiscount
                        ? FontWeight.w500
                        : FontWeight.w700,
                    color: batch.hasBatchDiscount ? textSecondary : textPrimary,
                    decoration: batch.hasBatchDiscount
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (batch.hasBatchDiscount)
                  Text(
                    Formatters.number(netVal, decimalPlaces: 2),
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
              ],
            ),
          ),
          // Batch-specific Discount (Inline Editable — e.g. 20 or 10%!)
          _buildInteractiveCell(
            rowIndex: rowIndex,
            colIndex: ExcelColumns.discount,
            width: colDiscountWidth,
            isSaving: isBatchSaving,
            activeBorderColor: activeBorderColor,
            child: _buildBatchDiscountDisplay(batch),
          ),
          SizedBox(width: colUnitWidth + colTaxWidth),
          // Edit & Delete Batch actions
          _buildDataCell(
            width: colActionsWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: openQuickEdit,
                  tooltip: isSi ? 'Batch සංස්කරණය' : 'Edit Batch',
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  color: AppTheme.primaryBlue,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                ),
                IconButton(
                  onPressed: widget.isReadOnly ? null : confirmDeleteBatch,
                  tooltip: isSi ? 'Batch ඉවත් කරන්න' : 'Delete Batch',
                  icon: const Icon(Icons.delete_outline_rounded, size: 15),
                  color: AppTheme.errorRed,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStockDisplay(Product product) {
    final stock = _effectiveProductStock(product);
    final isOut = stock <= 0;
    final isLow = stock > 0 && stock <= product.minStock;

    Color badgeColor = AppTheme.primaryGreen;
    if (isOut) {
      badgeColor = AppTheme.errorRed;
    } else if (isLow) {
      badgeColor = Colors.amber.shade700;
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(right: 6),
          decoration: BoxDecoration(
            color: badgeColor,
            shape: BoxShape.circle,
          ),
        ),
        Flexible(
          child: Text(
            '${Formatters.number(stock)} ${product.unit}',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: badgeColor,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildBatchDiscountDisplay(ProductBatch batch) {
    if (batch.discountValue <= 0) {
      return Center(
        child: Text(
          '—',
          style: GoogleFonts.inter(fontSize: 12, color: Colors.grey),
        ),
      );
    }
    final isPct = batch.discountType == 'percentage';
    final valStr = batch.discountValue == batch.discountValue.roundToDouble()
        ? batch.discountValue.toInt().toString()
        : batch.discountValue.toStringAsFixed(2);
    final label = isPct ? '$valStr%' : 'Rs. $valStr';

    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.orange.shade800,
          ),
        ),
      ),
    );
  }

  Widget _buildDiscountDisplay(Product product) {
    if (product.trackBatches && product.id != null) {
      final batches = _batchesByProductId[product.id!] ?? const <ProductBatch>[];
      final discountedCount = batches.where((b) => b.discountValue > 0).length;
      if (discountedCount > 0) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        return Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.purple.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              isSi ? 'Batches ($discountedCount)' : '$discountedCount Batch',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: Colors.purple,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
      return Center(
        child: Text('—', style: GoogleFonts.inter(fontSize: 12, color: Colors.grey)),
      );
    }
    try {
      final activeDiscount = ref.watch(discountsProvider.notifier).getActiveDiscountSync(product.id ?? 0);
      if (activeDiscount == null || activeDiscount.discountValue <= 0) {
        return Center(
          child: Text('—', style: GoogleFonts.inter(fontSize: 12, color: Colors.grey)),
        );
      }

      final isPct = activeDiscount.discountType == 'percentage';
      final valStr = activeDiscount.discountValue == activeDiscount.discountValue.roundToDouble()
          ? activeDiscount.discountValue.toInt().toString()
          : activeDiscount.discountValue.toStringAsFixed(2);
      final label = isPct ? '$valStr%' : 'Rs. $valStr';

      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.orange.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Colors.orange.shade800,
            ),
          ),
        ),
      );
    } catch (_) {
      return Center(
        child: Text('—', style: GoogleFonts.inter(fontSize: 12, color: Colors.grey)),
      );
    }
  }

  Widget _buildHeaderCell({required double width, required Widget child}) {
    return SizedBox(
      width: width,
      height: double.infinity,
      child: child,
    );
  }

  Widget _buildDataCell({required double width, required Widget child}) {
    return SizedBox(
      width: width,
      height: double.infinity,
      child: child,
    );
  }

  Widget _buildSortableHeader({
    required String title,
    required String columnKey,
    required double width,
    required Color textPrimary,
    bool alignRight = false,
  }) {
    final isSorted = widget.sortColumn == columnKey;

    return InkWell(
      onTap: () {
        final newAsc = isSorted ? !widget.sortAscending : true;
        widget.onSort(columnKey, newAsc);
      },
      child: Container(
        width: width,
        height: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          mainAxisAlignment:
              alignRight ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isSorted ? AppTheme.primaryGreen : textPrimary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isSorted
                  ? (widget.sortAscending
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded)
                  : Icons.unfold_more_rounded,
              size: 14,
              color: isSorted ? AppTheme.primaryGreen : Colors.grey.shade500,
            ),
          ],
        ),
      ),
    );
  }
}
