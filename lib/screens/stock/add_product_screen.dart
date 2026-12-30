import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../generated/l10n/app_localizations.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/product_provider.dart';
import '../../services/barcode_service.dart';
import '../../widgets/app_card.dart';
import '../../widgets/gradient_button.dart';
import '../../utils/region_utils.dart';
import '../../widgets/animate_in.dart';
import '../../providers/preference_provider.dart';
import '../../services/category_detection_service.dart';
import '../../utils/category_icon_util.dart';
import '../../services/auth_service.dart';
import '../../services/storage_service.dart';
import '../../utils/category_constants.dart';
import '../../utils/l10n_extensions.dart';
import '../../services/yolo_world_service.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import '../../services/local_media_storage_service.dart';
import '../../providers/supplier_provider.dart';
import '../../services/sinhala_search_service.dart';
import '../../services/sinhala_transliteration_service.dart';
import '../../models/product_batch.dart';
import '../../models/discount.dart';
import '../../providers/batch_provider.dart';
import '../../providers/discount_provider.dart';
import '../../providers/minimized_product_draft_provider.dart';
import '../../services/database_service.dart';
import '../../widgets/inventory/stock_increase_reason_dialog.dart';
import '../../widgets/sinhala_transliteration_input.dart';
import '../../widgets/sinhala_input_field.dart';
import '../../widgets/inventory/barcode_batch_lookup_dialog.dart';
import '../../utils/category_search_util.dart';
import '../../utils/pos_l10n.dart';
import '../../services/smart_intelligence_service.dart';

class AddProductScreen extends ConsumerStatefulWidget {
  final Product? product;
  final String? initialBarcode;
  final String? initialName;
  final MinimizedProductDraft? restoreDraft;
  const AddProductScreen({
    super.key,
    this.product,
    this.initialBarcode,
    this.initialName,
    this.restoreDraft,
  });

  @override
  ConsumerState<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends ConsumerState<AddProductScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _nameSinhalaController = TextEditingController();
  final _nameEnglishController = TextEditingController();
  final _searchAliasesController = TextEditingController();
  final _barcodeController = TextEditingController();
  final _priceController = TextEditingController();
  final _wholesalePriceController = TextEditingController();
  final _costPriceController = TextEditingController();
  final _stockController = TextEditingController(text: '0');
  final _minStockController = TextEditingController(text: '10.0');

  // Multi-Mode Selling
  bool _allowLoose = false;
  bool _allowPack = false;
  final _packSizeController = TextEditingController(text: '1.0');
  String _packSizeUnit = 'kg';
  String _packUnit = 'pack';
  final _packPriceController = TextEditingController();
  final _packCostPriceController = TextEditingController();
 
  String? _selectedCategory;
  String _selectedUnit = 'pcs';
  String _productType = 'product';
  bool _trackBatches = false;
  DateTime? _mfgDate;
  DateTime? _expDate;
  final _discountController = TextEditingController();
  String _discountType = 'fixed'; // 'fixed' | 'percentage'
  final _nameSinhalaFormatter = SinhalaInputFormatter(enabled: false);
  int? _selectedSupplierId;
  bool _isSubmitting = false;
  String? _imagePath;
  final ImagePicker _picker = ImagePicker();
  bool _isDetecting = false;
  YoloWorldDetection? _detectedResult;
  final _categorySearchController = TextEditingController();
  bool _showAdvancedBilingual = false;

  // Tax & VAT Classification — defaults to 'exempt': user must explicitly opt a product in to VAT
  String _taxStatus = 'exempt';
  final _customTaxRateController = TextEditingController();
 
  @override
  void initState() {
    super.initState();
    final savedDraft = ref.read(minimizedProductDraftProvider);
    final matchingSavedDraft = savedDraft != null &&
            ((widget.product == null && savedDraft.editingProduct == null) ||
                (widget.product != null &&
                    savedDraft.editingProduct?.id != null &&
                    savedDraft.editingProduct!.id == widget.product!.id))
        ? savedDraft
        : null;
    final draft = widget.restoreDraft ?? matchingSavedDraft;
    if (draft != null) {
      if (matchingSavedDraft != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref.read(minimizedProductDraftProvider.notifier).state = null;
          }
        });
      }
      _nameController.text = draft.name;
      _nameSinhalaController.text = draft.nameSinhala;
      _nameEnglishController.text = draft.nameEnglish;
      _searchAliasesController.text = draft.searchAliases;
      _barcodeController.text = draft.barcode.isNotEmpty
          ? draft.barcode
          : (widget.initialBarcode ?? '');
      _priceController.text = draft.price;
      _wholesalePriceController.text = draft.wholesalePrice;
      _costPriceController.text = draft.costPrice;
      _stockController.text = draft.stock;
      _minStockController.text = draft.minStock;
      _allowLoose = draft.allowLoose;
      _allowPack = draft.allowPack;
      _packSizeController.text = draft.packSize;
      _packSizeUnit = draft.packSizeUnit;
      _packUnit = draft.packUnit;
      _packPriceController.text = draft.packPrice;
      _packCostPriceController.text = draft.packCostPrice;
      _selectedCategory = draft.selectedCategory;
      _selectedUnit = draft.selectedUnit;
      _productType = draft.productType;
      _trackBatches = draft.trackBatches;
      _mfgDate = draft.mfgDate;
      _expDate = draft.expDate;
      _discountController.text = draft.discount;
      _discountType = draft.discountType;
      _selectedSupplierId = draft.selectedSupplierId;
      _imagePath = draft.imagePath;
      _taxStatus = draft.taxStatus;
      _customTaxRateController.text = draft.customTaxRate;
      if (_nameSinhalaController.text.isNotEmpty ||
          _nameEnglishController.text.isNotEmpty ||
          _searchAliasesController.text.isNotEmpty) {
        _showAdvancedBilingual = true;
      }
      _nameController.addListener(_onNameChanged);
      return;
    }
    if (widget.initialName != null && widget.initialName!.isNotEmpty) {
      _nameController.text = widget.initialName!;
    }
    if (widget.initialBarcode != null && widget.initialBarcode!.isNotEmpty) {
      _barcodeController.text = widget.initialBarcode!;
    }
    if (widget.product != null) {
      _nameController.text = widget.product!.name;
      _nameSinhalaController.text = widget.product!.nameSinhala ?? '';
      _nameEnglishController.text = widget.product!.nameEnglish ?? '';
      _searchAliasesController.text = widget.product!.searchAliases ?? '';
      _barcodeController.text = widget.product!.baseBarcode ?? '';
      _priceController.text = widget.product!.price.toString();
      _costPriceController.text = widget.product!.costPrice?.toString() ?? '';
      _wholesalePriceController.text = widget.product!.wholesalePrice?.toString() ?? '';
      _stockController.text = widget.product!.stock.toString();
      _minStockController.text = widget.product!.minStock.toString();
      _allowLoose = widget.product!.allowLoose;
      _allowPack = widget.product!.allowPack;
      _packSizeController.text = (widget.product!.packSize ?? 1.0).toString();
      _packSizeUnit = widget.product!.packSizeUnit;
      _packUnit = widget.product!.packUnit;
      _packPriceController.text = widget.product!.packPrice?.toString() ?? '';
      _packCostPriceController.text = widget.product!.packCostPrice?.toString() ?? '';
      final cat = widget.product!.category;
      if (cat != null) {
        _selectedCategory = cat;
      }
      _productType = widget.product!.type;
      _selectedUnit = widget.product!.unit;
      _trackBatches = widget.product!.trackBatches;
      _mfgDate = widget.product!.productionDate;
      _expDate = widget.product!.expiryDate;
      if (widget.product!.id != null) {
        final existingDiscount = ref
            .read(discountsProvider.notifier)
            .getActiveDiscountSync(widget.product!.id!);
        if (existingDiscount != null) {
          _discountController.text = existingDiscount.discountValue.toString();
          _discountType = existingDiscount.discountType;
        }
      }
      _selectedSupplierId = widget.product!.supplierId;
      _imagePath = widget.product!.imageUrl;
      _taxStatus = widget.product!.taxStatus ?? 'exempt';
      if (widget.product!.customTaxRate != null) {
        _customTaxRateController.text = widget.product!.customTaxRate.toString();
      }
      if (_nameSinhalaController.text.isNotEmpty || _nameEnglishController.text.isNotEmpty || _searchAliasesController.text.isNotEmpty) {
        _showAdvancedBilingual = true;
      }
    } else {
      final defaultMin = ref.read(settingsProvider).lowStockThreshold.toDouble();
      _minStockController.text = defaultMin.toString();
      if (widget.initialBarcode != null && widget.initialBarcode!.isNotEmpty) {
        _barcodeController.text = widget.initialBarcode!;
      }
    }
    _nameController.addListener(_onNameChanged);
  }
 
  void _onNameChanged() {
    if (_selectedCategory == null || _selectedCategory == 'Miscellaneous' || _selectedCategory == 'Other') {
      final detected = CategoryDetectionService.detectCategory(_nameController.text);
      if (detected != null && detected != _selectedCategory) {
        setState(() {
          _selectedCategory = detected;
        });
      }
    }
  }
 
  @override
  void dispose() {
    _nameController.dispose();
    _nameSinhalaController.dispose();
    _nameEnglishController.dispose();
    _searchAliasesController.dispose();
    _barcodeController.dispose();
    _priceController.dispose();
    _wholesalePriceController.dispose();
    _costPriceController.dispose();
    _stockController.dispose();
    _minStockController.dispose();
    _categorySearchController.dispose();
    _customTaxRateController.dispose();
    _discountController.dispose();
    _packSizeController.dispose();
    _packPriceController.dispose();
    _packCostPriceController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 600,
        maxHeight: 600,
        imageQuality: 80,
      );
      if (pickedFile != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Processing image aspect ratio...'),
              duration: Duration(milliseconds: 500),
            ),
          );
        }

        final bytes = await File(pickedFile.path).readAsBytes();
        final croppedBytes = await compute(_cropToSquareIsolate, bytes);

        if (croppedBytes != null) {
          final appDir = await getApplicationDocumentsDirectory();
          final fileName = 'product_${DateTime.now().millisecondsSinceEpoch}.jpg';
          final localImage = File('${appDir.path}/$fileName');
          await localImage.writeAsBytes(croppedBytes);

          setState(() {
            _imagePath = localImage.path;
            _isDetecting = true;
            _detectedResult = null;
          });

          // Run OCR detection silently in background to auto-fill details
          YoloWorldService.instance.detectProduct(localImage).then((detection) {
            if (mounted) {
              setState(() {
                _isDetecting = false;
                _detectedResult = detection;
              });
            }
          }).catchError((e) {
            if (mounted) {
              setState(() {
                _isDetecting = false;
                _detectedResult = null;
              });
            }
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)!.errorPickingImage}: $e')),
        );
      }
    }
  }

  static Uint8List? _cropToSquareIsolate(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) return null;

    final size = image.width < image.height ? image.width : image.height;
    final x = (image.width - size) ~/ 2;
    final y = (image.height - size) ~/ 2;

    final cropped = img.copyCrop(image, x: x, y: y, width: size, height: size);
    final resized = img.copyResize(cropped, width: 300, height: 300);
    return Uint8List.fromList(img.encodeJpg(resized, quality: 75));
  }
 
  Future<void> _saveProduct() async {
    if (!_formKey.currentState!.validate()) return;
 
    setState(() => _isSubmitting = true);
 
    try {
      String? finalImageUrl = _imagePath;
      
      // If a new local image was picked, upload it to Storage with a short timeout
      // so slow/offline internet never freezes Save (falls back safely to local path).
      if (_imagePath != null && !_imagePath!.startsWith('http')) {
        try {
          final storage = ref.read(storageServiceProvider);
          final shopUid = ref.read(activeShopUidProvider);
          if (shopUid != null) {
            final fileName = 'product_${DateTime.now().millisecondsSinceEpoch}.jpg';
            final url = await storage
                .uploadImage(
                  path: 'shops/$shopUid/products/$fileName',
                  imageFile: File(_imagePath!),
                )
                .timeout(const Duration(seconds: 4), onTimeout: () => null);
            if (url != null) {
              finalImageUrl = url;
              await LocalMediaStorageService.instance.saveLocalUploadedImage(
                localFile: File(_imagePath!),
                remoteUrl: url,
              );
            }
          }
        } catch (e) {
          debugPrint('Image upload skipped (keeping local copy): $e');
        }
      }

      final tokens = SinhalaSearchService.generateSearchTokens(
        name: _nameController.text.trim(),
        nameSinhala: _nameSinhalaController.text.trim().isEmpty ? null : _nameSinhalaController.text.trim(),
        nameEnglish: _nameEnglishController.text.trim().isEmpty ? null : _nameEnglishController.text.trim(),
        searchAliases: _searchAliasesController.text.trim().isEmpty ? null : _searchAliasesController.text.trim(),
        baseBarcode: _barcodeController.text.trim().isEmpty ? null : _barcodeController.text.trim(),
      );

      final parsedPrice = double.tryParse(_priceController.text.trim()) ?? 0.0;
      final parsedWholesale = _wholesalePriceController.text.trim().isEmpty
          ? null
          : double.tryParse(_wholesalePriceController.text.trim());
      final parsedCost = _costPriceController.text.trim().isEmpty ? null : double.tryParse(_costPriceController.text.trim());
      final parsedStock = _trackBatches ? 0.0 : (double.tryParse(_stockController.text.trim()) ?? 0.0);
      final parsedMinStock = double.tryParse(_minStockController.text.trim()) ?? 10.0;
      final parsedCustomTax = _customTaxRateController.text.trim().isEmpty ? null : double.tryParse(_customTaxRateController.text.trim());

      // #3 Smart Price & Margin Guard before saving (prevents accidental below-cost or typo prices)
      final priceGuard = SmartIntelligenceService.evaluateProductPricing(
        sellingPrice: parsedPrice,
        costPrice: parsedCost,
        wholesalePrice: parsedWholesale,
        previousPrice: widget.product?.price,
      );
      if (priceGuard.hasWarning && mounted) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: priceGuard.isCritical ? Colors.redAccent : Colors.orange,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isSi ? priceGuard.titleSi : priceGuard.titleEn,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: Text(
              isSi ? priceGuard.detailSi : priceGuard.detailEn,
              style: GoogleFonts.notoSansSinhala(fontSize: 13.5),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  isSi ? 'ආපසු ගිහින් මිල හදන්න' : 'Go Back & Fix Price',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: priceGuard.isCritical ? Colors.redAccent : Colors.orange,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  isSi ? 'කෙසේ හෝ Save කරන්න' : 'Save Anyway',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        );
        if (proceed != true) {
          if (mounted) setState(() => _isSubmitting = false);
          return;
        }
      }

      int? savedProductId;
      if (widget.product != null) {
        final oldStock = widget.product!.stock;
        final stockDiff = parsedStock - oldStock;
        String stockChangeType = 'adjustment';

        if (stockDiff > 0.0001 && mounted) {
          final isSi = ref.read(settingsProvider).languageCode == 'si';
          final choice = await StockIncreaseReasonDialog.show(
            context,
            titleItem: _nameController.text.trim(),
            oldStock: oldStock,
            newStock: parsedStock,
            isSi: isSi,
          );
          if (choice == null) {
            if (mounted) setState(() => _isSubmitting = false);
            return;
          }
          stockChangeType = choice;
        }

        // Update existing product (keep old stock on product row if we're logging via adjustStock)
        final updatedProduct = widget.product!.copyWith(
          name: _nameController.text.trim(),
          nameSinhala: _nameSinhalaController.text.trim().isEmpty ? null : _nameSinhalaController.text.trim(),
          nameEnglish: _nameEnglishController.text.trim().isEmpty ? null : _nameEnglishController.text.trim(),
          searchAliases: _searchAliasesController.text.trim().isEmpty ? null : _searchAliasesController.text.trim(),
          normalizedTerms: tokens.join(','),
          baseBarcode: _barcodeController.text.trim().isEmpty ? null : _barcodeController.text.trim(),
          price: parsedPrice,
          wholesalePrice: parsedWholesale,
          costPrice: parsedCost,
          stock: stockDiff.abs() > 0.0001 ? oldStock : parsedStock,
          minStock: parsedMinStock,
          category: _selectedCategory,
          unit: _selectedUnit,
          type: _productType,
          trackBatches: _trackBatches,
          productionDate: _mfgDate,
          clearProductionDate: _mfgDate == null,
          expiryDate: _expDate,
          clearExpiryDate: _expDate == null,
          supplierId: _selectedSupplierId,
          imageUrl: finalImageUrl,
          allowLoose: _allowLoose,
          allowPack: _allowPack,
          packPrice: double.tryParse(_packPriceController.text.trim()),
          packCostPrice: double.tryParse(_packCostPriceController.text.trim()),
          packSize: double.tryParse(_packSizeController.text.trim()) ?? 1.0,
          packUnit: _packUnit,
          packSizeUnit: _packSizeUnit,
          taxStatus: _taxStatus,
          customTaxRate: parsedCustomTax,
        );
        final needsStockAdjust = stockDiff.abs() > 0.0001 && updatedProduct.id != null;
        await ref.read(productActionsProvider).updateProduct(
              updatedProduct,
              skipInvalidate: needsStockAdjust,
            );
        if (needsStockAdjust) {
          final diffStr = stockDiff == stockDiff.roundToDouble()
              ? stockDiff.toInt().toString()
              : stockDiff.toStringAsFixed(2);
          await ref.read(productActionsProvider).adjustStock(
            productId: updatedProduct.id!,
            quantityChange: stockDiff,
            type: stockChangeType,
            notes: stockChangeType == 'purchase'
                ? 'Edit Product: New Stock Added (+$diffStr)'
                : 'Edit Product: Stock Correction ($oldStock -> $parsedStock)',
          );
        }
        savedProductId = updatedProduct.id;
      } else {
        // Add new product
        final product = Product(
          name: _nameController.text.trim(),
          nameSinhala: _nameSinhalaController.text.trim().isEmpty ? null : _nameSinhalaController.text.trim(),
          nameEnglish: _nameEnglishController.text.trim().isEmpty ? null : _nameEnglishController.text.trim(),
          searchAliases: _searchAliasesController.text.trim().isEmpty ? null : _searchAliasesController.text.trim(),
          normalizedTerms: tokens.join(','),
          baseBarcode: _barcodeController.text.trim().isEmpty ? null : _barcodeController.text.trim(),
          price: parsedPrice,
          wholesalePrice: parsedWholesale,
          costPrice: parsedCost,
          stock: parsedStock,
          minStock: parsedMinStock,
          category: _selectedCategory,
          unit: _selectedUnit,
          type: _productType,
          trackBatches: _trackBatches,
          productionDate: _mfgDate,
          expiryDate: _expDate,
          supplierId: _selectedSupplierId,
          imageUrl: finalImageUrl,
          allowLoose: _allowLoose,
          allowPack: _allowPack,
          packPrice: double.tryParse(_packPriceController.text.trim()),
          packCostPrice: double.tryParse(_packCostPriceController.text.trim()),
          packSize: double.tryParse(_packSizeController.text.trim()) ?? 1.0,
          packUnit: _packUnit,
          packSizeUnit: _packSizeUnit,
          taxStatus: _taxStatus,
          customTaxRate: parsedCustomTax,
        );
        savedProductId = await ref.read(productActionsProvider).addProduct(product);
      }

      // Persist optional Product Discount automatically on Save/Update (for both new & edited products)
      if (savedProductId != null && !_trackBatches) {
        final discVal = double.tryParse(_discountController.text.trim()) ?? 0.0;
        final discNotifier = ref.read(discountsProvider.notifier);
        final existingDisc = discNotifier.getActiveDiscountSync(savedProductId);
        if (discVal <= 0) {
          if (existingDisc?.id != null) {
            await discNotifier.deleteDiscount(existingDisc!.id!);
          }
        } else {
          final d = Discount(
            id: existingDisc?.id,
            productId: savedProductId,
            discountValue: discVal,
            discountType: _discountType,
            startDate: DateTime.now().subtract(const Duration(hours: 1)),
            endDate: DateTime.now().add(const Duration(days: 365)),
            isActive: true,
          );
          if (existingDisc != null) {
            await discNotifier.updateDiscount(d);
          } else {
            await discNotifier.addDiscount(d);
          }
        }
      }
 
      ref.read(minimizedProductDraftProvider.notifier).state = null;

      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.product != null 
              ? AppLocalizations.of(context)!.productUpdatedSuccessfully 
              : AppLocalizations.of(context)!.productAddedSuccessfully)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context)!.error}: $e')),
        );
      }
    } finally {
      setState(() => _isSubmitting = false);
    }
  }
 
  void _minimizeDraft() {
    ref.read(minimizedProductDraftProvider.notifier).state = MinimizedProductDraft(
      editingProduct: widget.product,
      name: _nameController.text,
      nameSinhala: _nameSinhalaController.text,
      nameEnglish: _nameEnglishController.text,
      searchAliases: _searchAliasesController.text,
      barcode: _barcodeController.text,
      price: _priceController.text,
      wholesalePrice: _wholesalePriceController.text,
      costPrice: _costPriceController.text,
      stock: _stockController.text,
      minStock: _minStockController.text,
      allowLoose: _allowLoose,
      allowPack: _allowPack,
      packSize: _packSizeController.text,
      packSizeUnit: _packSizeUnit,
      packUnit: _packUnit,
      packPrice: _packPriceController.text,
      packCostPrice: _packCostPriceController.text,
      selectedCategory: _selectedCategory,
      selectedUnit: _selectedUnit,
      productType: _productType,
      trackBatches: _trackBatches,
      mfgDate: _mfgDate,
      expDate: _expDate,
      discount: _discountController.text,
      discountType: _discountType,
      selectedSupplierId: _selectedSupplierId,
      imagePath: _imagePath,
      taxStatus: _taxStatus,
      customTaxRate: _customTaxRateController.text,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final isRetailOrGrocery = settings.businessType == 'Retail' || settings.businessType == 'Grocery';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.product != null
              ? AppLocalizations.of(context)!.editProduct
              : AppLocalizations.of(context)!.addNewProduct,
          style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w800),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.amber,
                side: BorderSide(color: Colors.amber.withValues(alpha: 0.65)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isSubmitting ? null : _minimizeDraft,
              icon: const Icon(Icons.minimize_rounded, size: 17),
              label: Text(
                posL10n.isSi ? 'තබන්න (Minimize)' : 'Minimize',
                style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16, top: 8, bottom: 8),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _isSubmitting ? null : _saveProduct,
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_circle_rounded, size: 18),
              label: Text(
                posL10n.isSi
                    ? (widget.product != null ? 'වෙනස්කම් සුරකින්න' : 'භාණ්ඩය සුරකින්න')
                    : (widget.product != null ? 'Update Product' : 'Save Product'),
                style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: SingleChildScrollView(
            child: AnimateIn(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                  // ── Card 1: Product Identity (Compact Photo beside Name & Barcode) ──
                  AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Compact Photo Picker on the left
                        GestureDetector(
                          onTap: () {
                            showModalBottomSheet(
                              context: context,
                              builder: (context) => SafeArea(
                                child: Wrap(
                                  children: [
                                    ListTile(
                                      leading: const Icon(Icons.photo_library),
                                      title: Text(AppLocalizations.of(context)!.photoLibrary),
                                      onTap: () {
                                        _pickImage(ImageSource.gallery);
                                        Navigator.pop(context);
                                      },
                                    ),
                                    ListTile(
                                      leading: const Icon(Icons.photo_camera),
                                      title: Text(AppLocalizations.of(context)!.camera),
                                      onTap: () {
                                        _pickImage(ImageSource.camera);
                                        Navigator.pop(context);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                          child: Container(
                            width: 108,
                            height: 108,
                            decoration: BoxDecoration(
                              color: context.cardColor,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: context.borderColor.withValues(alpha: 0.6)),
                              image: _imagePath != null
                                  ? DecorationImage(
                                      image: _imagePath!.startsWith('http')
                                          ? NetworkImage(_imagePath!) as ImageProvider
                                          : FileImage(File(_imagePath!)),
                                      fit: BoxFit.cover,
                                    )
                                  : null,
                            ),
                            child: _imagePath == null
                                ? Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(Icons.add_a_photo_rounded, size: 30, color: AppTheme.primaryGreen),
                                      const SizedBox(height: 6),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                        child: Text(
                                          AppLocalizations.of(context)!.addPhoto,
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.notoSansSinhala(
                                            fontSize: 10.5,
                                            color: context.subText,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            children: [
                        if (!isRetailOrGrocery) ...[
                          DropdownButtonFormField<String>(
                            value: _productType,
                            decoration: InputDecoration(
                              labelText: 'Item Type',
                            ),
                            items: const [
                              DropdownMenuItem(value: 'product', child: Text('Standard Product (Inventory)')),
                              DropdownMenuItem(value: 'service', child: Text('Service (No Inventory)')),
                              DropdownMenuItem(value: 'package', child: Text('Package / Bundle')),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _productType = val);
                            },
                          ),
                          const SizedBox(height: 16),
                        ],
                        TextFormField(
                          controller: _nameController,
                          inputFormatters: [_nameSinhalaFormatter],
                          decoration: InputDecoration(
                            labelText: AppLocalizations.of(context)!.productNameLabel,
                            hintText: 'උදා: කිරි තේ / Milk Tea / White Sugar',
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  waitDuration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  message: singlishTypingGuideTooltip(
                                    isSinhalaMode: _nameSinhalaFormatter.enabled,
                                  ),
                                  child: InkWell(
                                    onTap: () => setState(() {
                                      _nameSinhalaFormatter.enabled =
                                          !_nameSinhalaFormatter.enabled;
                                    }),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      margin: const EdgeInsets.only(right: 6),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _nameSinhalaFormatter.enabled
                                            ? Colors.teal.withValues(alpha: 0.15)
                                            : Colors.grey.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _nameSinhalaFormatter.enabled
                                              ? Colors.teal
                                              : Colors.grey.shade400,
                                        ),
                                      ),
                                      child: Text(
                                        _nameSinhalaFormatter.enabled ? 'සිං' : 'EN',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: _nameSinhalaFormatter.enabled
                                              ? Colors.teal.shade800
                                              : Colors.grey.shade700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            helperText: _nameController.text.trim().isNotEmpty
                                ? (SinhalaTransliterationService.isSinhala(_nameController.text)
                                    ? '⚡ Auto Singlish Search Enabled (Cashiers can type in English alphabet)'
                                    : '⚡ Smart Sinhala Matching Active')
                                : null,
                            helperStyle: const TextStyle(fontSize: 11, color: AppTheme.primaryGreen),
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return AppLocalizations.of(context)!.productNameRequired;
                            }
                            return null;
                          },
                        ),
                        SinhalaSuggestionBanner(
                          controller: _nameController,
                          onApplied: () {
                            setState(() {});
                          },
                        ),
                        if (_isDetecting) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(AppTheme.primaryGreen),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Scanning image...',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  color: context.subText,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ] else if (_detectedResult != null && _detectedResult!.isDetected) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: AnimateIn(
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    setState(() {
                                      _nameController.text = _detectedResult!.productName;
                                      _selectedCategory = _detectedResult!.category;
                                      _detectedResult = null;
                                    });
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: const Text('Autofilled name & category'),
                                        duration: const Duration(seconds: 1),
                                        backgroundColor: AppTheme.primaryGreen,
                                      ),
                                    );
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryGreen.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: AppTheme.primaryGreen.withValues(alpha: 0.3),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryGreen,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            'Auto',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          _detectedResult!.productName,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryGreen,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        
                        TextFormField(
                          controller: _barcodeController,
                          decoration: InputDecoration(
                            labelText: AppLocalizations.of(context)!.barcodeLabel,
                            hintText: AppLocalizations.of(context)!.optionalHint,
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: posL10n.isSi
                                      ? 'බාර්කෝඩ් එකක් ස්වයංක්‍රීයව සාදන්න (Auto EAN-13)'
                                      : 'Auto-generate unique in-store EAN-13 barcode',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      final raw9 = (DateTime.now().microsecondsSinceEpoch % 1000000000)
                                          .toString()
                                          .padLeft(9, '0');
                                      final base12 = '200$raw9';
                                      int sum = 0;
                                      for (int i = 0; i < 12; i++) {
                                        final d = base12.codeUnitAt(i) - 48;
                                        sum += (i % 2 == 0) ? d : (d * 3);
                                      }
                                      final checkDigit = (10 - (sum % 10)) % 10;
                                      final ean13 = '$base12$checkDigit';
                                      setState(() => _barcodeController.text = ean13);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                      margin: const EdgeInsets.only(right: 4),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: AppTheme.primaryGreen.withValues(alpha: 0.45),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.auto_awesome_rounded, size: 13, color: AppTheme.primaryGreen),
                                          const SizedBox(width: 3),
                                          Text(
                                            'Auto',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryGreen,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.qr_code_scanner),
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(context);
                                    final barcode = await BarcodeScannerService.scanBarcode(context);
                                    if (barcode != null) {
                                      setState(() {
                                        _barcodeController.text = barcode;
                                      });
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(AppLocalizations.of(context)!.barcodeScanned(barcode)),
                                          duration: const Duration(seconds: 1),
                                          backgroundColor: AppTheme.primaryGreen,
                                        ),
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
 
                  const SizedBox(height: 16),
                  
                  // Pricing & Unit Info
                  AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.scale_rounded, color: Color(0xFF10B981), size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    posL10n.isSi ? 'මිනුම් ඒකකය සහ මිල ගණන්' : 'Unit & Pricing',
                                    style: GoogleFonts.notoSansSinhala(fontSize: 15, fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    posL10n.isSi
                                        ? 'මෙම භාණ්ඩය තොගයේ ගබඩා වන ඒකකය සහ විකුණුම් / ගැනුම් / තොග මිල දමන්න'
                                        : 'Select inventory measurement unit and set Retail, Cost & Wholesale prices',
                                    style: GoogleFonts.notoSansSinhala(fontSize: 11.5, color: context.subText),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Unit Category Chips
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _buildUnitChip('kg', '⚖️ Weight (kg)'),
                            _buildUnitChip('g', '⚖️ Grams (g)'),
                            _buildUnitChip('pcs', '🔢 Pieces (pcs)'),
                            _buildUnitChip('dozen', '🔢 Dozen (12)'),
                            _buildUnitChip('L', '💧 Liters (L)'),
                            _buildUnitChip('ml', '💧 Milliliters (ml)'),
                            _buildUnitChip('pack', '📦 Packets (pack)'),
                            _buildUnitChip('box', '📦 Boxes (box)'),
                            _buildUnitChip('bottle', '🍾 Bottles (bottle)'),
                            _buildUnitChip('can', '🥫 Cans (can)'),
                            _buildUnitChip('m', '📏 Meters (m)'),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Selling Price, Cost Price & Wholesale Price — Clean 3-Column Row on Desktop
                        LayoutBuilder(
                          builder: (context, priceConstraints) {
                            final isWide = priceConstraints.maxWidth >= 620;
                            final sellingField = TextFormField(
                              controller: _priceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700),
                              decoration: InputDecoration(
                                labelText: AppLocalizations.of(context)!.sellingPriceLabel,
                                hintText: '0.00',
                                prefixText: '${globalAppRegion.currencySymbol} ',
                                suffixText: '/ $_selectedUnit',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onChanged: (_) => setState(() {}),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return AppLocalizations.of(context)!.priceRequired;
                                }
                                if (double.tryParse(value) == null) {
                                  return AppLocalizations.of(context)!.invalidPrice;
                                }
                                return null;
                              },
                            );
                            final costField = TextFormField(
                              controller: _costPriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w600),
                              decoration: InputDecoration(
                                labelText: AppLocalizations.of(context)!.costPriceLabel,
                                hintText: '0.00',
                                prefixText: '${globalAppRegion.currencySymbol} ',
                                suffixText: '/ $_selectedUnit',
                                suffixIcon: IconButton(
                                  tooltip: 'Calculate unit cost from pack/box cost',
                                  icon: const Icon(Icons.calculate_outlined, size: 19),
                                  onPressed: _showPackCostCalculatorDialog,
                                ),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onChanged: (_) => setState(() {}),
                            );
                            final wholesaleField = TextFormField(
                              controller: _wholesalePriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w600),
                              decoration: InputDecoration(
                                labelText: posL10n.isSi
                                    ? 'තොග මිල (Optional)'
                                    : 'Wholesale Price (Optional)',
                                hintText: '0.00',
                                prefixText: '${globalAppRegion.currencySymbol} ',
                                suffixText: '/ $_selectedUnit',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            );

                            if (isWide) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: sellingField),
                                  const SizedBox(width: 12),
                                  Expanded(child: costField),
                                  const SizedBox(width: 12),
                                  Expanded(child: wholesaleField),
                                ],
                              );
                            }
                            return Column(
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: sellingField),
                                    const SizedBox(width: 12),
                                    Expanded(child: costField),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                wholesaleField,
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 14, color: context.subText),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                posL10n.unitPricingHelper(_selectedUnit),
                                style: GoogleFonts.inter(fontSize: 11.5, color: context.subText),
                              ),
                            ),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: _showPackCostCalculatorDialog,
                              icon: const Icon(Icons.calculate_outlined, size: 15),
                              label: Text(posL10n.packToUnitCostBtn, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                        Builder(
                          builder: (context) {
                            final pPrice = double.tryParse(_priceController.text.trim()) ?? 0.0;
                            final pCost = double.tryParse(_costPriceController.text.trim());
                            if (pPrice <= 0) return const SizedBox.shrink();
                            final profit = pCost != null ? pPrice - pCost : pPrice;
                            final margin = pPrice > 0 && pCost != null ? ((profit / pPrice) * 100) : 100.0;
                            final isLoss = profit < 0;
                            final bannerColor = isLoss ? Colors.redAccent : const Color(0xFF10B981);
                            return Column(
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(top: 12),
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        bannerColor.withValues(alpha: 0.15),
                                        bannerColor.withValues(alpha: 0.08),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: bannerColor.withValues(alpha: 0.35)),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Flexible(
                                        child: Row(
                                          children: [
                                            Icon(
                                              isLoss ? Icons.trending_down_rounded : Icons.trending_up_rounded,
                                              color: bannerColor,
                                              size: 18,
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                posL10n.estimatedProfitPerUnit(
                                                  '${globalAppRegion.currencySymbol} ${profit.toStringAsFixed(2)}',
                                                  _selectedUnit,
                                                ),
                                                style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w700, color: bannerColor),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: bannerColor,
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          '${margin.toStringAsFixed(1)}% ${posL10n.marginLabel}',
                                          style: GoogleFonts.plusJakartaSans(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isLoss && pCost != null) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 20),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                posL10n.packCostWarningTitle,
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          posL10n.packCostWarningBody(
                                            '${globalAppRegion.currencySymbol} ${pCost.toStringAsFixed(2)}',
                                            '${globalAppRegion.currencySymbol} ${pPrice.toStringAsFixed(2)}',
                                            _selectedUnit,
                                          ),
                                          style: GoogleFonts.inter(fontSize: 12, color: context.subText),
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 10,
                                          runSpacing: 8,
                                          children: [
                                            ElevatedButton.icon(
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: Colors.amber.shade700,
                                                foregroundColor: Colors.white,
                                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                              ),
                                              onPressed: _showPackCostCalculatorDialog,
                                              icon: const Icon(Icons.calculate_outlined, size: 16),
                                              label: Text(posL10n.divideByPackBtn),
                                            ),
                                            if (_productType == 'product' && !_allowPack)
                                              OutlinedButton.icon(
                                                onPressed: () {
                                                  setState(() {
                                                    _allowPack = true;
                                                    if (_packCostPriceController.text.trim().isEmpty) {
                                                      _packCostPriceController.text = _costPriceController.text.trim();
                                                    }
                                                  });
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text(posL10n.packSellingEnabledToast),
                                                    ),
                                                  );
                                                },
                                                icon: const Icon(Icons.inventory_2_outlined, size: 16),
                                                label: Text(posL10n.enablePackSellingBtn),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 24),
                        const Divider(),
                        const SizedBox(height: 16),

                        // Selling Methods (Multiple Selling Modes)
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.swap_horizontal_circle_outlined, color: AppTheme.primaryBlue, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    posL10n.sellingMethodsTitle,
                                    style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    posL10n.sellingMethodsSubtitle,
                                    style: GoogleFonts.inter(fontSize: 11, color: context.subText),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Mode 1: Weight / Loose Card
                        InkWell(
                          onTap: () => setState(() => _allowLoose = !_allowLoose),
                          borderRadius: BorderRadius.circular(14),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: _allowLoose
                                  ? const Color(0xFF10B981).withValues(alpha: context.isDark ? 0.15 : 0.08)
                                  : (context.isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC)),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _allowLoose ? const Color(0xFF10B981) : context.borderColor.withValues(alpha: 0.5),
                                width: _allowLoose ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: _allowLoose,
                                  activeColor: const Color(0xFF10B981),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                                  onChanged: (val) {
                                    if (val != null) setState(() => _allowLoose = val);
                                  },
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        posL10n.sellLooseOptionTitle,
                                        style: GoogleFonts.plusJakartaSans(fontSize: 13.5, fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Rate: ${globalAppRegion.currencySymbol} ${_priceController.text.trim().isEmpty ? '0.00' : _priceController.text.trim()} / $_selectedUnit',
                                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF10B981)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Mode 2: Pre-Packaged Item Card
                        InkWell(
                          onTap: () => setState(() => _allowPack = !_allowPack),
                          borderRadius: BorderRadius.circular(14),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: _allowPack
                                  ? const Color(0xFF10B981).withValues(alpha: context.isDark ? 0.15 : 0.08)
                                  : (context.isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC)),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _allowPack ? const Color(0xFF10B981) : context.borderColor.withValues(alpha: 0.5),
                                width: _allowPack ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: _allowPack,
                                  activeColor: const Color(0xFF10B981),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                                  onChanged: (val) {
                                    if (val != null) setState(() => _allowPack = val);
                                  },
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        posL10n.sellPackOptionTitle,
                                        style: GoogleFonts.plusJakartaSans(fontSize: 13.5, fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        posL10n.sellPackOptionSub,
                                        style: GoogleFonts.inter(fontSize: 11.5, color: context.subText),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        if (_allowPack) ...[
                          Container(
                            margin: const EdgeInsets.only(top: 10),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: context.isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: TextFormField(
                                        controller: _packSizeController,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                                        decoration: InputDecoration(
                                          labelText: posL10n.packSizeFieldLabel,
                                          hintText: '1.0',
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        value: _packSizeUnit,
                                        decoration: InputDecoration(
                                          labelText: posL10n.sizeUnitFieldLabel,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        ),
                                        items: const [
                                          DropdownMenuItem(value: 'kg', child: Text('kg')),
                                          DropdownMenuItem(value: 'g', child: Text('g')),
                                          DropdownMenuItem(value: 'L', child: Text('L')),
                                          DropdownMenuItem(value: 'ml', child: Text('ml')),
                                          DropdownMenuItem(value: 'pcs', child: Text('pcs')),
                                        ],
                                        onChanged: (val) {
                                          if (val != null) setState(() => _packSizeUnit = val);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        value: _packUnit,
                                        decoration: InputDecoration(
                                          labelText: posL10n.packUnitFieldLabel,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        ),
                                        items: const [
                                          DropdownMenuItem(value: 'pack', child: Text('pack')),
                                          DropdownMenuItem(value: 'box', child: Text('box')),
                                          DropdownMenuItem(value: 'bottle', child: Text('bottle')),
                                          DropdownMenuItem(value: 'can', child: Text('can')),
                                        ],
                                        onChanged: (val) {
                                          if (val != null) setState(() => _packUnit = val);
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: _packPriceController,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                                        decoration: InputDecoration(
                                          labelText: posL10n.packSellPriceFieldLabel,
                                          hintText: '0.00',
                                          prefixText: '${globalAppRegion.currencySymbol} ',
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _packCostPriceController,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
                                        decoration: InputDecoration(
                                          labelText: posL10n.packCostPriceFieldLabel,
                                          hintText: '0.00',
                                          prefixText: '${globalAppRegion.currencySymbol} ',
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
 
                  const SizedBox(height: 20),

                  // Tax & VAT Configuration
                  AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF6366F1), size: 20),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Tax & VAT Classification',
                                  style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w800),
                                ),
                                Text(
                                  'Specify tax treatment according to Inland Revenue Department (IRD)',
                                  style: GoogleFonts.inter(fontSize: 11, color: context.subText),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Tax Status Dropdown
                        DropdownButtonFormField<String>(
                          value: _taxStatus,
                          decoration: InputDecoration(
                            labelText: 'Tax Treatment',
                            prefixIcon: const Icon(Icons.account_balance_wallet_outlined, size: 20),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'taxable',
                              child: Text('Taxable (Standard Rate / VAT)'),
                            ),
                            DropdownMenuItem(
                              value: 'zero_rated',
                              child: Text('Zero-Rated (0% VAT)'),
                            ),
                            DropdownMenuItem(
                              value: 'exempt',
                              child: Text('Exempt (Essential Goods / No VAT)'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _taxStatus = val;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 14),

                        if (_taxStatus == 'taxable') ...[
                          TextFormField(
                            controller: _customTaxRateController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w600),
                            decoration: InputDecoration(
                              labelText: 'Custom Tax Rate % (Leave blank for store default)',
                              hintText: 'e.g. 18.0',
                              suffixText: '%',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'If left blank, the store\'s default VAT rate from Settings will be applied.',
                            style: GoogleFonts.inter(fontSize: 11, color: context.subText),
                          ),
                        ] else if (_taxStatus == 'zero_rated') ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.info_outline, color: Colors.blue, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Zero-rated supplies are taxed at 0% and reported under Zero-Rated turnover.',
                                    style: GoogleFonts.inter(fontSize: 12, color: Colors.blue[800]),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else if (_taxStatus == 'exempt') ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.shield_outlined, color: Colors.amber, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Exempt items (e.g. unprocessed agricultural food, milk, medicines) are free of VAT.',
                                    style: GoogleFonts.inter(fontSize: 12, color: Colors.amber[900]),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Supplier Selection
                  AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Supplier (Optional)',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: context.subText,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Consumer(
                          builder: (context, ref, child) {
                            final suppliersAsync = ref.watch(suppliersProvider);
                            return suppliersAsync.when(
                              data: (suppliers) {
                                if (suppliers.isEmpty) {
                                  return Text('No suppliers available. Add from Suppliers tab.', style: GoogleFonts.plusJakartaSans(color: context.subText, fontSize: 13));
                                }
                                return DropdownButtonFormField<int>(
                                  value: _selectedSupplierId,
                                  decoration: InputDecoration(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  hint: const Text('Select a supplier'),
                                  items: [
                                    const DropdownMenuItem<int>(
                                      value: null,
                                      child: Text('None'),
                                    ),
                                    ...suppliers.map((s) => DropdownMenuItem(
                                      value: s.id,
                                      child: Text(s.name),
                                    )),
                                  ],
                                  onChanged: (val) => setState(() => _selectedSupplierId = val),
                                );
                              },
                              loading: () => const Center(child: const CircularProgressIndicator()),
                              error: (_, __) => const Text('Failed to load suppliers'),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
 
                  const SizedBox(height: 20),
 
                  // Batch Tracking Toggle & Manual Stock
                  if (_productType == 'product')
                    AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: Text(AppLocalizations.of(context)!.trackBatchesLabel),
                          subtitle: Text(AppLocalizations.of(context)!.trackBatchesSubtitle),
                          value: _trackBatches,
                          activeColor: AppTheme.primaryGreen,
                          onChanged: (val) async {
                            setState(() => _trackBatches = val);
                            if (val && widget.product?.id != null) {
                              final existing = await DatabaseService.instance
                                  .getProductBatches(widget.product!.id!);
                              final qty = double.tryParse(_stockController.text.trim()) ??
                                  widget.product!.stock;
                              if (existing.isEmpty && qty > 0) {
                                final buy = widget.product!.costPrice ?? 0;
                                final sell = double.tryParse(_priceController.text.trim()) ??
                                    widget.product!.price;
                                await ref.read(batchActionsProvider).addBatch(
                                      ProductBatch(
                                        productId: widget.product!.id!,
                                        batchNumber: 'INITIAL-${widget.product!.id}',
                                        barcode: _barcodeController.text.trim(),
                                        purchasePrice: buy,
                                        sellingPrice: sell,
                                        stock: qty,
                                        productionDate: _mfgDate,
                                        expiryDate: _expDate,
                                        purchaseDate: DateTime.now(),
                                        branchId: widget.product!.branchId,
                                      ),
                                    );
                                if (mounted) setState(() {});
                              }
                            }
                          },
                        ),
                        if (_trackBatches) ...[
                          const SizedBox(height: 8),
                          if (widget.product?.id == null)
                            Text(
                              'Save the product first, then you can add batches here.',
                              style: TextStyle(fontSize: 12, color: context.onSurface.withValues(alpha: 0.7)),
                            )
                          else
                            FutureBuilder<List<ProductBatch>>(
                              future: DatabaseService.instance.getProductBatches(widget.product!.id!),
                              builder: (context, snapshot) {
                                final batches = snapshot.data ?? const <ProductBatch>[];
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Batches (${batches.length})',
                                          style: const TextStyle(fontWeight: FontWeight.w600),
                                        ),
                                        ElevatedButton.icon(
                                          onPressed: () async {
                                            final added = await showDialog<bool>(
                                              context: context,
                                              builder: (_) => QuickAddBatchDialog(
                                                product: widget.product!,
                                                defaultBarcode: _barcodeController.text.trim(),
                                              ),
                                            );
                                            if (added == true && mounted) setState(() {});
                                          },
                                          icon: const Icon(Icons.add, size: 16),
                                          label: const Text('Add Batch'),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    if (batches.isEmpty)
                                      const Text('No batches yet. Tap "Add Batch" above.', style: TextStyle(fontSize: 12, color: Colors.grey))
                                    else
                                      ...batches.map((b) => Card(
                                            margin: const EdgeInsets.only(bottom: 6),
                                            child: ListTile(
                                              dense: true,
                                              title: Text(
                                                '${b.batchNumber} • Sell: Rs. ${(b.sellingPrice ?? 0).toStringAsFixed(2)}',
                                                style: const TextStyle(fontWeight: FontWeight.w600),
                                              ),
                                              subtitle: Text(
                                                'Qty: ${b.stock} • Buy: Rs. ${(b.purchasePrice ?? 0).toStringAsFixed(2)}${b.expiryDate != null ? ' • EXP: ${b.expiryDate!.toIso8601String().split('T').first}' : ''}',
                                              ),
                                              trailing: TextButton(
                                                onPressed: () async {
                                                  final updated = await showDialog<bool>(
                                                    context: context,
                                                    builder: (_) => QuickEditBatchDialog(batch: b),
                                                  );
                                                  if (updated == true && mounted) setState(() {});
                                                },
                                                child: const Text('Edit'),
                                              ),
                                            ),
                                          )),
                                  ],
                                );
                              },
                            ),
                        ],
                        if (!_trackBatches) ...[
                          const Divider(),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: _mfgDate ?? DateTime.now(),
                                      firstDate: DateTime(2015),
                                      lastDate: DateTime(2040),
                                    );
                                    if (picked != null) setState(() => _mfgDate = picked);
                                  },
                                  icon: const Icon(Icons.calendar_today, size: 16),
                                  label: Text(_mfgDate == null
                                      ? 'Manufacture Date (Optional)'
                                      : 'MFG: ${_mfgDate!.toIso8601String().split('T').first}'),
                                ),
                              ),
                              if (_mfgDate != null)
                                IconButton(
                                  icon: const Icon(Icons.close, size: 16),
                                  tooltip: 'Clear Manufacture Date',
                                  onPressed: () => setState(() => _mfgDate = null),
                                ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: _expDate ?? DateTime.now(),
                                      firstDate: DateTime(2015),
                                      lastDate: DateTime(2050),
                                    );
                                    if (picked != null) setState(() => _expDate = picked);
                                  },
                                  icon: const Icon(Icons.event_available, size: 16),
                                  label: Text(_expDate == null
                                      ? 'Expiry Date (Optional)'
                                      : 'EXP: ${_expDate!.toIso8601String().split('T').first}'),
                                ),
                              ),
                              if (_expDate != null)
                                IconButton(
                                  icon: const Icon(Icons.close, size: 16),
                                  tooltip: 'Clear Expiry Date',
                                  onPressed: () => setState(() => _expDate = null),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Optional: If you later enable Batches, these dates move into Batch 0 automatically.',
                            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          const Text(
                            'Product Discount (Optional)',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextFormField(
                                  controller: _discountController,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    labelText: 'Product Discount (Optional)',
                                    hintText: _discountType == 'percentage' ? 'e.g. 10' : 'e.g. 50',
                                    prefixText: _discountType == 'fixed' ? 'Rs. ' : null,
                                    suffixText: _discountType == 'percentage' ? '%' : null,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  initialValue: _discountType,
                                  isExpanded: true,
                                  decoration: const InputDecoration(labelText: 'Type'),
                                  items: const [
                                    DropdownMenuItem(value: 'fixed', child: Text('Rs. (Fixed)')),
                                    DropdownMenuItem(value: 'percentage', child: Text('% (Percent)')),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) setState(() => _discountType = v);
                                  },
                                ),
                              ),
                              if (widget.product?.id != null) ...[
                                const SizedBox(width: 8),
                                ElevatedButton(
                                  onPressed: () async {
                                    final val = double.tryParse(_discountController.text.trim()) ?? 0.0;
                                    final notifier = ref.read(discountsProvider.notifier);
                                    final existing = notifier.getActiveDiscountSync(widget.product!.id!);
                                    if (val <= 0) {
                                      if (existing?.id != null) {
                                        await notifier.deleteDiscount(existing!.id!);
                                      }
                                    } else {
                                      final d = Discount(
                                        id: existing?.id,
                                        productId: widget.product!.id,
                                        discountValue: val,
                                        discountType: _discountType,
                                        startDate: DateTime.now().subtract(const Duration(hours: 1)),
                                        endDate: DateTime.now().add(const Duration(days: 365)),
                                        isActive: true,
                                      );
                                      if (existing != null) {
                                        await notifier.updateDiscount(d);
                                      } else {
                                        await notifier.addDiscount(d);
                                      }
                                    }
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Product discount updated')),
                                      );
                                    }
                                  },
                                  child: const Text('Apply'),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 18),
                          const Divider(),
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _stockController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: AppLocalizations.of(context)!.stockQuantityLabel,
                              hintText: '0.0',
                            ),
                            validator: (value) {
                              if (_trackBatches) return null;
                              if (value != null && value.trim().isNotEmpty) {
                                final parsed = double.tryParse(value.trim());
                                if (parsed == null) {
                                  return AppLocalizations.of(context)!.invalidQuantity;
                                }
                                if (parsed < 0) {
                                  return posL10n.stockCannotBeNegative;
                                }
                              }
                              return null;
                            },
                          ),
                        ],
                      ],
                    ),
                  ),

                  if (_productType == 'product') const SizedBox(height: 20),
                  
                  // Category Selection — Search and Subcategories
                  AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              AppLocalizations.of(context)!.category,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: context.subText,
                              ),
                            ),
                            if (_selectedCategory != null)
                              Builder(
                                builder: (context) {
                                  String selectedPrefix = 'Selected';
                                  final locale = Localizations.localeOf(context).languageCode;
                                  if (locale == 'si') {
                                    selectedPrefix = 'තෝරාගෙන ඇත';
                                  } else if (locale == 'ta') {
                                    selectedPrefix = 'தேர்ந்தெடுக்கப்பட்டது';
                                  } else if (locale == 'hi') {
                                    selectedPrefix = 'चयनित';
                                  } else if (locale == 'bn') {
                                    selectedPrefix = 'নির্বাচিত';
                                  } else if (locale == 'dv') {
                                    selectedPrefix = 'ހޮވާފައިވަނީ';
                                  }
                                  return Text(
                                    '$selectedPrefix: ${context.getLocalizedCategory(_selectedCategory!)}',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Search box for categories with Singlish / Sinhala / English support
                        SinglishTextFormField(
                          controller: _categorySearchController,
                          showSuggestionBanner: false,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Search categories (Singlish / සිංහල / English)...',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: _categorySearchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      setState(() {
                                        _categorySearchController.clear();
                                      });
                                    },
                                  )
                                : null,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        if (_categorySearchController.text.trim().isNotEmpty) ...[
                          // Display filtered search results
                          Text(
                            'Search Results',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: context.subText,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Builder(
                            builder: (context) {
                              final query = _categorySearchController.text.trim();
                              final matchingMain = CategorySearchUtil.filterMainCategories(query, context: context);
                              final matchingSub = CategorySearchUtil.filterSubcategories(query, context: context);

                              if (matchingMain.isEmpty && matchingSub.isEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.search_off_rounded,
                                          size: 32,
                                          color: context.subText.withValues(alpha: 0.5),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          'No categories found for "$query".',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: context.subText,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Try searching in Singlish (e.g. kiri, parippu, mas, seeni, pan), Sinhala, or English.',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: context.subText.withValues(alpha: 0.7),
                                            fontSize: 11,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }

                              return Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  ...matchingMain.map((main) {
                                    final isSelected = _selectedCategory == main;
                                    final color = CategoryIconUtil.getColorForMainCategory(main);
                                    return GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _selectedCategory = main;
                                        });
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? color.withValues(alpha: 0.15)
                                              : context.cardColor,
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(
                                            color: isSelected ? color : context.borderColor.withValues(alpha: 0.4),
                                            width: 1.0,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              CategoryIconUtil.getIconForMainCategory(main),
                                              size: 16,
                                              color: isSelected ? color : context.subText,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              context.getLocalizedCategory(main),
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 12,
                                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                                color: isSelected ? color : context.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }),
                                  ...matchingSub.map((sub) {
                                    final isSelected = _selectedCategory == sub;
                                    final color = CategoryIconUtil.getColorForCategory(sub);
                                    final parentMain = CategoryConstants.getMainCategory(sub);
                                    return GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _selectedCategory = sub;
                                        });
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? color.withValues(alpha: 0.15)
                                              : context.cardColor,
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(
                                            color: isSelected ? color : context.borderColor.withValues(alpha: 0.4),
                                            width: 1.0,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              CategoryIconUtil.getIconForCategory(sub),
                                              size: 16,
                                              color: isSelected ? color : context.subText,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${context.getLocalizedCategory(sub)} (${context.getLocalizedCategory(parentMain)})',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 12,
                                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                                color: isSelected ? color : context.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              );
                            },
                          ),
                        ] else ...[
                          // Display main categories
                          Text(
                            'Main Categories',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: context.subText,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: CategoryConstants.mainCategories.map((main) {
                              final parentMain = CategoryConstants.getMainCategory(_selectedCategory);
                              final isParentSelected = parentMain == main;
                              final color = CategoryIconUtil.getColorForMainCategory(main);
                              return GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedCategory = main;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isParentSelected
                                        ? color.withValues(alpha: 0.15)
                                        : context.cardColor,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isParentSelected ? color : context.borderColor.withValues(alpha: 0.4),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        CategoryIconUtil.getIconForMainCategory(main),
                                        size: 16,
                                        color: isParentSelected ? color : context.subText,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        context.getLocalizedCategory(main),
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: isParentSelected ? FontWeight.w700 : FontWeight.w500,
                                          color: isParentSelected ? color : context.onSurface,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),

                          // If a main category is selected, display its subcategories below it
                          Builder(
                            builder: (context) {
                              final parentMain = CategoryConstants.getMainCategory(_selectedCategory);
                              final subs = CategoryConstants.subsFor(parentMain);
                              if (subs.isEmpty) return const SizedBox.shrink();
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 16),
                                  const Divider(),
                                  const SizedBox(height: 8),
                                  Builder(
                                    builder: (context) {
                                      final locale = Localizations.localeOf(context).languageCode;
                                      final localizedParent = context.getLocalizedCategory(parentMain);
                                      String label;
                                      if (locale == 'si') {
                                        label = '$localizedParent සඳහා උපකාණ්ඩ';
                                      } else if (locale == 'ta') {
                                        label = '$localizedParent இன் துணைப்பிரிவுகள்';
                                      } else if (locale == 'hi') {
                                        label = '$localizedParent के लिए उपश्रेणियाँ';
                                      } else if (locale == 'bn') {
                                        label = '$localizedParent-এর উপশ্রেণী';
                                      } else if (locale == 'dv') {
                                        label = '$localizedParent ގެ ސަބްކެޓަގަރީތައް';
                                      } else {
                                        label = 'Subcategories for $parentMain';
                                      }
                                      return Text(
                                        label,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: context.subText,
                                        ),
                                      );
                                    }
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: subs.map((sub) {
                                      final isSelected = _selectedCategory == sub;
                                      final color = CategoryIconUtil.getColorForCategory(sub);
                                      return GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            _selectedCategory = sub;
                                          });
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          decoration: BoxDecoration(
                                            color: isSelected
                                                ? color.withValues(alpha: 0.15)
                                                : context.cardColor,
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(
                                              color: isSelected ? color : context.borderColor.withValues(alpha: 0.4),
                                              width: 1.0,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                CategoryIconUtil.getIconForCategory(sub),
                                                size: 16,
                                                color: isSelected ? color : context.subText,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                context.getLocalizedCategory(sub),
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontSize: 12,
                                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                                  color: isSelected ? color : context.onSurface,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),

                  if (_productType == 'product') ...[
                    const SizedBox(height: 16),
                    AppCard(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Theme(
                        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 12),
                          leading: const Icon(
                            Icons.notifications_active_outlined,
                            color: Color(0xFFF59E0B),
                            size: 20,
                          ),
                          title: Text(
                            AppLocalizations.of(context)!.minStockAlertLabel,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${AppLocalizations.of(context)!.minStockAlertLabel}: ${_minStockController.text.trim().isEmpty ? '10' : _minStockController.text.trim()}',
                            style: TextStyle(fontSize: 11.5, color: context.subText),
                          ),
                          children: [
                            TextFormField(
                              controller: _minStockController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: AppLocalizations.of(context)!.minStockAlertLabel,
                                hintText: '10.0',
                                helperText: posL10n.minStockHelperText(
                                  _minStockController.text.trim().isEmpty ? '10' : _minStockController.text.trim(),
                                ),
                                helperMaxLines: 2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 40),
                  
                  GradientButton(
                    onPressed: _isSubmitting ? null : _saveProduct,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(color: Colors.white),
                          )
                        : Text(widget.product != null 
                            ? AppLocalizations.of(context)!.updateProduct 
                            : AppLocalizations.of(context)!.addProduct),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);
}

  Future<void> _showPackCostCalculatorDialog() async {
    final posL10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _PackCostCalculatorDialog(
        initialPackCost: _costPriceController.text.trim(),
        selectedUnit: _selectedUnit,
        currencySymbol: globalAppRegion.currencySymbol,
        posL10n: posL10n,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _costPriceController.text = result;
      });
    }
  }

  Widget _buildUnitChip(String unit, String label) {
    final isSelected = _selectedUnit == unit;
    return InkWell(
      onTap: () => setState(() => _selectedUnit = unit),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF10B981)
              : (context.isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFF10B981) : (context.isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
            width: isSelected ? 1.5 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFF10B981).withValues(alpha: 0.3),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            color: isSelected ? Colors.white : (context.isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155)),
          ),
        ),
      ),
    );
  }
}

class _PackCostCalculatorDialog extends StatefulWidget {
  final String initialPackCost;
  final String selectedUnit;
  final String currencySymbol;
  final PosL10n posL10n;

  const _PackCostCalculatorDialog({
    required this.initialPackCost,
    required this.selectedUnit,
    required this.currencySymbol,
    required this.posL10n,
  });

  @override
  State<_PackCostCalculatorDialog> createState() =>
      _PackCostCalculatorDialogState();
}

class _PackCostCalculatorDialogState extends State<_PackCostCalculatorDialog> {
  late final TextEditingController _packCostCtrl;
  final TextEditingController _packQtyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _packCostCtrl = TextEditingController(text: widget.initialPackCost);
  }

  @override
  void dispose() {
    _packCostCtrl.dispose();
    _packQtyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final packCost = double.tryParse(_packCostCtrl.text.trim()) ?? 0.0;
    final packQty = double.tryParse(_packQtyCtrl.text.trim()) ?? 0.0;
    final unitCost = (packCost > 0 && packQty > 0) ? (packCost / packQty) : null;
    final l10n = widget.posL10n;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(l10n.packCalcTitle),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.packCalcDesc(widget.selectedUnit, widget.currencySymbol),
              style: TextStyle(fontSize: 12.5, color: context.subText),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _packCostCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.packCalcTotalCostLabel,
                prefixText: '${widget.currencySymbol} ',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _packQtyCtrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.packCalcUnitsLabel(widget.selectedUnit),
                suffixText: widget.selectedUnit,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (unitCost != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  l10n.packCalcResultText(
                    widget.selectedUnit,
                    widget.currencySymbol,
                    unitCost.toStringAsFixed(2),
                  ),
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF10B981),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        ElevatedButton(
          onPressed: unitCost == null
              ? null
              : () => Navigator.of(context).pop(unitCost.toStringAsFixed(2)),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          child: Text(l10n.packCalcApplyBtn),
        ),
      ],
    );
  }
}


