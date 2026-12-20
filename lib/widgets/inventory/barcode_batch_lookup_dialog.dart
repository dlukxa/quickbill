import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../models/product.dart';
import '../../models/product_batch.dart';
import '../../providers/batch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';

/// Employee-friendly Barcode Batch Lookup, Quick Edit, and Add Batch dialog.
class BarcodeBatchLookupDialog extends ConsumerStatefulWidget {
  final String? initialBarcode;
  final VoidCallback? onCreateProduct;

  const BarcodeBatchLookupDialog({
    super.key,
    this.initialBarcode,
    this.onCreateProduct,
  });

  @override
  ConsumerState<BarcodeBatchLookupDialog> createState() =>
      _BarcodeBatchLookupDialogState();
}

class _BarcodeBatchLookupDialogState
    extends ConsumerState<BarcodeBatchLookupDialog> {
  final _barcodeController = TextEditingController();
  final _barcodeFocus = FocusNode();
  bool _isLoading = false;
  bool _hasSearched = false;
  Product? _product;
  List<ProductBatch> _batches = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialBarcode != null && widget.initialBarcode!.isNotEmpty) {
      _barcodeController.text = widget.initialBarcode!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchBarcode(widget.initialBarcode!);
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _barcodeFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _barcodeFocus.dispose();
    super.dispose();
  }

  Future<void> _searchBarcode(String raw) async {
    final code = raw.trim();
    if (code.isEmpty) return;

    setState(() {
      _isLoading = true;
      _hasSearched = true;
    });

    try {
      final db = DatabaseService.instance;
      Product? found = await db.getProductByBarcode(code, 1);
      if (found == null) {
        final batch = await db.getBatchByBarcode(code);
        if (batch != null) {
          found = await db.getProductById(batch.productId);
        }
      }

      List<ProductBatch> batches = [];
      if (found?.id != null) {
        batches = await db.getProductBatches(found!.id!);
      }

      if (mounted) {
        setState(() {
          _product = found;
          _batches = batches;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openEditBatch(ProductBatch batch) async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => QuickEditBatchDialog(batch: batch),
    );
    if (updated == true) {
      await _searchBarcode(_barcodeController.text);
      ref.invalidate(productsProvider);
    }
  }

  Future<void> _openAddBatch() async {
    if (_product?.id == null) return;
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => QuickAddBatchDialog(
        product: _product!,
        defaultBarcode: _barcodeController.text.trim(),
      ),
    );
    if (added == true) {
      await _searchBarcode(_barcodeController.text);
      ref.invalidate(productsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_scanner, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Barcode Batch & Price Lookup',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _barcodeController,
                      focusNode: _barcodeFocus,
                      decoration: const InputDecoration(
                        hintText: 'Scan or enter barcode...',
                        prefixIcon: Icon(Icons.barcode_reader),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: _searchBarcode,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: () => _searchBarcode(_barcodeController.text),
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Find'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_isLoading)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else if (_hasSearched && _product == null)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.inventory_2_outlined,
                            size: 48, color: Colors.grey),
                        const SizedBox(height: 8),
                        Text(
                          'No product found for barcode "${_barcodeController.text.trim()}"',
                          style: const TextStyle(fontSize: 15),
                        ),
                        if (widget.onCreateProduct != null) ...[
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onCreateProduct!();
                            },
                            icon: const Icon(Icons.add),
                            label: const Text('Create New Product'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else if (_product != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.teal.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.teal.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _product!.name,
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Barcode: ${_product!.baseBarcode ?? _barcodeController.text.trim()} • Total Stock: ${_batches.fold<double>(0, (s, b) => s + b.stock).toStringAsFixed(2)}',
                              style: TextStyle(
                                  fontSize: 13, color: Colors.grey.shade700),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _openAddBatch,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add Batch'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Batches (${_batches.length})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _batches.isEmpty
                      ? const Center(child: Text('No batches recorded yet.'))
                      : ListView.separated(
                          itemCount: _batches.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final b = _batches[i];
                            final mfg = b.productionDate != null
                                ? DateFormat('yyyy-MM-dd').format(b.productionDate!)
                                : '-';
                            final exp = b.expiryDate != null
                                ? DateFormat('yyyy-MM-dd').format(b.expiryDate!)
                                : '-';
                            final sellPrice = (b.sellingPrice ?? 0).toStringAsFixed(2);
                            final costPrice = (b.purchasePrice ?? 0).toStringAsFixed(2);
                            return ListTile(
                              dense: true,
                              title: Text(
                                'Batch ${b.batchNumber} • Rs. $sellPrice',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                'Qty: ${b.stock} • Cost: Rs. $costPrice • MFG: $mfg • EXP: $exp',
                              ),
                              trailing: TextButton.icon(
                                onPressed: () => _openEditBatch(b),
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: const Text('Edit'),
                              ),
                            );
                          },
                        ),
                ),
              ] else
                const Expanded(
                  child: Center(
                    child: Text(
                      'Scan a barcode or type it above and press Enter.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class QuickEditBatchDialog extends ConsumerStatefulWidget {
  final ProductBatch batch;

  const QuickEditBatchDialog({super.key, required this.batch});

  @override
  ConsumerState<QuickEditBatchDialog> createState() =>
      _QuickEditBatchDialogState();
}

class _QuickEditBatchDialogState extends ConsumerState<QuickEditBatchDialog> {
  late final TextEditingController _batchNoController;
  late final TextEditingController _barcodeController;
  late final TextEditingController _costController;
  late final TextEditingController _priceController;
  late final TextEditingController _qtyController;
  late final TextEditingController _discountController;
  String _discountType = 'fixed';
  DateTime? _mfgDate;
  DateTime? _expDate;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _batchNoController =
        TextEditingController(text: widget.batch.batchNumber);
    _barcodeController = TextEditingController(text: widget.batch.barcode);
    _costController = TextEditingController(
        text: (widget.batch.purchasePrice ?? 0).toStringAsFixed(2));
    _priceController = TextEditingController(
        text: (widget.batch.sellingPrice ?? 0).toStringAsFixed(2));
    _qtyController = TextEditingController(
        text: widget.batch.stock.toString());
    _discountType = widget.batch.discountType;
    _discountController = TextEditingController(
      text: widget.batch.discountValue > 0
          ? (widget.batch.discountValue ==
                  widget.batch.discountValue.roundToDouble()
              ? widget.batch.discountValue.toInt().toString()
              : widget.batch.discountValue.toString())
          : '',
    );
    _mfgDate = widget.batch.productionDate;
    _expDate = widget.batch.expiryDate;
  }

  @override
  void dispose() {
    _batchNoController.dispose();
    _barcodeController.dispose();
    _costController.dispose();
    _priceController.dispose();
    _qtyController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cost = double.tryParse(_costController.text.trim());
    final price = double.tryParse(_priceController.text.trim());
    final qty = double.tryParse(_qtyController.text.trim());
    if (cost == null || cost < 0 || price == null || price < 0 || qty == null || qty < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter valid buying price, selling price, and quantity.')),
      );
      return;
    }

    final discVal = double.tryParse(_discountController.text.trim()) ?? 0.0;
    if (discVal < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Discount cannot be negative.')),
      );
      return;
    }
    if (_discountType == 'percentage' && discVal > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Percentage discount cannot exceed 100%.')),
      );
      return;
    }
    if (_discountType == 'fixed' && discVal > price) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Discount (Rs. ${discVal.toStringAsFixed(2)}) cannot exceed Selling Price (Rs. ${price.toStringAsFixed(2)}).')),
      );
      return;
    }

    double effectivePrice = price;
    if (discVal > 0) {
      effectivePrice = _discountType == 'percentage'
          ? (price * (1 - (discVal / 100)))
          : (price - discVal);
    }

    if (cost > 0 && effectivePrice < cost) {
      final confirmLoss = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Selling Below Buying Price'),
          content: Text(
            'Final selling price (Rs. ${effectivePrice.toStringAsFixed(2)}) is lower than buying price (Rs. ${cost.toStringAsFixed(2)}). Are you sure you want to save at a loss?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save Anyway'),
            ),
          ],
        ),
      );
      if (confirmLoss != true) return;
    }

    setState(() => _saving = true);
    try {
      final updated = widget.batch.copyWith(
        batchNumber: _batchNoController.text.trim().isEmpty
            ? widget.batch.batchNumber
            : _batchNoController.text.trim(),
        barcode: _barcodeController.text.trim().isEmpty
            ? widget.batch.barcode
            : _barcodeController.text.trim(),
        purchasePrice: cost,
        sellingPrice: price,
        discountValue: discVal <= 0 ? 0.0 : discVal,
        discountType: _discountType,
        stock: qty,
        productionDate: _mfgDate,
        expiryDate: _expDate,
        updatedAt: DateTime.now(),
      );
      await ref.read(batchActionsProvider).updateBatch(updated);
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    return AlertDialog(
      title: Text(isSi
          ? 'Batch සංස්කරණය (${widget.batch.batchNumber})'
          : 'Edit Batch ${widget.batch.batchNumber}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _batchNoController,
              decoration: InputDecoration(
                labelText: isSi ? 'Batch අංකය' : 'Batch Number',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _barcodeController,
              decoration: InputDecoration(
                labelText: isSi ? 'Batch බාර්කෝඩ් අංකය' : 'Batch Barcode',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _costController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: isSi ? 'ගත් මිල (Rs.)' : 'Buying Price (Rs.)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _priceController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: isSi ? 'විකුණුම් මිල (Rs.)' : 'Selling Price (Rs.)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _qtyController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: isSi ? 'තොග ප්‍රමාණය (Stock)' : 'Quantity (Stock)',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _discountController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: isSi ? 'Batch වට්ටම (අවශ්‍ය නම්)' : 'Batch Discount (Optional)',
                      prefixText: _discountType == 'fixed' ? 'Rs. ' : null,
                      suffixText: _discountType == 'percentage' ? '%' : null,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _discountType,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: isSi ? 'වර්ගය' : 'Type',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'fixed', child: Text('Rs.')),
                      DropdownMenuItem(value: 'percentage', child: Text('%')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _discountType = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _mfgDate ?? DateTime.now(),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null) setState(() => _mfgDate = picked);
                    },
                    child: Text(_mfgDate == null
                        ? (isSi ? 'නිෂ්පාදිත දිනය' : 'MFG Date')
                        : DateFormat('yyyy-MM-dd').format(_mfgDate!)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _expDate ?? DateTime.now(),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2050),
                      );
                      if (picked != null) setState(() => _expDate = picked);
                    },
                    child: Text(_expDate == null
                        ? (isSi ? 'කල් ඉකුත්වන දිනය' : 'EXP Date')
                        : DateFormat('yyyy-MM-dd').format(_expDate!)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(isSi ? 'Batch Save කරන්න' : 'Save Batch'),
        ),
      ],
    );
  }
}

class QuickAddBatchDialog extends ConsumerStatefulWidget {
  final Product product;
  final String defaultBarcode;

  const QuickAddBatchDialog({
    super.key,
    required this.product,
    required this.defaultBarcode,
  });

  @override
  ConsumerState<QuickAddBatchDialog> createState() =>
      _QuickAddBatchDialogState();
}

class _QuickAddBatchDialogState extends ConsumerState<QuickAddBatchDialog> {
  final _batchNoController = TextEditingController();
  final _costController = TextEditingController();
  final _priceController = TextEditingController();
  final _qtyController = TextEditingController();
  DateTime? _mfgDate;
  DateTime? _expDate;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _costController.text = (widget.product.costPrice ?? 0).toStringAsFixed(2);
    _priceController.text = widget.product.price.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _batchNoController.dispose();
    _costController.dispose();
    _priceController.dispose();
    _qtyController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cost = double.tryParse(_costController.text.trim()) ?? 0;
    final price = double.tryParse(_priceController.text.trim());
    final qty = double.tryParse(_qtyController.text.trim());

    if (price == null || price < 0 || qty == null || qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please enter valid selling price and quantity.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final existingBatches =
          await DatabaseService.instance.getProductBatches(widget.product.id!);
      if (existingBatches.isEmpty && widget.product.stock > 0) {
        final initialBatch = ProductBatch(
          productId: widget.product.id!,
          batchNumber: 'OLD-${widget.product.id}',
          barcode: widget.product.baseBarcode ?? '',
          purchasePrice: widget.product.costPrice ?? 0,
          sellingPrice: widget.product.price,
          stock: widget.product.stock,
          initialStock: widget.product.stock,
          productionDate: widget.product.productionDate,
          expiryDate: widget.product.expiryDate,
          purchaseDate: widget.product.createdAt,
          branchId: widget.product.branchId,
        );
        await ref.read(batchActionsProvider).addBatch(initialBatch);
      }

      final batchNo = _batchNoController.text.trim().isEmpty
          ? 'B-${DateTime.now().millisecondsSinceEpoch}'
          : _batchNoController.text.trim();
      final batch = ProductBatch(
        productId: widget.product.id!,
        batchNumber: batchNo,
        barcode: widget.defaultBarcode.isEmpty
            ? (widget.product.baseBarcode ?? '')
            : widget.defaultBarcode,
        purchasePrice: cost,
        sellingPrice: price,
        stock: qty,
        initialStock: qty,
        productionDate: _mfgDate,
        expiryDate: _expDate,
        purchaseDate: DateTime.now(),
        branchId: widget.product.branchId,
      );
      await ref.read(batchActionsProvider).addBatch(batch);

      // Ensure trackBatches is enabled on the product so POS shows both old & new batches
      if (!widget.product.trackBatches) {
        await ref.read(productActionsProvider).updateProduct(
              widget.product.copyWith(trackBatches: true),
            );
      }
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Add Batch — ${widget.product.name}'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _batchNoController,
              decoration: const InputDecoration(
                labelText: 'Batch Number (optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _costController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Cost Price (Rs.)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _priceController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Selling Price (Rs.)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _qtyController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Received Quantity',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _mfgDate ?? DateTime.now(),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null) setState(() => _mfgDate = picked);
                    },
                    child: Text(_mfgDate == null
                        ? 'MFG Date'
                        : DateFormat('yyyy-MM-dd').format(_mfgDate!)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _expDate ?? DateTime.now(),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2050),
                      );
                      if (picked != null) setState(() => _expDate = picked);
                    },
                    child: Text(_expDate == null
                        ? 'EXP Date'
                        : DateFormat('yyyy-MM-dd').format(_expDate!)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Add Batch'),
        ),
      ],
    );
  }
}
