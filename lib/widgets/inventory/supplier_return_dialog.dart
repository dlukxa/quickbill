import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../models/product.dart';
import '../../models/product_batch.dart';
import '../../models/supplier.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/expiry_provider.dart';
import '../../providers/product_provider.dart';
import '../../providers/report_provider.dart';
import '../../providers/supplier_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../sinhala_transliteration_input.dart';

/// Unified dialog for recording Distributor/Supplier Returns (Credit Note / Cash
/// Refund / Replacement) as well as Internal Expired or Damaged Stock Write-Offs.
class SupplierReturnDialog extends ConsumerStatefulWidget {
  final int? initialSupplierId;
  final Product? initialProduct;
  final ProductBatch? initialBatch;
  final bool initialIsSupplierReturn;
  final String initialReason;

  const SupplierReturnDialog({
    super.key,
    this.initialSupplierId,
    this.initialProduct,
    this.initialBatch,
    this.initialIsSupplierReturn = true,
    this.initialReason = 'expired',
  });

  @override
  ConsumerState<SupplierReturnDialog> createState() =>
      _SupplierReturnDialogState();
}

class _SupplierReturnDialogState extends ConsumerState<SupplierReturnDialog> {
  final _qtyController = TextEditingController();
  final _unitCostController = TextEditingController();
  final _notesController = TextEditingController();
  final _productSearchController = TextEditingController();

  late bool _isSupplierReturn;
  int? _selectedSupplierId;
  Product? _selectedProduct;
  List<ProductBatch> _productBatches = [];
  ProductBatch? _selectedBatch;
  late String _reason;
  String _settlementType = 'credit_note';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _isSupplierReturn = widget.initialIsSupplierReturn;
    _selectedSupplierId = widget.initialSupplierId;
    _selectedProduct = widget.initialProduct;
    _selectedBatch = widget.initialBatch;
    _reason = widget.initialReason;

    if (_selectedBatch != null) {
      _unitCostController.text =
          (_selectedBatch!.purchasePrice ?? _selectedProduct?.costPrice ?? 0)
              .toStringAsFixed(2);
    } else if (_selectedProduct != null) {
      _unitCostController.text =
          (_selectedProduct!.costPrice ?? 0).toStringAsFixed(2);
    }

    if (_selectedProduct?.id != null) {
      _loadBatchesForProduct(_selectedProduct!.id!);
    }
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _unitCostController.dispose();
    _notesController.dispose();
    _productSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadBatchesForProduct(int productId) async {
    final batches = await DatabaseService.instance.getProductBatches(productId);
    final activeBatches = batches.where((b) => b.stock > 0).toList();
    // Sort expired / expiring soon batches first for visibility
    activeBatches.sort((a, b) {
      if (a.expiryDate == null && b.expiryDate == null) return 0;
      if (a.expiryDate == null) return 1;
      if (b.expiryDate == null) return -1;
      return a.expiryDate!.compareTo(b.expiryDate!);
    });
    if (!mounted) return;
    setState(() {
      _productBatches = activeBatches;
      if (_selectedBatch != null) {
        final match = activeBatches.where((b) => b.id == _selectedBatch!.id);
        _selectedBatch = match.isNotEmpty ? match.first : null;
      } else if (activeBatches.isNotEmpty &&
          (_selectedProduct?.trackBatches == true || activeBatches.length == 1)) {
        _selectedBatch = activeBatches.first;
      }
      if (_selectedBatch != null) {
        _unitCostController.text =
            (_selectedBatch!.purchasePrice ?? _selectedProduct?.costPrice ?? 0)
                .toStringAsFixed(2);
      }
    });
  }

  double get _availableStock {
    if (_selectedBatch != null) return _selectedBatch!.stock;
    return _selectedProduct?.stock ?? 0.0;
  }

  Future<void> _submit() async {
    if (_selectedProduct?.id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a product.')),
      );
      return;
    }
    if (_isSupplierReturn && _selectedSupplierId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a supplier / distributor.')),
      );
      return;
    }
    if (_productBatches.isNotEmpty && _selectedBatch == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select the affected batch.')),
      );
      return;
    }

    final qty = double.tryParse(_qtyController.text.trim());
    final unitCost = double.tryParse(_unitCostController.text.trim()) ?? 0.0;
    if (qty == null || qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid quantity > 0.')),
      );
      return;
    }
    if (qty > _availableStock + 0.0001) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Quantity ($qty) exceeds available stock (${_availableStock.toStringAsFixed(2)}).',
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final branchId = ref.read(currentBranchIdProvider);
      final employeeId = ref.read(currentEmployeeProvider).value?.id;

      await DatabaseService.instance.recordSupplierReturnOrWastage(
        productId: _selectedProduct!.id!,
        batchId: _selectedBatch?.id,
        branchId: branchId,
        quantity: qty,
        reason: _reason,
        isSupplierReturn: _isSupplierReturn,
        supplierId: _selectedSupplierId,
        settlementType: _settlementType,
        unitCost: unitCost,
        notes: _notesController.text.trim(),
        employeeId: employeeId,
      );

      ref.invalidate(productsProvider);
      ref.invalidate(lowStockProductsProvider);
      ref.invalidate(suppliersProvider);
      ref.invalidate(supplierReturnsProvider);
      ref.invalidate(stockExpiryItemsProvider);

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(productsProvider);
    final suppliersAsync = ref.watch(suppliersProvider);

    return AlertDialog(
      title: Text(
        _isSupplierReturn
            ? 'Return Goods to Distributor / Supplier'
            : 'Record Expired / Damaged Wastage',
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Flow Mode Toggle
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.local_shipping_outlined, size: 16),
                    label: Text('Return to Supplier'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.delete_outline, size: 16),
                    label: Text('Expired / Damaged Loss'),
                  ),
                ],
                selected: {_isSupplierReturn},
                onSelectionChanged: (s) =>
                    setState(() => _isSupplierReturn = s.first),
              ),
              const SizedBox(height: 14),

              // Supplier Dropdown (when returning to distributor)
              if (_isSupplierReturn) ...[
                suppliersAsync.when(
                  data: (suppliers) => DropdownButtonFormField<int>(
                    initialValue: suppliers.any((s) => s.id == _selectedSupplierId)
                        ? _selectedSupplierId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Distributor / Supplier *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: suppliers
                        .where((s) => s.id != null)
                        .map((Supplier s) => DropdownMenuItem<int>(
                              value: s.id!,
                              child: Text(
                                '${s.name} (Pending: ${Formatters.currency(s.totalPending)})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (val) =>
                        setState(() => _selectedSupplierId = val),
                  ),
                  loading: () => const LinearProgressIndicator(),
                  error: (_, __) => const Text('Failed to load suppliers'),
                ),
                const SizedBox(height: 12),
              ],

              // Product Search (Name / Barcode + EN / සිං) + Selector
              SinglishTextField(
                controller: _productSearchController,
                showSuggestionBanner: false,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search product by name or scan barcode...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: _productSearchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            _productSearchController.clear();
                            setState(() {});
                          },
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              productsAsync.when(
                data: (products) {
                  final q = _productSearchController.text.trim().toLowerCase();
                  final filtered = products.where((p) {
                    if (p.id == null || p.stock <= 0) return false;
                    if (q.isEmpty) return true;
                    return p.name.toLowerCase().contains(q) ||
                        (p.baseBarcode ?? '').toLowerCase().contains(q);
                  }).toList();
                  return DropdownButtonFormField<int>(
                    initialValue: filtered.any((p) => p.id == _selectedProduct?.id)
                        ? _selectedProduct!.id
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Product *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: filtered
                        .map((p) => DropdownMenuItem<int>(
                              value: p.id!,
                              child: Text(
                                '${p.name} (Stock: ${p.stock} ${p.unit})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (pid) {
                      if (pid == null) return;
                      final prod = filtered.firstWhere((p) => p.id == pid);
                      setState(() {
                        _selectedProduct = prod;
                        _selectedBatch = null;
                        _productBatches = [];
                        _unitCostController.text =
                            (prod.costPrice ?? 0).toStringAsFixed(2);
                      });
                      _loadBatchesForProduct(pid);
                    },
                  );
                },
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const Text('Failed to load products'),
              ),

              // Batch Selector (if product has active batches)
              if (_productBatches.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue:
                      _productBatches.any((b) => b.id == _selectedBatch?.id)
                          ? _selectedBatch!.id
                          : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Batch (Expired / Damaged) *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: _productBatches.map((b) {
                    final expStr = b.expiryDate != null
                        ? DateFormat('yyyy-MM-dd').format(b.expiryDate!)
                        : 'No EXP';
                    final tag = b.isExpired
                        ? ' [EXPIRED]'
                        : b.expiresSoon
                            ? ' [EXP SOON]'
                            : '';
                    return DropdownMenuItem<int>(
                      value: b.id!,
                      child: Text(
                        '${b.batchNumber} • Qty: ${b.stock} • EXP: $expStr$tag',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: b.isExpired ? Colors.red : null,
                          fontWeight:
                              b.isExpired ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    );
                  }).toList(),
                  onChanged: (bid) {
                    if (bid == null) return;
                    final batch =
                        _productBatches.firstWhere((b) => b.id == bid);
                    setState(() {
                      _selectedBatch = batch;
                      _unitCostController.text = (batch.purchasePrice ??
                              _selectedProduct?.costPrice ??
                              0)
                          .toStringAsFixed(2);
                    });
                  },
                ),
              ],
              const SizedBox(height: 12),

              // Reason & Settlement Row
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _reason,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Reason',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'expired', child: Text('Expired')),
                        DropdownMenuItem(value: 'damaged', child: Text('Damaged')),
                        DropdownMenuItem(value: 'spoiled', child: Text('Spoiled')),
                        DropdownMenuItem(
                            value: 'unsold', child: Text('Unsold / Overstock')),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _reason = val);
                      },
                    ),
                  ),
                  if (_isSupplierReturn) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _settlementType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Settlement',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'credit_note',
                            child: Text('Deduct Supplier Balance'),
                          ),
                          DropdownMenuItem(
                            value: 'cash_refund',
                            child: Text('Cash Refund'),
                          ),
                          DropdownMenuItem(
                            value: 'replacement',
                            child: Text('Stock Replacement'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _settlementType = val);
                          }
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // Quantity & Unit Cost
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qtyController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText:
                            'Quantity * (Max: ${_availableStock.toStringAsFixed(2)})',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _unitCostController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Unit Cost (Rs.)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SinglishTextFormField(
                controller: _notesController,
                showSuggestionBanner: false,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes / Reference (optional)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isSupplierReturn ? 'Confirm Return' : 'Confirm Write-Off'),
        ),
      ],
    );
  }
}
