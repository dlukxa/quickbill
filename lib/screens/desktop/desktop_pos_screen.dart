import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/theme.dart';
import '../../main.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/smart_intelligence_service.dart';
import '../../providers/smart_intelligence_provider.dart';
import '../../widgets/settings/firebase_cloud_connect_panel.dart';
import 'desktop_switch_account_screen.dart';
import '../home/home_screen.dart';
import '../../models/cart_item.dart';
import '../../models/employee.dart';
import '../../models/product.dart';
import '../../models/product_batch.dart';
import '../../models/customer.dart';
import '../../models/sale_item.dart';
import '../../providers/sale_provider.dart';
import '../../services/pdf_service.dart';
import '../../services/printing_service.dart';
import '../../services/cash_drawer_service.dart';
import '../../services/share_service.dart';
import '../../providers/preference_provider.dart';
import '../../providers/business_modules_provider.dart';
import '../../models/business_modules.dart';
import '../../providers/branch_provider.dart';
import '../../providers/cart_provider.dart';
import '../../providers/held_bills_provider.dart';
import '../../providers/rush_group_provider.dart';
import '../../providers/pinned_products_provider.dart';
import '../../services/customer_display_server.dart';
import '../../services/database_service.dart';
import '../../widgets/pos/shift_close_z_report_dialog.dart';
import '../../widgets/pos/owner_pin_dialog.dart';
import '../../widgets/pos/quick_return_exchange_dialog.dart';
import '../../widgets/pos/cash_in_out_dialog.dart';
import '../../widgets/pos/missing_items_dialog.dart';
import '../../widgets/pos/out_of_stock_prompt_dialog.dart';
import '../../widgets/pos/rush_group_panel.dart';
import '../../widgets/inventory/stock_increase_reason_dialog.dart';
import '../../widgets/hover_highlight.dart';
import '../../widgets/pos/keyboard_shortcuts_dialog.dart';
import '../../services/missing_items_service.dart';
import '../../services/loyalty_points_service.dart';
import '../../services/pos_sound_service.dart';
import '../../utils/tax_calculator.dart';
import '../../providers/employee_provider.dart';
import '../../providers/product_provider.dart';
import '../../models/sale.dart';
import '../../providers/customer_provider.dart';
import '../../utils/formatters.dart';
import '../../utils/category_icon_util.dart';
import '../../utils/l10n_extensions.dart';
import '../../widgets/cached_product_image.dart';
import '../../widgets/category_product_image.dart';
import '../../services/seasonal_theme_service.dart';
import '../../widgets/store_logo_widget.dart';
import '../../widgets/receipt/receipt_preview_dialog.dart';
import '../billing/quick_item_sheet.dart';
import '../billing/batch_selection_sheet.dart';
import '../customers/customer_list_screen.dart';
import '../reports/reports_screen.dart';
import '../reports/sales_report_screen.dart';
import '../reports/expense_management_screen.dart';
import '../reports/vat_report_screen.dart';
import '../settings/add_employee_screen.dart';
import '../settings/settings_screen.dart';
import '../../services/sinhala_search_service.dart';
import '../../services/sinhala_transliteration_service.dart';
import '../../widgets/sinhala_transliteration_input.dart';
import '../../widgets/sinhala_input_field.dart';
import '../../widgets/pos/empty_cart_mini_game.dart';
import '../settings/employee_list_screen.dart';
import '../stock/add_batch_screen.dart';
import '../stock/add_product_screen.dart';
import '../stock/stock_screen.dart';
import '../stock/product_price_manager_screen.dart';
import '../../widgets/add_stock_dialog.dart';
import '../../widgets/variable_quantity_dialog.dart';
import '../../widgets/cart_quantity_edit_dialog.dart';
import '../../widgets/cart_item_discount_dialog.dart';
import '../suppliers/supplier_list_screen.dart';
import '../suppliers/purchase_management_screen.dart';
import '../returns/sales_history_screen.dart';
import 'dart:async';
import '../../services/pos_barcode_service.dart';
import '../../providers/desktop_nav_provider.dart';
import '../discount/discount_list_screen.dart';
import '../../utils/pos_l10n.dart';
import '../ai/ai_assistant_screen.dart';
import '../appointments/appointments_calendar_screen.dart';
import '../orders/orders_board_screen.dart';
import '../services/services_list_screen.dart';

/// Full-screen Windows POS with:
/// - USB/Bluetooth barcode scanner via keyboard capture
/// - 5-column product grid
/// - Live cart + checkout panel
/// - Cashier management sidebar (owner only)
class DesktopPosScreen extends ConsumerStatefulWidget {
  final String shopUid;

  const DesktopPosScreen({super.key, this.shopUid = ''});

  @override
  ConsumerState<DesktopPosScreen> createState() => _DesktopPosScreenState();
}

class _DesktopPosScreenState extends ConsumerState<DesktopPosScreen> {
  static const String _kQueueActionNewRushGroup = '__QB_NEW_RUSH_GROUP__';
  String _searchQuery = '';
  Timer? _searchDebounce;
  bool _isRushGroupSaving = false;
  bool _isSwitchingRushGroup = false;
  bool _shiftTappedAlone = false;
  ProviderSubscription<List<CartItem>>? _cartSyncSub;
  final ScrollController _rushListScrollCtrl = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _searchSinhalaFormatter = SinhalaInputFormatter(enabled: false);
  bool _showCashierPanel = false;
  bool _isWholesaleMode = false; // Retail vs Wholesale price mode toggle

  // View Options (Grid vs List, Column count)
  bool _isQuickCashProcessing = false;
  double _cartPanelWidth = 340.0;
  bool _isDraggingSplitter = false;
  String _viewMode = 'grid'; // 'grid' | 'list'
  int _gridColumns = 5; // 3, 4, 5, 6
  int _listColumns = 1; // 1, 2
  List<String> _quickPinCategoryOrder = [];
  String? _selectedSwapCategory;
  final GlobalKey _cartHeaderKey = GlobalKey();
  final ScrollController _catalogScrollCtrl = ScrollController();
  final ScrollController _cartScrollCtrl = ScrollController();
  bool _showCartScrollDown = false;
  bool _hideUpsellStrip = false;
  List<Product>? _cachedPosProducts;
  // Memoized POS catalog caches so rebuilds / search churn never re-filter 4,500+ products unnecessarily
  List<Product>? _posFilterSource;
  String _posFilterQueryKey = '';
  List<Product> _posNonDeletedCache = const [];
  List<Product> _posInStockCache = const [];
  List<Product> _posFilteredCache = const [];
  static const int _catalogPageSize = 40;
  int _visibleCatalogLimit = 40;
  int _lastFilteredTotal = 0;

  void _triggerFlyToCart(BuildContext itemCtx, String label, Color color) {
    if (!ref.read(settingsProvider).enableAnimations) return;
    final overlay = Overlay.maybeOf(context);
    final itemBox = itemCtx.findRenderObject() as RenderBox?;
    final cartBox =
        _cartHeaderKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null ||
        itemBox == null ||
        cartBox == null ||
        !itemBox.hasSize ||
        !cartBox.hasSize) {
      return;
    }

    final start =
        itemBox.localToGlobal(itemBox.size.center(Offset.zero));
    final end = cartBox.localToGlobal(cartBox.size.center(Offset.zero));

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: IgnorePointer(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 340),
            curve: Curves.easeInOutCubic,
            onEnd: () {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (entry.mounted) entry.remove();
              });
            },
            builder: (_, t, __) {
              // Parabolic arc upward slightly before dropping into cart
              final x = start.dx + (end.dx - start.dx) * t;
              final arcLift = -42.0 * (4.0 * t * (1.0 - t));
              final y = start.dy + (end.dy - start.dy) * t + arcLift;
              final scale = 1.0 - (0.45 * t);
              final opacity = t < 0.78 ? 1.0 : ((1.0 - t) / 0.22).clamp(0.0, 1.0);

              return Stack(
                children: [
                  Positioned(
                    left: x - 55,
                    top: y - 16,
                    child: Opacity(
                      opacity: opacity,
                      child: Transform.scale(
                        scale: scale,
                        child: Material(
                          color: Colors.transparent,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 130),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: color.withValues(alpha: 0.45),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Text(
                              '+ $label',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    overlay.insert(entry);
  }

  // ─── Barcode Scanner (Keyboard Capture & Sequential Queue) ────────────────
  // USB/BT scanners send keystrokes very fast then press Enter or Tab.
  // We buffer characters and queue scans sequentially to prevent race conditions.
  final StringBuffer _barcodeBuffer = StringBuffer();
  DateTime? _lastKeystroke;
  DateTime? _lastScanHandledTime;
  String? _lastScanHandledValue;
  Timer? _scanCompletionTimer;
  final List<String> _scanQueue = [];
  bool _isProcessingQueue = false;
  double _scanMultiplier = 1.0;

  @override
  void initState() {
    super.initState();
    _loadViewPreferences();
    _catalogScrollCtrl.addListener(_onCatalogScroll);
    _cartScrollCtrl.addListener(_onCartScroll);
    _cartSyncSub = ref.listenManual<List<CartItem>>(cartProvider, (_, nextCart) {
      if (!_isSwitchingRushGroup && ref.read(rushGroupProvider).isModeActive) {
        ref.read(rushGroupProvider.notifier).syncActiveCart(nextCart);
      }
    });
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  void _onCartScroll() {
    if (!_cartScrollCtrl.hasClients) return;
    final pos = _cartScrollCtrl.position;
    final shouldShow = pos.maxScrollExtent > 12 &&
        pos.pixels < pos.maxScrollExtent - 24;
    if (shouldShow != _showCartScrollDown && mounted) {
      setState(() => _showCartScrollDown = shouldShow);
    }
  }

  void _onCatalogScroll() {
    if (!_catalogScrollCtrl.hasClients) return;
    if (_catalogScrollCtrl.position.pixels >=
        _catalogScrollCtrl.position.maxScrollExtent - 320) {
      if (_visibleCatalogLimit < _lastFilteredTotal) {
        setState(() {
          _visibleCatalogLimit =
              (_visibleCatalogLimit + _catalogPageSize)
                  .clamp(0, _lastFilteredTotal);
        });
      }
    }
  }

  Future<void> _loadViewPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _viewMode = prefs.getString('desktop_pos_view_mode') ?? 'grid';
        _gridColumns = prefs.getInt('desktop_pos_grid_columns') ?? 5;
        _listColumns = prefs.getInt('desktop_pos_list_columns') ?? 1;
        _cartPanelWidth =
            (prefs.getDouble('desktop_pos_cart_width') ?? 340.0).clamp(280.0, 680.0);
        _quickPinCategoryOrder =
            prefs.getStringList('desktop_quick_pin_category_order') ?? [];
      });
    }
  }

  void _setViewMode(String mode) async {
    setState(() => _viewMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('desktop_pos_view_mode', mode);
  }

  void _setGridColumns(int cols) async {
    setState(() => _gridColumns = cols);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('desktop_pos_grid_columns', cols);
  }

  void _setListColumns(int cols) async {
    setState(() => _listColumns = cols);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('desktop_pos_list_columns', cols);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scanCompletionTimer?.cancel();
    _cartSyncSub?.close();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _catalogScrollCtrl.dispose();
    _cartScrollCtrl.dispose();
    _rushListScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _ejectCashDrawer({bool isManual = false}) async {
    final currentEmp = ref.read(currentEmployeeProvider).valueOrNull;
    final settings = ref.read(settingsProvider);
    if (isManual && currentEmp != null && !currentEmp.canManageCashDrawer) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              settings.languageCode == 'si'
                  ? 'මුදල් ලාච්චුව විවෘත කිරීමට ඔබට අවසර නැත.'
                  : 'Access denied: Cash Drawer permission required.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    final res = await CashDrawerService.instance.openCashDrawer(settings, isManual: isManual);
    if (isManual) {
      final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
      final staff = ref.read(currentEmployeeProvider).valueOrNull?.name;
      SmartIntelligenceService.instance.recordWatchdogEvent(
        branchId: branchId,
        type: 'drawer_open',
        staffName: staff,
      );
    }
    if (isManual && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.point_of_sale_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  res.success ? PosL10n.of(settings.languageCode).drawerEjected : res.message,
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          backgroundColor: res.success ? AppTheme.primaryGreen : Colors.orange.shade800,
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          width: 320,
        ),
      );
    }
  }

  void _openAddStockPicker() {
    final currentEmp = ref.read(currentEmployeeProvider).valueOrNull;
    if (currentEmp != null && !currentEmp.canManageInventory) {
      if (mounted) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? 'තොග වෙනස් කිරීමට ඔබට අවසර නැත (Inventory අවසරය අවශ්‍යයි).'
                  : 'Access denied: Inventory permission required to restock items.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    final products = ref.read(productsProvider).valueOrNull ?? [];

    showDialog(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final searchCtrl = TextEditingController();
        return StatefulBuilder(
          builder: (context, setModalState) {
            final query = searchCtrl.text.trim();
            final filtered = query.isEmpty
                ? products.where((p) => p.deleted != true).toList()
                : SinhalaSearchService.filterAndRank(products.where((p) => p.deleted != true).toList(), query);

            return Dialog(
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 520,
                height: 560,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.add_box_rounded, color: AppTheme.primaryGreen, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Add Stock / Receive Inventory',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              'Select a product to restock in bulk, bags, or packs',
                              style: GoogleFonts.inter(fontSize: 11, color: isDark ? Colors.white54 : const Color(0xFF64748B)),
                            ),
                          ],
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SinglishTextField(
                      controller: searchCtrl,
                      showSuggestionBanner: false,
                      autofocus: true,
                      onChanged: (_) => setModalState(() {}),
                      onConverted: () => setModalState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search product name (Sinhala/Singlish), barcode...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: query.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchCtrl.clear();
                                  setModalState(() {});
                                },
                              )
                            : null,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.inventory_2_outlined, size: 48, color: isDark ? Colors.white24 : Colors.grey[400]),
                                  const SizedBox(height: 12),
                                  Text(
                                    query.isEmpty ? 'No products registered yet.' : 'No product matching "$query"',
                                    style: GoogleFonts.inter(color: isDark ? Colors.white60 : Colors.grey[600]),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    onPressed: () {
                                      Navigator.pop(context);
                                      _openAddProduct(
                                        product: query.isNotEmpty
                                            ? Product(
                                                name: query,
                                                price: 0.0,
                                                stock: 0.0,
                                                minStock: 10.0,
                                                unit: 'pcs',
                                                type: 'product',
                                                trackBatches: false,
                                              )
                                            : null,
                                      );
                                    },
                                    icon: const Icon(Icons.add, size: 18),
                                    label: Text(query.isNotEmpty ? '+ Create "$query"' : '+ Add New Product'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.primaryGreen,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (context, i) {
                                final p = filtered[i];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  title: Text(
                                    p.sinhalaOrName,
                                    style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '${p.nameEnglish ?? p.name} • Rs. ${p.price.toStringAsFixed(2)} / ${p.unit}',
                                    style: GoogleFonts.inter(fontSize: 12),
                                  ),
                                  trailing: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: AppTheme.stockStatusColor(p.stockStatus).withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      p.formattedStock,
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.stockStatusColor(p.stockStatus),
                                      ),
                                    ),
                                  ),
                                  onTap: () {
                                    Navigator.pop(context);
                                    AddStockDialog.show(context, product: p, isDark: isDark);
                                  },
                                );
                              },
                            ),
                    ),
                    const Divider(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            _openAddProduct();
                          },
                          icon: const Icon(Icons.add_circle_outline, size: 16, color: AppTheme.primaryGreen),
                          label: Text(
                            '+ Register New Product',
                            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.primaryGreen),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openAddProduct({String? initialBarcode, String? initialName, Product? product}) {
    final currentEmp = ref.read(currentEmployeeProvider).valueOrNull;
    if (currentEmp != null && !currentEmp.canManageInventory) {
      if (mounted) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? 'අලුත් භාණ්ඩ ඇතුළත් කිරීමට ඔබට අවසර නැත (Inventory අවසරය අවශ්‍යයි).'
                  : 'Access denied: Inventory permission required to add or edit products.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddProductScreen(
          product: product,
          initialBarcode: initialBarcode,
          initialName: initialName,
        ),
      ),
    );
  }

  void _openQuickCustomItem() {
    showDialog(
      context: context,
      builder: (_) => _QuickCustomItemDialog(
        isDark: ref.watch(settingsProvider).isDarkMode,
        onAdd: (name, price, qty) {
          ref.read(cartProvider.notifier).addQuickItem(
            name: name,
            price: price,
            quantity: qty,
          );
          final branchId = ref.read(currentBranchIdProvider);
          MissingItemsService.instance.recordUnlistedItem(
            branchId: branchId,
            name: name,
            price: price,
            soldQty: qty,
          );
          _showBarcodeSnack('✓ Added "$name" (${qty.toInt()}x Rs. ${price.toStringAsFixed(2)}) to cart');
        },
      ),
    );
  }

  bool _handleKeyEvent(KeyEvent event) {
    // Only process POS shortcuts & barcode buffer when POS tab (index 0) is active
    if (!mounted || ref.read(desktopNavIndexProvider) != 0) {
      _shiftTappedAlone = false;
      return false;
    }

    // Do not process global POS shortcuts if a modal/dialog or other route is currently pushed on top
    if (ModalRoute.of(context)?.isCurrent != true) {
      _shiftTappedAlone = false;
      return false;
    }

    final key = event.logicalKey;
    final isShiftKey = key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.shift;

    // Standalone Shift tap in Quick Bills mode -> instantly create next customer at the top!
    // (Holding Shift + another key for uppercase typing cancels _shiftTappedAlone safely.)
    if (event is KeyUpEvent) {
      if (isShiftKey && _shiftTappedAlone) {
        _shiftTappedAlone = false;
        final noRecentScanChar = _lastKeystroke == null ||
            DateTime.now().difference(_lastKeystroke!).inMilliseconds > 180;
        if (noRecentScanChar &&
            ref.read(settingsProvider).showQuickBillsMode &&
            ref.read(rushGroupProvider).isModeActive) {
          _enqueueNewRushGroup();
          return true;
        }
      }
      return false;
    }

    if (event is! KeyDownEvent) return false;

    if (isShiftKey) {
      _shiftTappedAlone = true;
      return false;
    } else {
      _shiftTappedAlone = false;
    }

    // F2 = Focus Search Bar
    if (key == LogicalKeyboardKey.f2) {
      _searchFocusNode.requestFocus();
      return true;
    }

    // Escape = Clear search or unfocus
    if (key == LogicalKeyboardKey.escape) {
      if (_searchController.text.isNotEmpty) {
        _searchController.clear();
        setState(() => _searchQuery = '');
        return true;
      }
      _searchFocusNode.unfocus();
    }

    // F12 or Ctrl+Enter / Cmd+Enter = Quick Checkout (or Save All Groups in Quick Bills Mode)
    if (key == LogicalKeyboardKey.f12 ||
        ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
            (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed))) {
      final rushState = ref.read(rushGroupProvider);
      if (ref.read(settingsProvider).showQuickBillsMode && rushState.isModeActive) {
        if (_computeRushGroupsGrandTotal(ref.read(cartProvider)) > 0) {
          _saveRushGroupsAsSeparateBills();
          return true;
        }
        return false;
      }
      final cart = ref.read(cartProvider);
      if (cart.isNotEmpty) {
        final subtotal = cart.fold(0.0, (s, item) => s + item.total);
        _showCheckout(subtotal);
        return true;
      }
    }

    // F3 or Ctrl+N / Cmd+N = Add New Product on PC (only if employee has inventory access)
    if (key == LogicalKeyboardKey.f3 ||
        (key == LogicalKeyboardKey.keyN &&
            (HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isMetaPressed))) {
      _openAddProduct();
      return true;
    }

    // Ctrl+I / Cmd+I = Quick Custom Item on PC (keep F4 free for global Invoices & Sales tab)
    if (key == LogicalKeyboardKey.keyI &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      _openQuickCustomItem();
      return true;
    }

    // F6 = Hold / Park Current Bill (or New Group in Quick Bills Mode)
    if (key == LogicalKeyboardKey.f6) {
      if (ref.read(settingsProvider).showQuickBillsMode &&
          ref.read(rushGroupProvider).isModeActive) {
        _enqueueNewRushGroup();
        return true;
      }
      if (ref.read(cartProvider).isNotEmpty) {
        _holdCurrentBill();
        return true;
      }
    }

    // F8 = Quick Return & Exchange by Bill # (only if employee has return permission)
    if (key == LogicalKeyboardKey.f8) {
      final currentEmp = ref.read(currentEmployeeProvider).valueOrNull;
      if (currentEmp != null && !currentEmp.canProcessReturn) {
        return false; // Let global F8 lock terminal or ignore
      }
      QuickReturnExchangeDialog.show(context);
      return true;
    }

    // Ctrl+R = Add Stock / Restock on PC (keep F5 free for global Customers tab)
    if (key == LogicalKeyboardKey.keyR &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      _openAddStockPicker();
      return true;
    }

    // F9 or Ctrl+D / Cmd+D = Eject Cash Drawer on PC
    if (key == LogicalKeyboardKey.f9 ||
        (key == LogicalKeyboardKey.keyD &&
            (HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isMetaPressed))) {
      _ejectCashDrawer(isManual: true);
      return true;
    }

    // If another TextField (e.g., Cash Given box in Quick Bills) is focused,
    // do not hijack its digits or Enter key as a barcode scan.
    final primaryFocusCtx = FocusManager.instance.primaryFocus?.context;
    final isOtherEditableFocused = !_searchFocusNode.hasFocus &&
        primaryFocusCtx != null &&
        (primaryFocusCtx.widget is EditableText ||
            primaryFocusCtx.findAncestorWidgetOfExactType<EditableText>() !=
                null);
    if (isOtherEditableFocused) {
      _barcodeBuffer.clear();
      _lastKeystroke = null;
      return false;
    }

    // Enter or Tab = End of wired/USB barcode scan (scanners send Enter, NumpadEnter, or Tab)
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      _scanCompletionTimer?.cancel();
      String candidate;
      if (_searchFocusNode.hasFocus) {
        candidate = _searchController.text.trim();
        if (candidate.isEmpty) {
          candidate = _barcodeBuffer.toString().trim();
        }
      } else {
        // When search bar is unfocused, ALWAYS prefer the hardware scanner buffer
        // so stale text left in the search bar never hijacks a scanned barcode.
        candidate = _barcodeBuffer.toString().trim();
        if (candidate.isEmpty) {
          candidate = _searchController.text.trim();
        }
      }
      _barcodeBuffer.clear();
      _lastKeystroke = null;

      if (candidate.isNotEmpty) {
        _enqueueBarcodeScan(candidate);
        return true; // consume event
      }
      return false;
    }

    final now = DateTime.now();
    final timeSinceLast = _lastKeystroke != null
        ? now.difference(_lastKeystroke!).inMilliseconds
        : 0;

    final char = _keyToChar(event);
    if (char != null) {
      // Long pause (>500ms) = new scan or manual typing; reset background scanner buffer
      if (_barcodeBuffer.isNotEmpty && timeSinceLast > 500) {
        _barcodeBuffer.clear();
      }
      _barcodeBuffer.write(char);
      _lastKeystroke = now;

      // Never fire premature background auto-submit while the search TextField is focused
      // (the TextField captures all digits accurately and submits on Enter).
      // When unfocused, only use a conservative 350ms fallback for scanners without an Enter suffix
      // so 13-digit EAN-13 / Code128 barcodes are NEVER cut in half mid-scan.
      _scanCompletionTimer?.cancel();
      if (!_searchFocusNode.hasFocus &&
          _barcodeBuffer.length >= 6 &&
          timeSinceLast <= 120) {
        _scanCompletionTimer = Timer(const Duration(milliseconds: 350), () {
          if (!mounted) return;
          final candidate = _barcodeBuffer.toString().trim();
          if (candidate.length >= 6) {
            _barcodeBuffer.clear();
            _lastKeystroke = null;
            _enqueueBarcodeScan(candidate);
          }
        });
      }
    }

    return false;
  }

  String? _keyToChar(KeyEvent event) {
    const validChars = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-_./+*#@';
    final key = event.logicalKey;
    // 1. Check Numpad keys explicitly (many USB scanners emit numpad keycodes in HID emulation)
    if (key == LogicalKeyboardKey.numpad0) return '0';
    if (key == LogicalKeyboardKey.numpad1) return '1';
    if (key == LogicalKeyboardKey.numpad2) return '2';
    if (key == LogicalKeyboardKey.numpad3) return '3';
    if (key == LogicalKeyboardKey.numpad4) return '4';
    if (key == LogicalKeyboardKey.numpad5) return '5';
    if (key == LogicalKeyboardKey.numpad6) return '6';
    if (key == LogicalKeyboardKey.numpad7) return '7';
    if (key == LogicalKeyboardKey.numpad8) return '8';
    if (key == LogicalKeyboardKey.numpad9) return '9';
    if (key == LogicalKeyboardKey.numpadDecimal) return '.';
    if (key == LogicalKeyboardKey.numpadSubtract) return '-';
    if (key == LogicalKeyboardKey.numpadAdd) return '+';
    if (key == LogicalKeyboardKey.numpadDivide) return '/';
    if (key == LogicalKeyboardKey.numpadMultiply) return '*';

    // 2. Direct character if available on KeyEvent
    final char = event.character;
    if (char != null && char.length == 1 && validChars.contains(char)) {
      return char;
    }

    // 3. Fallback to keyLabel
    final label = key.keyLabel;
    if (label.length == 1 && validChars.contains(label)) {
      return label;
    }
    return null;
  }

  Future<void> _handleBarcodeScan(String raw) async {
    _enqueueBarcodeScan(raw);
  }

  void _enqueueBarcodeScan(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return;

    final now = DateTime.now();
    // Debounce duplicate event triggers within 150ms (e.g. KeyDownEvent AND onSubmitted firing for the exact same physical Enter)
    if (_lastScanHandledValue == clean &&
        _lastScanHandledTime != null &&
        now.difference(_lastScanHandledTime!).inMilliseconds < 150) {
      return;
    }

    _lastScanHandledValue = clean;
    _lastScanHandledTime = now;

    // Immediately clear search text and query so UI doesn't remain filtered to barcode
    if (mounted) {
      if (_searchController.text.isNotEmpty) {
        _searchController.clear();
        setState(() => _searchQuery = '');
      }
    }

    _scanQueue.add(clean);
    _processScanQueue();
  }

  Future<void> _processScanQueue() async {
    if (_isProcessingQueue) return;
    _isProcessingQueue = true;

    try {
      while (_scanQueue.isNotEmpty) {
        final barcode = _scanQueue.removeAt(0);
        if (barcode == _kQueueActionNewRushGroup) {
          _performAddNewRushGroupNow();
          continue;
        }
        await _processBarcode(barcode);
      }
    } finally {
      _isProcessingQueue = false;
      _barcodeBuffer.clear();
      _lastKeystroke = null;
      if (mounted) {
        if (_searchController.text.isNotEmpty) {
          _searchController.clear();
          setState(() => _searchQuery = '');
        }
        // Keep search bar unfocused unless explicitly tapped by user,
        // so consecutive barcode scans never spill into the search box.
        if (_searchFocusNode.hasFocus) {
          _searchFocusNode.unfocus();
        }
      }
    }
  }

  Future<void> _processBarcode(String rawBarcode) async {
    final parsed = PosBarcodeService.parseMultiplierInput(rawBarcode);
    if (parsed.isArmOnly) {
      if (mounted) {
        setState(() => _scanMultiplier = parsed.quantity);
      }
      _showBarcodeSnack(
        '⚡ Next scan multiplier set to ×${parsed.quantity.toInt()} — scan barcode now',
      );
      return;
    }

    final effectiveQty = parsed.quantity > 1 ? parsed.quantity : _scanMultiplier;
    if (_scanMultiplier != 1.0 && mounted) {
      setState(() => _scanMultiplier = 1.0);
    }

    final result = await PosBarcodeService.instance.processBarcodeScan(
      barcode: parsed.barcode,
      ref: ref,
      quantity: effectiveQty,
      playSound: true,
      useWholesalePrice: _isWholesaleMode,
    );

    if (result.isSuccess) {
      PosSoundService.instance.playSuccess();
      final currentCart = ref.read(cartProvider);
      final idx = result.product != null
          ? currentCart.lastIndexWhere(
              (item) =>
                  !item.isQuickItem &&
                  item.product?.id == result.product!.id &&
                  (result.batch == null || item.batchId == result.batch!.id),
            )
          : -1;
      _showBarcodeSnack(
        result.message,
        actionLabel: idx >= 0 ? '×Qty' : null,
        onAction: idx >= 0
            ? () {
                if (!mounted) return;
                final latestCart = ref.read(cartProvider);
                if (idx < latestCart.length) {
                  CartQuantityEditDialog.show(
                    context,
                    item: latestCart[idx],
                    index: idx,
                    isDark: Theme.of(context).brightness == Brightness.dark,
                  );
                }
              }
            : null,
      );
    } else if (result.requiresBatchSelection && result.product != null && mounted) {
      final selectedBatch = await BatchSelectionSheet.show(context, result.product!);
      if (selectedBatch != null && mounted) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        for (int i = 0; i < effectiveQty.round().clamp(1, 999); i++) {
          await _addBatchProductToCart(result.product!, selectedBatch, isDark: isDark);
        }
        final multLabel = effectiveQty > 1 ? ' ×${effectiveQty.toInt()}' : '';
        PosSoundService.instance.playSuccess();
        _showBarcodeSnack('✓ ${result.product!.sinhalaOrName}$multLabel (${selectedBatch.batchNumber}) added');
      }
    } else if (result.product == null) {
      // Check if the scanned barcode is actually a printed Receipt Bill Number!
      final cleanBillCode = result.barcode.replaceAll('*', '').trim();
      if (cleanBillCode.isNotEmpty) {
        final db = await DatabaseService.instance.database;
        final branchId = ref.read(currentBranchIdProvider);
        final billRows = await db.query(
          'sales',
          columns: ['bill_number'],
          where: 'branch_id = ? AND deleted = 0 AND LOWER(TRIM(bill_number)) = LOWER(?)',
          whereArgs: [branchId, cleanBillCode],
          limit: 1,
        );
        if (billRows.isNotEmpty && mounted) {
          PosSoundService.instance.playSuccess();
          final matchedBill = (billRows.first['bill_number'] as String?) ?? cleanBillCode;
          await QuickReturnExchangeDialog.show(context, initialBillNumber: matchedBill);
          return;
        }
      }
      PosSoundService.instance.playError();
      _showBarcodeSnack(
        result.message,
        isError: true,
        actionLabel: '+ Register Product',
        onAction: () => _openAddProduct(initialBarcode: result.barcode),
      );
    } else if (result.product != null &&
        !result.message.toLowerCase().contains('expired') &&
        mounted) {
      final prod = result.product!;
      final liveSettings = ref.read(settingsProvider);
      final currentEmp = ref.read(currentEmployeeProvider).value;
      final allowOversell = liveSettings.allowNegativeStock ||
          (currentEmp != null &&
              currentEmp.role != EmployeeRole.owner &&
              currentEmp.rawPermissions.canSellOutOfStock);
      if (allowOversell) {
        ref.read(cartProvider.notifier).addProduct(
              prod,
              quantity: effectiveQty,
              customPrice: _activeWholesaleOverride(prod),
            );
        PosSoundService.instance.playSuccess();
        return;
      }
      // Product exists in DB, but stock is 0: explain clearly & let owner choose
      PosSoundService.instance.playError();
      final canEnable = currentEmp == null || currentEmp.role == EmployeeRole.owner;
      final action = await OutOfStockPromptDialog.show(
        context,
        productName: prod.name,
        currentStock: prod.calculatedStock,
        requestedQty: effectiveQty,
        unit: prod.unit,
        isSi: liveSettings.languageCode == 'si',
        canEnableSetting: canEnable,
        showRestockOption: true,
      );
      if (!mounted) return;
      if (action == OutOfStockPromptAction.enableAndProceed) {
        await ref.read(settingsProvider.notifier).setAllowNegativeStock(true);
        ref.read(cartProvider.notifier).addProduct(
              prod,
              quantity: effectiveQty,
              customPrice: _activeWholesaleOverride(prod),
            );
        PosSoundService.instance.playSuccess();
      } else if (action == OutOfStockPromptAction.allowOnce) {
        ref.read(cartProvider.notifier).addProduct(
              prod,
              quantity: effectiveQty,
              customPrice: _activeWholesaleOverride(prod),
            );
        PosSoundService.instance.playSuccess();
      } else if (action == OutOfStockPromptAction.restock) {
        await _showQuickRestockAndBillDialog(
          prod,
          requestedQty: effectiveQty,
        );
      }
    } else {
      PosSoundService.instance.playError();
      _showBarcodeSnack(result.message, isError: true);
    }
  }

  Future<void> _showQuickRestockAndBillDialog(
    Product product, {
    double requestedQty = 1.0,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final qtyCtrl = TextEditingController(
      text: requestedQty > 1 ? requestedQty.toInt().toString() : '10',
    );
    bool saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> submit() async {
            final addedQty = double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
            if (addedQty <= 0 || product.id == null) return;
            setDialogState(() => saving = true);
            try {
              if (product.trackBatches) {
                final batch = ProductBatch(
                  branchId: product.branchId,
                  productId: product.id!,
                  batchNumber: ProductBatch.generateBatchNumber('BAT', DateTime.now()),
                  barcode: product.baseBarcode ?? '${product.id}',
                  stock: addedQty,
                  initialStock: addedQty,
                  purchaseDate: DateTime.now(),
                  purchasePrice: product.costPrice ?? 0.0,
                  sellingPrice: product.price,
                  notes: 'Quick restock from POS scan',
                );
                await DatabaseService.instance.addProductBatch(batch);
                await DatabaseService.instance.adjustStock(
                  productId: product.id!,
                  branchId: product.branchId,
                  quantityChange: addedQty,
                  notes: 'Quick restock from POS scan',
                );
              } else {
                await ref.read(productActionsProvider).adjustStock(
                      productId: product.id!,
                      quantityChange: addedQty,
                      notes: 'Quick restock from POS scan',
                    );
              }

              ref.invalidate(productsProvider);
              ref.invalidate(lowStockProductsProvider);

              final refreshed = await DatabaseService.instance.getProductById(product.id!) ??
                  product.copyWith(stock: product.stock + addedQty);

              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                if (refreshed.trackBatches) {
                  await _onProductSelected(refreshed, isDark);
                } else {
                  ref.read(cartProvider.notifier).addProduct(
                        refreshed,
                        quantity: requestedQty,
                        customPrice: _activeWholesaleOverride(refreshed),
                      );
                  PosSoundService.instance.playSuccess();
                  _showBarcodeSnack(
                    isSi
                        ? '✓ ${refreshed.sinhalaOrName} (+${Formatters.quantity(addedQty)}) තොගයට දමා බිලට ගත්තා'
                        : '✓ Restocked ${refreshed.sinhalaOrName} (+${Formatters.quantity(addedQty)}) & added to bill',
                  );
                }
              }
            } catch (e) {
              setDialogState(() => saving = false);
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text('Error: $e'), backgroundColor: AppTheme.errorRed),
                );
              }
            }
          }

          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.inventory_rounded, color: Color(0xFFF59E0B), size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isSi ? 'තොගය 0යි — දැන් Stock දාලා බිලට ගන්නද?' : 'Stock is 0 — Quick Restock & Bill',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${product.sinhalaOrName} (${Formatters.currency(product.price)})',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: qtyCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onSubmitted: (_) => saving ? null : submit(),
                    decoration: InputDecoration(
                      labelText: isSi
                          ? 'දැන් එකතු කරන තොග ගණන (${product.unit})'
                          : 'Quantity to Add (${product.unit})',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: Text(isSi ? 'අවලංගු' : 'Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: saving ? null : submit,
                icon: saving
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.add_shopping_cart_rounded, size: 17),
                label: Text(
                  isSi ? 'Stock දාලා බිලට ගන්න (Enter)' : 'Restock & Add (Enter)',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          );
        },
      ),
    );
    // Defer disposal until after the dialog pop transition completes.
    Future.delayed(const Duration(milliseconds: 450), () {
      qtyCtrl.dispose();
    });
  }

  Future<void> _openScanMultiplierDialog() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final customCtrl = TextEditingController(
      text: _scanMultiplier > 1 ? _scanMultiplier.toInt().toString() : '',
    );
    final selected = await showDialog<double>(
      context: context,
      builder: (ctx) {
        final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
        return AlertDialog(
          backgroundColor: bg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.close_fullscreen_rounded, color: Colors.amber, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi ? 'බාර්කෝඩ් Scan ගුණකය (Qty)' : 'Scan Quantity Multiplier',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSi
                      ? 'ඊළඟ බාර්කෝඩ් scan එකේදී එකතු විය යුතු ගණන තෝරන්න (හෝ Search එකේ 5* ලෙස ටයිප් කරන්න):'
                      : 'Select multiplier for your next barcode scan (or type e.g. 5* in the search box):',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [1, 2, 3, 5, 6, 10, 12, 20].map((m) {
                    final active = _scanMultiplier.toInt() == m;
                    return ChoiceChip(
                      label: Text('×$m'),
                      selected: active,
                      selectedColor: Colors.amber.withValues(alpha: 0.25),
                      onSelected: (_) => Navigator.pop(ctx, m.toDouble()),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: customCtrl,
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  style: TextStyle(color: textColor),
                  decoration: InputDecoration(
                    labelText: isSi ? 'වෙනත් ගණනක් (උදා: 15)' : 'Custom Multiplier (e.g. 15)',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                  onSubmitted: (v) {
                    final n = double.tryParse(v.trim());
                    if (n != null && n >= 1 && n <= 9999) {
                      Navigator.pop(ctx, n);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 1.0),
              child: Text(isSi ? 'මුල් ගණන (×1)' : 'Reset (×1)'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                final n = double.tryParse(customCtrl.text.trim());
                Navigator.pop(ctx, (n != null && n >= 1 && n <= 9999) ? n : _scanMultiplier);
              },
              child: Text(isSi ? 'යොදන්න (Apply)' : 'Apply'),
            ),
          ],
        );
      },
    );
    // Defer disposal until after the dialog pop transition completes.
    Future.delayed(const Duration(milliseconds: 450), () {
      customCtrl.dispose();
    });
    if (selected != null && mounted) {
      setState(() => _scanMultiplier = selected);
    }
  }

  void _resumeHeldBill(HeldBill bill) {
    final activeCart = ref.read(cartProvider);
    if (activeCart.isNotEmpty) {
      ref.read(heldBillsProvider.notifier).holdBill(
            items: activeCart,
            customer: ref.read(selectedCustomerProvider),
          );
    }
    final resumed = ref.read(heldBillsProvider.notifier).takeBill(bill.id);
    if (resumed != null) {
      ref.read(cartProvider.notifier).state = List<CartItem>.from(resumed.items);
      ref.read(selectedCustomerProvider.notifier).state = resumed.customer;
    }
  }

  Future<void> _confirmDeleteHeldBill(HeldBill bill) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          l10n.isSi ? 'තැබූ බිල ඉවත් කරන්නද?' : 'Delete Minimized Bill?',
          style: GoogleFonts.notoSansSinhala(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
        ),
        content: Text(
          l10n.isSi
              ? '"${bill.label}" (${bill.itemCount} items • ${Formatters.currency(bill.total)}) ඇත්තටම ඉවත් කරන්නද?'
              : 'Remove "${bill.label}" (${bill.itemCount} items • ${Formatters.currency(bill.total)})?',
          style: GoogleFonts.notoSansSinhala(
            fontSize: 13,
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.isSi ? 'ඔව්, ඉවත් කරන්න' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      ref.read(heldBillsProvider.notifier).removeBill(bill.id);
    }
  }

  void _holdCurrentBill() {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) return;
    final customer = ref.read(selectedCustomerProvider);
    ref.read(heldBillsProvider.notifier).holdBill(
          items: cart,
          customer: customer,
        );
    ref.read(cartProvider.notifier).clear();
    ref.read(selectedCustomerProvider.notifier).state = null;
  }

  Future<void> _showHeldBillsDialog() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (context, dialogRef, _) {
          final heldBills = dialogRef.watch(heldBillsProvider);
          final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
          final cardBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
          final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
          final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);

          return AlertDialog(
            backgroundColor: bg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.pause_circle_filled_rounded, color: Colors.amber, size: 22),
                const SizedBox(width: 8),
                Text(
                  l10n.isSi ? 'තාවකාලිකව තැබූ බිල්පත්' : 'Held / Parked Bills',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: textPrimary,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: heldBills.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          l10n.isSi ? 'තාවකාලිකව තැබූ බිල්පත් නැත.' : 'No held bills.',
                          style: TextStyle(color: textSecondary),
                        ),
                      ),
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: heldBills.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final bill = heldBills[idx];
                          final timeStr =
                              '${bill.parkedAt.hour.toString().padLeft(2, '0')}:${bill.parkedAt.minute.toString().padLeft(2, '0')}';
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        bill.label,
                                        style: GoogleFonts.notoSansSinhala(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${bill.itemCount} items • ${Formatters.currency(bill.total)} • $timeStr',
                                        style: TextStyle(fontSize: 12, color: textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 18, color: Colors.redAccent),
                                  onPressed: () {
                                    dialogRef.read(heldBillsProvider.notifier).removeBill(bill.id);
                                  },
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryGreen,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: () {
                                    // If current cart is non-empty, park it first so nothing is lost
                                    final activeCart = dialogRef.read(cartProvider);
                                    if (activeCart.isNotEmpty) {
                                      dialogRef.read(heldBillsProvider.notifier).holdBill(
                                            items: activeCart,
                                            customer: dialogRef.read(selectedCustomerProvider),
                                          );
                                    }
                                    final resumed =
                                        dialogRef.read(heldBillsProvider.notifier).takeBill(bill.id);
                                    if (resumed != null) {
                                      dialogRef.read(cartProvider.notifier).state =
                                          List<CartItem>.from(resumed.items);
                                      dialogRef.read(selectedCustomerProvider.notifier).state =
                                          resumed.customer;
                                    }
                                    Navigator.pop(ctx);
                                  },
                                  child: Text(l10n.isSi ? 'ගන්න' : 'Resume'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.cancel),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _reprintLastBill() async {
    final l10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    try {
      final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
      final sales = await DatabaseService.instance.getAllSales(
        branchId,
        limit: 1,
        includeItems: true,
      );
      if (sales.isEmpty) {
        _showBarcodeSnack(
          l10n.isSi ? 'නැවත print කිරීමට බිල්පතක් නැත' : 'No recent bill found to reprint',
          isError: true,
        );
        return;
      }
      final latestSale = sales.first;
      final items = latestSale.items.isNotEmpty
          ? latestSale.items
          : (latestSale.id != null
              ? await DatabaseService.instance.getSaleItems(latestSale.id!)
              : <SaleItem>[]);
      final settings = ref.read(settingsProvider);

      await PrintingService.instance.printReceiptUnified(
        latestSale,
        items,
        settings,
      );
      _showBarcodeSnack(
        l10n.isSi
            ? '🖨️ අවසාන බිල (#${latestSale.billNumber}) නැවත print කරන ලදී'
            : '🖨️ Reprinted last bill #${latestSale.billNumber}',
      );
    } catch (e) {
      _showBarcodeSnack('Reprint failed: $e', isError: true);
    }
  }

  Future<void> _openQuickPinPicker(List<Product> allProducts) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String q = '';
        return Consumer(
          builder: (context, dialogRef, _) {
            final pinnedIds = dialogRef.watch(pinnedProductsProvider);
            final highlights = dialogRef.watch(pinnedHighlightsProvider);
            return StatefulBuilder(
              builder: (context, setModalState) {
                final filtered = q.isEmpty
                    ? allProducts.take(50).toList()
                    : SinhalaSearchService.filterAndRank(allProducts, q).take(50).toList();
                return AlertDialog(
                  backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  title: Row(
                    children: [
                      const Icon(Icons.push_pin_rounded, color: AppTheme.primaryGreen, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        l10n.isSi ? 'ඉක්මන් බඩු Pin කරන්න' : 'Pin Fast-Moving Items',
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  content: SizedBox(
                    width: 440,
                    height: 400,
                    child: Column(
                      children: [
                        SinhalaInputField(
                          initialSinhalaMode: l10n.isSi,
                          onChanged: (v) => setModalState(() => q = v.trim()),
                          decoration: InputDecoration(
                            hintText: l10n.isSi
                                ? 'බඩුවේ නම හෝ barcode සොයන්න...'
                                : 'Search product name or barcode...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final p = filtered[i];
                              final isPinned = p.id != null && pinnedIds.contains(p.id!);
                              final highlightHex =
                                  p.id != null ? highlights[p.id!] : null;
                              return ListTile(
                                dense: true,
                                title: Text(
                                  p.sinhalaOrName,
                                  style: GoogleFonts.notoSansSinhala(
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  Formatters.currency(p.price),
                                  style: const TextStyle(color: AppTheme.primaryGreen, fontSize: 12),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isPinned && p.id != null)
                                      IconButton(
                                        tooltip: l10n.isSi
                                            ? 'Highlight වර්ණය තෝරන්න'
                                            : 'Pick highlight color',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () =>
                                            _showQuickPinHighlightDialog(context, p),
                                        icon: highlightHex != null
                                            ? Container(
                                                width: 16,
                                                height: 16,
                                                decoration: BoxDecoration(
                                                  color: Color(highlightHex),
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: isDark
                                                        ? Colors.white70
                                                        : Colors.black26,
                                                  ),
                                                ),
                                              )
                                            : Icon(
                                                Icons.palette_outlined,
                                                size: 18,
                                                color: isDark
                                                    ? Colors.white54
                                                    : Colors.black45,
                                              ),
                                      ),
                                    Icon(
                                      isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                      color: isPinned ? AppTheme.primaryGreen : Colors.grey,
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  if (p.id != null) {
                                    dialogRef.read(pinnedProductsProvider.notifier).togglePin(p.id!);
                                  }
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Done'),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showQuickPinHighlightMenu(
    BuildContext context,
    Offset globalPos,
    Product p,
  ) async {
    final pid = p.id;
    if (pid == null) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final currentHex = ref.read(pinnedHighlightsProvider)[pid];
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final pos = RelativeRect.fromRect(
      Rect.fromLTWH(globalPos.dx, globalPos.dy, 1, 1),
      Offset.zero & overlay.size,
    );

    final action = await showMenu<String>(
      context: context,
      position: pos,
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 30,
          child: Text(
            p.sinhalaOrName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.notoSansSinhala(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white70 : const Color(0xFF334155),
            ),
          ),
        ),
        PopupMenuItem<String>(
          enabled: false,
          height: 46,
          child: Builder(
            builder: (menuCtx) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final hex in kQuickPinHighlightPalette)
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: InkWell(
                      onTap: () {
                        ref
                            .read(pinnedHighlightsProvider.notifier)
                            .setHighlight(pid, hex);
                        Navigator.pop(menuCtx);
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Color(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: currentHex == hex
                                ? Colors.white
                                : Colors.black26,
                            width: currentHex == hex ? 2.4 : 1.0,
                          ),
                          boxShadow: currentHex == hex
                              ? [
                                  BoxShadow(
                                    color: Color(hex).withValues(alpha: 0.65),
                                    blurRadius: 6,
                                  ),
                                ]
                              : null,
                        ),
                        child: currentHex == hex
                            ? const Icon(Icons.check, size: 13, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (currentHex != null)
          PopupMenuItem<String>(
            value: 'clear',
            height: 36,
            child: Row(
              children: [
                const Icon(Icons.format_color_reset_rounded, size: 16),
                const SizedBox(width: 8),
                Text(
                  isSi ? 'Highlight ඉවත් කරන්න' : 'Remove Highlight',
                  style: GoogleFonts.notoSansSinhala(fontSize: 12.5),
                ),
              ],
            ),
          ),
        PopupMenuItem<String>(
          value: 'unpin',
          height: 36,
          child: Row(
            children: [
              const Icon(Icons.push_pin_outlined, size: 16, color: Colors.redAccent),
              const SizedBox(width: 8),
              Text(
                isSi ? 'Pin එකෙන් ඉවත් කරන්න' : 'Unpin Item',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 12.5,
                  color: Colors.redAccent,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (action == 'clear') {
      await ref.read(pinnedHighlightsProvider.notifier).setHighlight(pid, null);
    } else if (action == 'unpin') {
      await ref.read(pinnedProductsProvider.notifier).togglePin(pid);
    }
  }

  Future<void> _showQuickPinHighlightDialog(
    BuildContext context,
    Product p,
  ) async {
    final pid = p.id;
    if (pid == null) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final currentHex = ref.read(pinnedHighlightsProvider)[pid];

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.palette_rounded, color: Color(0xFFF59E0B), size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isSi ? 'Highlight වර්ණය තෝරන්න' : 'Highlight Pinned Item',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              p.sinhalaOrName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final hex in kQuickPinHighlightPalette)
                  InkWell(
                    onTap: () {
                      ref
                          .read(pinnedHighlightsProvider.notifier)
                          .setHighlight(pid, hex);
                      Navigator.pop(ctx);
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Color(hex),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: currentHex == hex
                              ? Colors.white
                              : Colors.black26,
                          width: currentHex == hex ? 3.0 : 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Color(hex).withValues(alpha: 0.4),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      child: currentHex == hex
                          ? const Icon(Icons.check, size: 18, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          if (currentHex != null)
            TextButton.icon(
              onPressed: () {
                ref
                    .read(pinnedHighlightsProvider.notifier)
                    .setHighlight(pid, null);
                Navigator.pop(ctx);
              },
              icon: const Icon(Icons.format_color_reset_rounded, size: 16),
              label: Text(isSi ? 'Highlight ඉවත් කරන්න' : 'Clear'),
            ),
          TextButton(
            onPressed: () {
              ref.read(pinnedProductsProvider.notifier).togglePin(pid);
              Navigator.pop(ctx);
            },
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: Text(isSi ? 'Unpin' : 'Unpin'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(isSi ? 'වසන්න' : 'Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCustomerDisplayDialog() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.read(settingsProvider).languageCode);
    final url = await CustomerDisplayServer.instance.start();

    // Push immediate current cart snapshot so connected screen shows live state right away
    final settings = ref.read(settingsProvider);
    final cart = ref.read(cartProvider);
    final taxBreakdown = ref.read(cartTaxBreakdownProvider);
    CustomerDisplayServer.instance.updateSnapshot(
      shopName: settings.shopName,
      currency: 'Rs.',
      items: _mapCartItemsForCustomerDisplay(cart),
      subtotal: taxBreakdown.grossSubtotal,
      itemDiscount: taxBreakdown.itemDiscountTotal,
      billDiscount: taxBreakdown.billDiscount,
      savings: taxBreakdown.totalDiscount,
      total: taxBreakdown.grandTotal,
    );

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            const Icon(Icons.monitor_rounded, color: AppTheme.primaryGreen, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.isSi ? 'Customer Display (2වෙනි තිරය / Tablet)' : 'Live Customer Display',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.isSi
                    ? '2වෙනි monitor එකක browser එකෙන් හෝ එකම Wi-Fi එකේ ඇති tablet/phone එකකින් මෙම QR code එක scan කර customer තිරය live බලන්න:'
                    : 'Open on a 2nd monitor browser or scan with a counter tablet/phone on the same Wi-Fi:',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 12.5,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: QrImageView(
                  data: url,
                  version: QrVersions.auto,
                  size: 160,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                url,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryGreen,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await CustomerDisplayServer.instance.stop();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Stop Server', style: TextStyle(color: Colors.redAccent)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: Text(l10n.isSi ? '2වෙනි තිරයේ Open කරන්න' : 'Open in Browser'),
            onPressed: () {
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
    );
  }

  void _showScannerTestModal(BuildContext context, bool isDark) {
    showDialog(
      context: context,
      builder: (ctx) {
        final testController = TextEditingController();
        String lastDecoded = '';
        DateTime? scanStartTime;
        int? scanLatencyMs;

        return StatefulBuilder(
          builder: (context, setModalState) {
            final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
            final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
            final subColor = isDark ? Colors.white60 : const Color(0xFF64748B);

            return Dialog(
              backgroundColor: dialogBg,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 480,
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF10B981), size: 24),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'USB Barcode Scanner',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: textColor,
                              ),
                            ),
                            Text(
                              'Windows & macOS Plug-and-Play (HID Keyboard Mode)',
                              style: GoogleFonts.inter(fontSize: 11, color: subColor),
                            ),
                          ],
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                              const SizedBox(width: 6),
                              Text(
                                'Hardware Status: Ready for Scanning',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF10B981),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Any wired USB or wireless 2.4GHz handheld barcode scanner works automatically on Windows and macOS. Simply point and scan products.',
                            style: GoogleFonts.inter(fontSize: 11.5, color: subColor, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Live Barcode Test Box:',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: testController,
                      autofocus: true,
                      style: GoogleFonts.sourceCodePro(color: textColor, fontSize: 14, fontWeight: FontWeight.w600),
                      onChanged: (val) {
                        scanStartTime ??= DateTime.now();
                      },
                      onSubmitted: (val) {
                        if (val.trim().isNotEmpty) {
                          final duration = scanStartTime != null
                              ? DateTime.now().difference(scanStartTime!).inMilliseconds
                              : 0;
                          setModalState(() {
                            lastDecoded = val.trim();
                            scanLatencyMs = duration;
                            testController.clear();
                            scanStartTime = null;
                          });
                        }
                      },
                      decoration: InputDecoration(
                        hintText: 'Scan any barcode with your wired reader...',
                        hintStyle: GoogleFonts.inter(fontSize: 12, color: subColor),
                        prefixIcon: const Icon(Icons.barcode_reader, size: 20, color: Color(0xFF10B981)),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                        ),
                      ),
                    ),
                    if (lastDecoded.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.task_alt_rounded, color: Color(0xFF10B981), size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Decoded: $lastDecoded (${scanLatencyMs ?? 0}ms)',
                                style: GoogleFonts.sourceCodePro(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF10B981),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        child: Text(
                          'Done',
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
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
  }

  Timer? _snackAutoDismissTimer;

  void _showBarcodeSnack(
    String msg, {
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    _snackAutoDismissTimer?.cancel();
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    final dismissAfter = Duration(milliseconds: isError ? 4000 : 2200);
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Expanded(
              child: Text(
                msg,
                style: GoogleFonts.notoSansSinhala(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 10),
              InkWell(
                onTap: () {
                  _snackAutoDismissTimer?.cancel();
                  messenger.hideCurrentSnackBar();
                  onAction();
                },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    actionLabel,
                    style: GoogleFonts.inter(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        backgroundColor: isError ? Colors.red.shade700 : AppTheme.primaryGreen,
        duration: dismissAfter,
        behavior: SnackBarBehavior.floating,
        width: 520,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    // Guarantee auto-dismiss on Windows/Desktop regardless of Flutter's SnackBar persist policy
    _snackAutoDismissTimer = Timer(dismissAfter, () {
      if (mounted) {
        controller.close();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentEmployee = ref.watch(currentEmployeeProvider).valueOrNull;
    final isOwner = currentEmployee?.isAdmin ?? false;
    final settings = ref.watch(settingsProvider);
    final isDark = settings.isDarkMode;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
      body: Column(
        children: [
          _buildTopBar(currentEmployee, isOwner, isDark),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cashierWidth = (_showCashierPanel && isOwner) ? 320.0 : 0.0;
                final maxAllowedCart =
                    (constraints.maxWidth - cashierWidth - 420.0).clamp(280.0, 720.0);
                final effectiveCartWidth = _cartPanelWidth.clamp(280.0, maxAllowedCart);

                return Row(
                  children: [
                    Expanded(child: _buildProductPanel(isDark)),
                    // Draggable Split-Pane Divider between Product Catalog & Cart
                    Tooltip(
                      message: PosL10n.of(settings.languageCode).isSi
                          ? 'ඇදලා ප්‍රමාණය වෙනස් කරන්න (Double-click = Reset)'
                          : 'Drag to resize panels (Double-click to reset)',
                      waitDuration: const Duration(milliseconds: 500),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragStart: (_) =>
                              setState(() => _isDraggingSplitter = true),
                          onHorizontalDragUpdate: (details) {
                            setState(() {
                              _cartPanelWidth =
                                  (_cartPanelWidth - details.delta.dx)
                                      .clamp(280.0, maxAllowedCart);
                            });
                          },
                          onHorizontalDragEnd: (_) async {
                            setState(() => _isDraggingSplitter = false);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setDouble(
                                'desktop_pos_cart_width', _cartPanelWidth);
                          },
                          onDoubleTap: () async {
                            setState(() => _cartPanelWidth = 340.0);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setDouble(
                                'desktop_pos_cart_width', 340.0);
                          },
                          child: Container(
                            width: 8,
                            color: _isDraggingSplitter
                                ? const Color(0xFF10B981).withValues(alpha: 0.18)
                                : Colors.transparent,
                            child: Center(
                              child: Container(
                                width: _isDraggingSplitter ? 3 : 2,
                                height: _isDraggingSplitter ? 64 : 40,
                                decoration: BoxDecoration(
                                  color: _isDraggingSplitter
                                      ? const Color(0xFF10B981)
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.14)
                                          : const Color(0xFFCBD5E1)),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: effectiveCartWidth,
                      child: Consumer(
                        builder: (context, cartRef, _) =>
                            _buildCartPanel(isDark, cartRef),
                      ),
                    ),
                    if (_showCashierPanel && isOwner)
                      SizedBox(width: 320, child: _buildCashierPanel(isDark)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ─── Top Bar ───────────────────────────────────────────────────────────────

  Widget _buildTopBar(Employee? employee, bool isOwner, bool isDark) {
    final perms = employee?.rawPermissions;
    final canViewReports = isOwner || (perms?.canViewReports ?? false) || Platform.isWindows;
    final canManageStock = isOwner || (perms?.canManageInventory ?? false) || Platform.isWindows;
    final canManageEmployees = isOwner || (perms?.canManageEmployees ?? false);
    final canDeleteBill = isOwner || (perms?.canDeleteBill ?? false);
    final modules = ref.watch(businessModulesProvider);
    final settings = ref.watch(settingsProvider);
    final l10n = PosL10n.of(settings.languageCode);
    final shopName = settings.shopName.trim().isNotEmpty ? settings.shopName.trim() : 'QuickBill Store';

    final topBarBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: topBarBg,
        border: Border(bottom: BorderSide(color: borderColor, width: 1.2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          // Sidebar Toggle Button on Desktop
          Tooltip(
            message: ref.watch(desktopSidebarCollapsedProvider)
                ? '${l10n.expandSidebar} (Ctrl+[)'
                : '${l10n.collapseSidebar} (Ctrl+[)',
            child: IconButton(
              icon: Icon(
                ref.watch(desktopSidebarCollapsedProvider)
                    ? Icons.menu_rounded
                    : Icons.menu_open_rounded,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                size: 22,
              ),
              splashRadius: 20,
              onPressed: () {
                final current = ref.read(desktopSidebarCollapsedProvider);
                ref.read(desktopSidebarCollapsedProvider.notifier).state = !current;
                SharedPreferences.getInstance().then((p) => p.setBool('desktop_sidebar_collapsed', !current));
              },
            ),
          ),
          const SizedBox(width: 4),

          // Store Branding & Logo Container with Shop Name
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StoreLogoWidget(
                logoUrl: settings.shopLogoUrl,
                size: 36,
                borderRadius: 8,
              ),
              const SizedBox(width: 12),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        shopName,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: titleColor,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFF10B981).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFF10B981),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              l10n.posActive,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF10B981),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.quickBillPos,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                        ),
                      ),
                      Text(
                        ' • ',
                        style: TextStyle(fontSize: 10, color: isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
                      ),
                      InkWell(
                        onTap: () => _showScannerTestModal(context, isDark),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                l10n.scannerReady,
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF10B981),
                                ),
                              ),
                              const SizedBox(width: 3),
                              Icon(Icons.info_outline_rounded, size: 12, color: const Color(0xFF10B981).withValues(alpha: 0.8)),
                            ],
                          ),
                        ),
                      ),
                      Text(
                        ' • ',
                        style: TextStyle(fontSize: 10, color: isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
                      ),
                      ValueListenableBuilder<TerminalAuthState>(
                        valueListenable: DesktopAuthService.instance.authStateNotifier,
                        builder: (context, _, __) {
                          final connected = DesktopAuthService.instance.isConnected;
                          final pillColor = connected ? const Color(0xFF10B981) : Colors.orange;
                          return InkWell(
                            onTap: () => FirebaseCloudConnectDialog.show(context),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: pillColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: pillColor.withValues(alpha: 0.40)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    connected ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                                    size: 12,
                                    color: pillColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    connected
                                        ? (l10n.isSi ? 'Cloud Sync' : 'Cloud Sync')
                                        : (l10n.isSi ? 'Cloud Connect කරන්න' : 'Connect Cloud'),
                                    style: GoogleFonts.notoSansSinhala(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: pillColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(width: 14),
          Container(
            height: 28,
            width: 1,
            color: borderColor,
          ),
          const SizedBox(width: 10),

          // Clean, full-size right-aligned counter actions (scrolls smoothly on narrow windows instead of shrinking tiny!)
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TopBarButton(
                      icon: Icons.point_of_sale_rounded,
                      label: l10n.openDrawer,
                      isDark: isDark,
                      onTap: () => _ejectCashDrawer(isManual: true),
                    ),
                    const SizedBox(width: 6),
                    _TopBarButton(
                      icon: Icons.print_rounded,
                      label: l10n.isSi ? 'අවසන් බිල' : 'Reprint Last',
                      isDark: isDark,
                      onTap: _reprintLastBill,
                    ),
                    Consumer(
                      builder: (context, ref, _) {
                        final held = ref.watch(heldBillsProvider);
                        if (held.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: _TopBarButton(
                            icon: Icons.pause_circle_filled_rounded,
                            label: l10n.isSi
                                ? 'නැවැත්වූ (${held.length})'
                                : 'Held (${held.length})',
                            isDark: isDark,
                            accentColor: Colors.amber,
                            isActive: true,
                            onTap: _showHeldBillsDialog,
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                    // Consolidated Counter Tools dropdown to keep the Top Nav Bar clean & uncluttered
                    PopupMenuButton<String>(
                      tooltip: l10n.isSi ? 'කවුන්ටර් මෙවලම්' : 'Counter Tools',
                      offset: const Offset(0, 42),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      onSelected: (val) {
                        switch (val) {
                          case 'cash_in_out':
                            CashInOutDialog.show(context);
                            break;
                          case 'missing_items':
                            MissingItemsDialog.show(context);
                            break;
                          case 'return':
                            QuickReturnExchangeDialog.show(context);
                            break;
                          case 'z_report':
                            ShiftCloseZReportDialog.show(context);
                            break;
                          case 'display':
                            _showCustomerDisplayDialog();
                            break;
                          case 'add_stock':
                            _openAddStockPicker();
                            break;
                          case 'quick_item':
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Colors.transparent,
                              builder: (_) => const QuickItemSheet(),
                            );
                            break;
                          case 'shortcuts':
                            KeyboardShortcutsDialog.show(context);
                            break;
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'cash_in_out',
                          child: Row(
                            children: [
                              const Icon(Icons.swap_vert_rounded, size: 18, color: AppTheme.primaryGreen),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? 'ලාච්චු මුදල් (Cash In/Out)' : 'Cash In / Cash Out'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'missing_items',
                          child: Row(
                            children: [
                              const Icon(Icons.playlist_add_check_rounded, size: 18, color: Color(0xFFF59E0B)),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? 'නැතිව විකුණපු භාණ්ඩ (F4 Log)' : 'Unlisted Sold Items (F4 Log)'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'return',
                          child: Row(
                            children: [
                              const Icon(Icons.assignment_return_rounded, size: 18, color: Colors.teal),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? 'ආපසු ගැනීම / Return (F8)' : 'Quick Return (F8)'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'z_report',
                          child: Row(
                            children: [
                              const Icon(Icons.summarize_rounded, size: 18, color: Colors.amber),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? 'Z-Report / දවස අවසානය' : 'Day Close Z-Report'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'display',
                          child: Row(
                            children: [
                              const Icon(Icons.monitor_rounded, size: 18, color: AppTheme.primaryBlue),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? '2වෙනි තිරය (Customer Display)' : 'Customer Display (2nd Screen)'),
                            ],
                          ),
                        ),
                        const PopupMenuDivider(),
                        if (canManageStock)
                          PopupMenuItem(
                            value: 'add_stock',
                            child: Row(
                              children: [
                                const Icon(Icons.add_box_rounded, size: 18, color: Colors.orangeAccent),
                                const SizedBox(width: 10),
                                Text(l10n.addStockF5),
                              ],
                            ),
                          ),
                        PopupMenuItem(
                          value: 'quick_item',
                          child: Row(
                            children: [
                              const Icon(Icons.add_circle_outline_rounded, size: 18, color: Colors.cyan),
                              const SizedBox(width: 10),
                              Text(l10n.quickItem),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'shortcuts',
                          child: Row(
                            children: [
                              const Icon(Icons.keyboard_rounded, size: 18, color: Colors.purpleAccent),
                              const SizedBox(width: 10),
                              Text(l10n.isSi ? 'Keyboard Shortcuts (?)' : 'Keyboard Shortcuts'),
                            ],
                          ),
                        ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.handyman_rounded,
                              size: 16,
                              color: isDark ? Colors.white70 : const Color(0xFF334155),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              l10n.isSi ? 'මෙවලම්' : 'Tools',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 18,
                              color: isDark ? Colors.white60 : const Color(0xFF475569),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),

                    _MoreMenuButton(
                      employee: employee,
                      isOwner: isOwner,
                      canViewReports: canViewReports,
                      canManageStock: canManageStock,
                      canManageEmployees: canManageEmployees,
                      canDeleteBill: canDeleteBill,
                      modules: modules,
                      isDark: isDark,
                    ),

                    const SizedBox(width: 10),
                    Container(height: 24, width: 1, color: borderColor),
                    const SizedBox(width: 10),

                    if (employee != null) ...[
                      Tooltip(
                        message: l10n.switchUser,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const DesktopSwitchAccountScreen(),
                                ),
                              );
                            },
                            child: Container(
                              constraints: const BoxConstraints(maxWidth: 140),
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                              decoration: BoxDecoration(
                                color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isOwner ? Icons.shield_rounded : Icons.person_rounded,
                                    color: isOwner ? Colors.amber : AppTheme.primaryGreen,
                                    size: 15,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      employee.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],

                    _TopBarIconButton(
                      icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                      tooltip: isDark ? l10n.lightMode : l10n.darkMode,
                      isDark: isDark,
                      onTap: () => ref.read(settingsProvider.notifier).updateDarkMode(!isDark),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Product Panel ─────────────────────────────────────────────────────────

  Widget _buildProductPanel(bool isDark) {
    final productsAsync = ref.watch(productsProvider);
    final settings = ref.watch(settingsProvider);
    final l10n = PosL10n.of(settings.languageCode);
    final panelBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final inputBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final inputBorder = isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final hintColor = isDark ? Colors.white38 : const Color(0xFF94A3B8);

    final seasonOverride = ref.watch(seasonalThemeOverrideProvider);
    final seasonalTheme = SeasonalThemeService.resolve(override: seasonOverride);
    final activeAccent = seasonalTheme.isActive ? seasonalTheme.primaryAccent : const Color(0xFF10B981);

    return Container(
      color: panelBg,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 920;
                final isUltraCompact = constraints.maxWidth < 740;
                final isStackedBar = constraints.maxWidth < 780;

                final searchField = Container(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: SinglishTextField(
                          controller: _searchController,
                          inputFormatters: [_searchSinhalaFormatter],
                          focusNode: _searchFocusNode,
                          showSuggestionBanner: false,
                          showConvertBadge: false,
                          autofocus: true,
                          textInputAction: TextInputAction.go,
                          onSubmitted: (v) => _handleBarcodeScan(v),
                          onChanged: (v) {
                            final trimmed = v.trim();
                            _searchDebounce?.cancel();
                            if (trimmed.isEmpty) {
                              if (_searchQuery.isNotEmpty) {
                                setState(() => _searchQuery = '');
                              }
                            } else {
                              _searchDebounce = Timer(const Duration(milliseconds: 120), () {
                                if (mounted && _searchQuery != trimmed) {
                                  setState(() => _searchQuery = trimmed);
                                }
                              });
                            }
                          },
                          onConverted: () {
                            _searchDebounce?.cancel();
                            final trimmed = _searchController.text.trim();
                            if (_searchQuery != trimmed) {
                              setState(() => _searchQuery = trimmed);
                            }
                          },
                          style: GoogleFonts.notoSansSinhala(color: textColor, fontSize: 13.5),
                          decoration: InputDecoration(
                            hintText: l10n.searchHint,
                            hintStyle: GoogleFonts.notoSansSinhala(color: hintColor, fontSize: 13),
                            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF10B981), size: 20),
                            suffixIcon: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: l10n.scanMultiplierTooltip,
                                  child: InkWell(
                                    onTap: _openScanMultiplierDialog,
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      margin: const EdgeInsets.only(right: 6),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _scanMultiplier > 1
                                            ? Colors.amber.withValues(alpha: 0.25)
                                            : Colors.grey.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _scanMultiplier > 1
                                              ? Colors.amber.shade700
                                              : Colors.grey.shade400,
                                        ),
                                      ),
                                      child: Text(
                                        '×${_scanMultiplier.toInt()}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: _scanMultiplier > 1
                                              ? (isDark ? Colors.amber.shade300 : Colors.amber.shade900)
                                              : (isDark ? Colors.white70 : Colors.grey.shade700),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
                                if (_searchController.text.isNotEmpty)
                                  IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 18),
                                    color: hintColor,
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                else
                                  Container(
                                    margin: const EdgeInsets.only(right: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                                    ),
                                    child: Text(
                                      'F2',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: hintColor,
                                      ),
                                    ),
                                  ),
                              ],
                              ),
                            ),
                            filled: true,
                            fillColor: inputBg,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: inputBorder),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: inputBorder),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: activeAccent, width: 1.5),
                            ),
                            contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                          ),
                        ),
                      );

                final actionControls = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () => _openAddProduct(initialName: _searchQuery.isNotEmpty ? _searchQuery : null),
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                      label: Text(
                        isUltraCompact ? '+ Product' : (isCompact ? '+ Add (F3)' : '+ Add Product (F3)'),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        elevation: 2,
                        padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 11, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: () => _openQuickCustomItem(),
                      icon: const Icon(Icons.flash_on_rounded, size: 16, color: Color(0xFFF59E0B)),
                      label: Text(
                        isUltraCompact ? '+ Custom' : (isCompact ? '+ Custom (F4)' : '+ Custom Item (F4)'),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: isDark ? const Color(0xFFF59E0B).withValues(alpha: 0.4) : const Color(0xFFF59E0B).withValues(alpha: 0.6),
                        ),
                        padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 9, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // ── Retail / Wholesale Price Mode Toggle ──
                    Tooltip(
                      message: l10n.isSi
                          ? 'සිල්ලර (Retail) සහ තොග (Wholesale) මිල මාරු කරන්න'
                          : 'Switch between Retail and Wholesale pricing',
                      child: InkWell(
                        onTap: () {
                          setState(() => _isWholesaleMode = !_isWholesaleMode);
                          _showBarcodeSnack(
                            _isWholesaleMode
                                ? (l10n.isSi
                                    ? 'තොග මිල (Wholesale Mode) සක්‍රීයයි'
                                    : 'Wholesale Price Mode ON')
                                : (l10n.isSi
                                    ? 'සිල්ලර මිල (Retail Mode) සක්‍රීයයි'
                                    : 'Retail Price Mode ON'),
                          );
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: _isWholesaleMode
                                ? const Color(0xFF7C3AED).withValues(alpha: 0.2)
                                : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _isWholesaleMode
                                  ? const Color(0xFF8B5CF6)
                                  : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isWholesaleMode ? Icons.warehouse_rounded : Icons.storefront_rounded,
                                size: 15,
                                color: _isWholesaleMode
                                    ? const Color(0xFFA78BFA)
                                    : (isDark ? Colors.white60 : const Color(0xFF475569)),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                _isWholesaleMode
                                    ? (l10n.isSi ? 'තොග' : 'Wholesale')
                                    : (l10n.isSi ? 'සිල්ලර' : 'Retail'),
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _isWholesaleMode
                                      ? (isDark ? const Color(0xFFDDD6FE) : const Color(0xFF6D28D9))
                                      : (isDark ? Colors.white70 : const Color(0xFF334155)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // ── View Options (Grid vs List, Column count) ──
                    Container(
                      height: 44,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildViewOptionButton(
                            icon: Icons.grid_view_rounded,
                            label: 'Grid',
                            showLabel: !isCompact,
                            isSelected: _viewMode == 'grid',
                            onTap: () => _setViewMode('grid'),
                            isDark: isDark,
                          ),
                          const SizedBox(width: 2),
                          _buildViewOptionButton(
                            icon: Icons.view_list_rounded,
                            label: 'List',
                            showLabel: !isCompact,
                            isSelected: _viewMode == 'list',
                            onTap: () => _setViewMode('list'),
                            isDark: isDark,
                          ),
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: 1,
                            height: 18,
                            color: isDark ? Colors.white12 : const Color(0xFFCBD5E1),
                          ),
                          PopupMenuButton<int>(
                            tooltip: 'Change Columns / Layout',
                            offset: const Offset(0, 48),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            color: isDark ? const Color(0xFF1E293B) : Colors.white,
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: isCompact ? 6 : 8, vertical: 6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.view_column_rounded,
                                    size: 15,
                                    color: isDark ? Colors.white70 : const Color(0xFF475569),
                                  ),
                                  if (!isUltraCompact) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      isCompact
                                          ? (_viewMode == 'grid' ? '$_gridColumns' : '$_listColumns')
                                          : (_viewMode == 'grid' ? '$_gridColumns Col' : '$_listColumns Col'),
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.arrow_drop_down_rounded,
                                    size: 16,
                                    color: isDark ? Colors.white54 : const Color(0xFF94A3B8),
                                  ),
                                ],
                              ),
                            ),
                            onSelected: (cols) {
                              if (_viewMode == 'grid') {
                                _setGridColumns(cols);
                              } else {
                                _setListColumns(cols);
                              }
                            },
                            itemBuilder: (_) {
                              if (_viewMode == 'grid') {
                                return [
                                  _buildColumnMenuItem(3, '3 Columns (Large Cards)', _gridColumns == 3, isDark),
                                  _buildColumnMenuItem(4, '4 Columns (Comfortable)', _gridColumns == 4, isDark),
                                  _buildColumnMenuItem(5, '5 Columns (Standard)', _gridColumns == 5, isDark),
                                  _buildColumnMenuItem(6, '6 Columns (Compact Grid)', _gridColumns == 6, isDark),
                                ];
                              } else {
                                return [
                                  _buildColumnMenuItem(1, '1 Column (Full Width List)', _listColumns == 1, isDark),
                                  _buildColumnMenuItem(2, '2 Columns (Dense Split List)', _listColumns == 2, isDark),
                                ];
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (isStackedBar) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: actionControls,
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 8),
                    Flexible(
                      fit: FlexFit.loose,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: actionControls,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            child: Builder(
              builder: (context) {
                final liveProducts = productsAsync.valueOrNull;
                if (liveProducts != null) {
                  _cachedPosProducts = liveProducts;
                }
                final products = liveProducts ?? _cachedPosProducts;
                if (products == null) {
                  if (productsAsync.hasError) {
                    return Center(
                      child: Text(
                        'Error loading products',
                        style: GoogleFonts.inter(color: Colors.red),
                      ),
                    );
                  }
                  return const Center(child: CircularProgressIndicator());
                }
                if (!identical(_posFilterSource, products)) {
                  final nd = <Product>[];
                  final inStock = <Product>[];
                  for (final p in products) {
                    if (p.deleted == true) continue;
                    nd.add(p);
                    if (p.type != 'product' || p.calculatedStock > 0) {
                      inStock.add(p);
                    }
                  }
                  _posNonDeletedCache = nd;
                  _posInStockCache = inStock;
                  _posFilterSource = products;
                  _posFilterQueryKey = '\x00__dirty__';
                }
                final nonDeleted = _posNonDeletedCache;
                final posInStock = _posInStockCache;

                // Hide 0-stock products from default POS catalog, but when searching
                // show them as disabled/dimmed cards so staff know they exist in Inventory
                // and can 1-click restock & bill them.
                if (_posFilterQueryKey != _searchQuery) {
                  if (_searchQuery.isEmpty) {
                    _posFilteredCache = posInStock;
                  } else {
                    final rawMatches =
                        SinhalaSearchService.filterAndRank(nonDeleted, _searchQuery);
                    final inStockMatches = <Product>[];
                    final outStockMatches = <Product>[];
                    for (final p in rawMatches) {
                      if (p.type != 'product' || p.calculatedStock > 0) {
                        inStockMatches.add(p);
                      } else {
                        outStockMatches.add(p);
                      }
                    }
                    _posFilteredCache = [...inStockMatches, ...outStockMatches];
                  }
                  _posFilterQueryKey = _searchQuery;
                }
                final filtered = _posFilteredCache;

                if (filtered.isEmpty) {
                  if (nonDeleted.isEmpty) {
                    return Center(
                      child: Container(
                        padding: const EdgeInsets.all(32),
                        margin: const EdgeInsets.all(24),
                        constraints: const BoxConstraints(maxWidth: 480),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: inputBorder),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.inventory_2_outlined, size: 48, color: Color(0xFF10B981)),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Your Product Catalog is Empty',
                              style: GoogleFonts.plusJakartaSans(
                                color: textColor,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Add your products to start ringing up sales at the counter, or scan any barcode with your barcode scanner.',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.plusJakartaSans(
                                color: hintColor,
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              alignment: WrapAlignment.center,
                              children: [
                                ElevatedButton.icon(
                                  onPressed: () => _openAddProduct(),
                                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                                  label: const Text('+ Add New Product (F3)'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF10B981),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => _openQuickCustomItem(),
                                  icon: const Icon(Icons.flash_on_rounded, size: 16, color: Color(0xFFF59E0B)),
                                  label: const Text('+ Quick Custom Item (F4)'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309),
                                    side: const BorderSide(color: Color(0xFFF59E0B)),
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.search_off_rounded, size: 48, color: hintColor),
                        const SizedBox(height: 10),
                        Text(
                          l10n.noProductsFound,
                          style: GoogleFonts.notoSansSinhala(color: hintColor, fontSize: 14, fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: () => _openAddProduct(initialName: _searchQuery),
                          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                          label: Text("Add '$_searchQuery' as New Product (F3)"),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                _lastFilteredTotal = filtered.length;
                final displayed = filtered.length > _visibleCatalogLimit
                    ? filtered.sublist(0, _visibleCatalogLimit)
                    : filtered;
                final hasMoreCatalog = displayed.length < filtered.length;
                final Widget loadMoreSliver = SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    child: Center(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          setState(() {
                            _visibleCatalogLimit =
                                (_visibleCatalogLimit + _catalogPageSize)
                                    .clamp(0, filtered.length);
                          });
                        },
                        icon: const Icon(Icons.expand_more_rounded, size: 18),
                        label: Text(
                          l10n.isSi
                              ? 'තව භාණ්ඩ පෙන්වන්න (${displayed.length} / ${filtered.length})'
                              : 'Load More Products (${displayed.length} / ${filtered.length})',
                        ),
                      ),
                    ),
                  ),
                );

                final Widget quickPinsSliver = SliverToBoxAdapter(
                  child: _buildQuickPinsSection(posInStock, isDark, l10n),
                );

                if (_viewMode == 'list') {
                  if (_listColumns == 2) {
                    return CustomScrollView(
                      controller: _catalogScrollCtrl,
                      slivers: [
                        if (_searchQuery.isEmpty) quickPinsSliver,
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          sliver: SliverGrid(
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 8,
                              mainAxisExtent: 72,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (_, i) => _ProductListRow(
                                product: displayed[i],
                                isDark: isDark,
                                onTap: () => _onProductSelected(displayed[i], isDark),
                              ),
                              childCount: displayed.length,
                            ),
                          ),
                        ),
                        if (hasMoreCatalog) loadMoreSliver,
                      ],
                    );
                  }

                  return CustomScrollView(
                    controller: _catalogScrollCtrl,
                    slivers: [
                      if (_searchQuery.isEmpty) quickPinsSliver,
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (_, i) => Padding(
                              key: ValueKey('pos_list_${displayed[i].id ?? i}'),
                              padding: EdgeInsets.only(bottom: i == displayed.length - 1 ? 0 : 8),
                              child: _ProductListRow(
                                product: displayed[i],
                                isDark: isDark,
                                onTap: () => _onProductSelected(displayed[i], isDark),
                              ),
                            ),
                            childCount: displayed.length,
                          ),
                        ),
                      ),
                      if (hasMoreCatalog) loadMoreSliver,
                    ],
                  );
                }

                double childAspectRatio;
                switch (_gridColumns) {
                  case 3:
                    childAspectRatio = 0.82;
                    break;
                  case 4:
                    childAspectRatio = 0.76;
                    break;
                  case 6:
                    childAspectRatio = 0.67;
                    break;
                  case 5:
                  default:
                    childAspectRatio = 0.72;
                    break;
                }

                return CustomScrollView(
                  controller: _catalogScrollCtrl,
                  slivers: [
                    if (_searchQuery.isEmpty) quickPinsSliver,
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _gridColumns,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: childAspectRatio,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => _ProductTile(
                            key: ValueKey('pos_grid_${displayed[i].id ?? i}'),
                            product: displayed[i],
                            isDark: isDark,
                            onTap: () => _onProductSelected(displayed[i], isDark),
                          ),
                          childCount: displayed.length,
                        ),
                      ),
                    ),
                    if (hasMoreCatalog) loadMoreSliver,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  double? _activeWholesaleOverride(Product product) {
    if (_isWholesaleMode && product.wholesalePrice != null && product.wholesalePrice! > 0) {
      return product.wholesalePrice;
    }
    return null;
  }

  Future<void> _saveQuickPinCategoryOrder(List<String> order) async {
    setState(() {
      _quickPinCategoryOrder = order;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('desktop_quick_pin_category_order', order);
  }

  void _handleCategoryHeaderTap(List<String> displayedOrder, String tappedCat) {
    if (_selectedSwapCategory == null) {
      setState(() => _selectedSwapCategory = tappedCat);
      return;
    }
    if (_selectedSwapCategory == tappedCat) {
      setState(() => _selectedSwapCategory = null);
      return;
    }
    final nextOrder = List<String>.from(displayedOrder);
    final idxA = nextOrder.indexOf(_selectedSwapCategory!);
    final idxB = nextOrder.indexOf(tappedCat);
    if (idxA != -1 && idxB != -1) {
      final tmp = nextOrder[idxA];
      nextOrder[idxA] = nextOrder[idxB];
      nextOrder[idxB] = tmp;
      _saveQuickPinCategoryOrder(nextOrder);
    }
    setState(() => _selectedSwapCategory = null);
  }

  void _nudgeQuickPinCategory(List<String> displayedOrder, String cat, int delta) {
    final nextOrder = List<String>.from(displayedOrder);
    final idx = nextOrder.indexOf(cat);
    final targetIdx = idx + delta;
    if (idx == -1 || targetIdx < 0 || targetIdx >= nextOrder.length) return;
    final item = nextOrder.removeAt(idx);
    nextOrder.insert(targetIdx, item);
    _saveQuickPinCategoryOrder(nextOrder);
  }

  void _reorderQuickPinCategory(
    List<String> displayedOrder,
    String draggedCat,
    String targetCat,
  ) {
    if (draggedCat == targetCat) return;
    final nextOrder = List<String>.from(displayedOrder);
    final fromIdx = nextOrder.indexOf(draggedCat);
    final toIdx = nextOrder.indexOf(targetCat);
    if (fromIdx == -1 || toIdx == -1) return;
    final moved = nextOrder.removeAt(fromIdx);
    nextOrder.insert(toIdx, moved);
    setState(() => _selectedSwapCategory = null);
    _saveQuickPinCategoryOrder(nextOrder);
  }

  /// Pinterest-style Masonry Waterfall Quick Pin Cluster Board inside the
  /// unified POS CustomScrollView. Categories pack tightly into responsive
  /// columns with zero wasted vertical gaps, with Drag & Drop + Tap-to-Swap
  /// reordering persisted across restarts.
  Widget _buildQuickPinsSection(List<Product> allProds, bool isDark, PosL10n l10n) {
    return Consumer(
      builder: (context, ref, _) {
        final pinnedIds = ref.watch(pinnedProductsProvider);
        final pinHighlights = ref.watch(pinnedHighlightsProvider);
        final hideOutOfStockPins = ref.watch(
          settingsProvider.select((s) => s.hideOutOfStockQuickPins),
        );
        final activeById = <int, Product>{
          for (final p in allProds)
            if (p.id != null && !p.deleted) p.id!: p,
        };
        final pinnedProducts = pinnedIds
            .map((id) => activeById[id])
            .whereType<Product>()
            .where((p) {
              if (!hideOutOfStockPins || p.type != 'product') return true;
              final stock = p.trackBatches ? p.calculatedStock : p.stock;
              return stock > 0;
            })
            .toList();

        // Group pinned products by category
        final Map<String, List<Product>> grouped = {};
        for (final p in pinnedProducts) {
          final rawCat = (p.category != null && p.category!.trim().isNotEmpty)
              ? p.category!.trim()
              : 'Other';
          grouped.putIfAbsent(rawCat, () => []).add(p);
        }

        // Respect saved custom tile order, then sort any new categories alphabetically
        final sortedCategories = grouped.keys.toList()
          ..sort((a, b) {
            final idxA = _quickPinCategoryOrder.indexOf(a);
            final idxB = _quickPinCategoryOrder.indexOf(b);
            if (idxA != -1 && idxB != -1) return idxA.compareTo(idxB);
            if (idxA != -1) return -1;
            if (idxB != -1) return 1;
            if (a == 'Other') return 1;
            if (b == 'Other') return -1;
            return context
                .getLocalizedCategory(a)
                .toLowerCase()
                .compareTo(context.getLocalizedCategory(b).toLowerCase());
          });

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Slim top toolbar: Quick Items count + "+ Quick Pin" + Swap hint
              Row(
                children: [
                  InkWell(
                    onTap: () => _openQuickPinPicker(allProds.where((p) => !p.deleted).toList()),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFF10B981).withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.push_pin_rounded, size: 12.5, color: Color(0xFF10B981)),
                          const SizedBox(width: 4),
                          Text(
                            l10n.isSi ? '+ ඉක්මන් බඩු' : '+ Quick Pin',
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          if (pinnedProducts.isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 0.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${pinnedProducts.length}',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFF10B981),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (pinnedProducts.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: _selectedSwapCategory != null
                          ? Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.swap_horiz_rounded, size: 13, color: Color(0xFFF59E0B)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      l10n.isSi
                                          ? 'තැන මාරු කිරීමට අනිත් Group එක tap කරන්න (හෝ Drag & Drop)'
                                          : 'Tap another group to swap (or Drag & Drop)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.notoSansSinhala(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFFF59E0B),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    onTap: () => setState(() => _selectedSwapCategory = null),
                                    child: const Icon(Icons.close_rounded, size: 13, color: Color(0xFFF59E0B)),
                                  ),
                                ],
                              ),
                            )
                          : Text(
                              sortedCategories.length > 1
                                  ? (l10n.isSi
                                      ? 'Right-Click කර භාණ්ඩ Highlight කරන්න • Group Drag & Drop කර තැන් මාරු කරන්න'
                                      : 'Right-click any pinned item to highlight • Drag headers to arrange')
                                  : (l10n.isSi
                                      ? 'Right-Click කර භාණ්ඩ Highlight කරන්න'
                                      : 'Right-click any pinned item to highlight'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 10.5,
                                color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                              ),
                            ),
                    ),
                  ],
                ],
              ),

              if (sortedCategories.isNotEmpty) ...[
                const SizedBox(height: 8),
                // Pinterest-Style Masonry Waterfall Layout (shortest-column packing)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final maxW = constraints.maxWidth;
                    int colCount;
                    if (maxW >= 960) {
                      colCount = 4;
                    } else if (maxW >= 660) {
                      colCount = 3;
                    } else if (maxW >= 400) {
                      colCount = 2;
                    } else {
                      colCount = 1;
                    }
                    if (sortedCategories.length < colCount) {
                      colCount = sortedCategories.length;
                    }

                    // Distribute category clusters into columns using shortest-column-first
                    final columns = List.generate(colCount, (_) => <int>[]);
                    final colHeights = List<double>.filled(colCount, 0.0);

                    for (int i = 0; i < sortedCategories.length; i++) {
                      int shortestCol = 0;
                      for (int c = 1; c < colCount; c++) {
                        if (colHeights[c] < colHeights[shortestCol]) {
                          shortestCol = c;
                        }
                      }
                      columns[shortestCol].add(i);
                      final itemCount = grouped[sortedCategories[i]]!.length;
                      // Estimated card height: header (28) + rows of compact items
                      colHeights[shortestCol] += 34.0 + (itemCount * 28.0);
                    }

                    Widget buildClusterTile(int catIdx) {
                      final rawCat = sortedCategories[catIdx];
                      final catItems = grouped[rawCat]!;
                      final catColor = CategoryIconUtil.getColorForCategory(rawCat);
                      final catIcon = CategoryIconUtil.getIconForCategory(rawCat);
                      final catLabel = rawCat == 'Other'
                          ? (l10n.isSi ? 'වෙනත්' : 'Other')
                          : context.getLocalizedCategory(rawCat);
                      final isSelectedForSwap = _selectedSwapCategory == rawCat;
                      final isSwapTarget = _selectedSwapCategory != null && !isSelectedForSwap;

                      Widget buildHeaderBar({bool isDraggingFeedback = false}) {
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSelectedForSwap || isDraggingFeedback
                                ? const Color(0xFFF59E0B).withValues(alpha: 0.22)
                                : catColor.withValues(alpha: isDark ? 0.18 : 0.12),
                            borderRadius: isDraggingFeedback
                                ? BorderRadius.circular(9)
                                : const BorderRadius.vertical(top: Radius.circular(9)),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                catIcon,
                                size: 12.5,
                                color: isSelectedForSwap ? const Color(0xFFF59E0B) : catColor,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  catLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: isSelectedForSwap ? const Color(0xFFF59E0B) : catColor,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 0.5),
                                decoration: BoxDecoration(
                                  color: (isSelectedForSwap ? const Color(0xFFF59E0B) : catColor)
                                      .withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${catItems.length}',
                                  style: GoogleFonts.inter(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: isSelectedForSwap ? const Color(0xFFF59E0B) : catColor,
                                  ),
                                ),
                              ),
                              if (sortedCategories.length > 1 && !isDraggingFeedback) ...[
                                const SizedBox(width: 4),
                                if (isSelectedForSwap) ...[
                                  if (catIdx > 0)
                                    InkWell(
                                      onTap: () => _nudgeQuickPinCategory(sortedCategories, rawCat, -1),
                                      child: const Icon(Icons.chevron_left_rounded, size: 15, color: Color(0xFFF59E0B)),
                                    ),
                                  if (catIdx < sortedCategories.length - 1)
                                    InkWell(
                                      onTap: () => _nudgeQuickPinCategory(sortedCategories, rawCat, 1),
                                      child: const Icon(Icons.chevron_right_rounded, size: 15, color: Color(0xFFF59E0B)),
                                    ),
                                ] else
                                  Icon(
                                    isSwapTarget ? Icons.swap_horiz_rounded : Icons.drag_indicator_rounded,
                                    size: 13,
                                    color: (isSwapTarget ? const Color(0xFF10B981) : catColor)
                                        .withValues(alpha: 0.8),
                                  ),
                              ],
                            ],
                          ),
                        );
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: DragTarget<String>(
                          onWillAcceptWithDetails: (details) => details.data != rawCat,
                          onAcceptWithDetails: (details) =>
                              _reorderQuickPinCategory(sortedCategories, details.data, rawCat),
                          builder: (context, candidateData, rejectedData) {
                            final isDragHovering = candidateData.isNotEmpty;

                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF182234) : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isDragHovering
                                      ? const Color(0xFF10B981)
                                      : isSelectedForSwap
                                          ? const Color(0xFFF59E0B)
                                          : isSwapTarget
                                              ? const Color(0xFF10B981).withValues(alpha: 0.75)
                                              : catColor.withValues(alpha: isDark ? 0.36 : 0.28),
                                  width: (isDragHovering || isSelectedForSwap) ? 2.0 : 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: (isDragHovering
                                            ? const Color(0xFF10B981)
                                            : isSelectedForSwap
                                                ? const Color(0xFFF59E0B)
                                                : Colors.black)
                                        .withValues(
                                      alpha: (isDragHovering || isSelectedForSwap)
                                          ? 0.26
                                          : (isDark ? 0.20 : 0.05),
                                    ),
                                    blurRadius: (isDragHovering || isSelectedForSwap) ? 10 : 5,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Draggable + Tappable Masonry Card Header
                                  sortedCategories.length > 1
                                        ? Draggable<String>(
                                            data: rawCat,
                                            feedback: Material(
                                              color: Colors.transparent,
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                                  borderRadius: BorderRadius.circular(9),
                                                  border: Border.all(color: const Color(0xFFF59E0B), width: 1.8),
                                                  boxShadow: [
                                                    BoxShadow(
                                                      color: Colors.black.withValues(alpha: 0.35),
                                                      blurRadius: 12,
                                                      offset: const Offset(0, 4),
                                                    ),
                                                  ],
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(catIcon, size: 14, color: catColor),
                                                    const SizedBox(width: 5),
                                                    Text(
                                                      '$catLabel (${catItems.length})',
                                                      style: GoogleFonts.notoSansSinhala(
                                                        fontSize: 11.5,
                                                        fontWeight: FontWeight.w800,
                                                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            childWhenDragging: Opacity(
                                              opacity: 0.4,
                                              child: buildHeaderBar(),
                                            ),
                                            child: MouseRegion(
                                              cursor: SystemMouseCursors.grab,
                                              child: InkWell(
                                                onTap: () => _handleCategoryHeaderTap(sortedCategories, rawCat),
                                                borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                                                child: buildHeaderBar(),
                                              ),
                                            ),
                                          )
                                        : buildHeaderBar(),

                                  // Compact 1-tap Product Mini-Rows inside the Pinterest Card
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(5, 4, 5, 5),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        for (int idx = 0; idx < catItems.length; idx++)
                                          Builder(
                                            key: ValueKey('quick_pin_${catItems[idx].id ?? idx}'),
                                            builder: (_) {
                                              final p = catItems[idx];
                                              final liveStock = _liveRemainingStock(ref, p);
                                              final isOut = p.type == 'product' && liveStock.remaining <= 0;
                                              final highlightHex =
                                                  p.id != null ? pinHighlights[p.id!] : null;
                                              final highlightColor = highlightHex != null
                                                  ? Color(highlightHex)
                                                  : null;
                                              final isHighlighted = highlightColor != null && !isOut;
                                              return Padding(
                                                padding: EdgeInsets.only(
                                                  bottom: idx == catItems.length - 1 ? 0 : 3.5,
                                                ),
                                                child: HoverHighlight(
                                                  builder: (itemCtx, isHovered) => GestureDetector(
                                                    onSecondaryTapDown: (details) {
                                                      if (p.id != null) {
                                                        _showQuickPinHighlightMenu(
                                                          context,
                                                          details.globalPosition,
                                                          p,
                                                        );
                                                      }
                                                    },
                                                    onLongPress: () {
                                                      if (p.id != null) {
                                                        _showQuickPinHighlightDialog(context, p);
                                                      }
                                                    },
                                                    child: InkWell(
                                                      onTap: () async {
                                                        if (isOut) {
                                                          await _onProductSelected(p, isDark);
                                                          return;
                                                        }
                                                        final cartBefore = ref.read(cartProvider);
                                                        final prevLen = cartBefore.length;
                                                        final prevQty = cartBefore.fold<double>(
                                                            0.0, (s, c) => s + c.quantity);
                                                        await _onProductSelected(p, isDark);
                                                        if (!mounted || !itemCtx.mounted) return;
                                                        final cartAfter = ref.read(cartProvider);
                                                        final newLen = cartAfter.length;
                                                        final newQty = cartAfter.fold<double>(
                                                            0.0, (s, c) => s + c.quantity);
                                                        if (newLen > prevLen || newQty > prevQty) {
                                                          _triggerFlyToCart(
                                                            itemCtx,
                                                            p.sinhalaOrName,
                                                            highlightColor ?? const Color(0xFF10B981),
                                                          );
                                                        }
                                                      },
                                                      borderRadius: BorderRadius.circular(6),
                                                      child: AnimatedContainer(
                                                        duration: const Duration(milliseconds: 130),
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 4.5,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: isHighlighted
                                                              ? highlightColor.withValues(
                                                                  alpha: isHovered
                                                                      ? 0.30
                                                                      : (isDark ? 0.20 : 0.14),
                                                                )
                                                              : isHovered
                                                                  ? (isOut
                                                                      ? Colors.redAccent.withValues(alpha: 0.14)
                                                                      : catColor.withValues(alpha: isDark ? 0.22 : 0.14))
                                                                  : (isDark
                                                                      ? const Color(0xFF0F172A)
                                                                      : const Color(0xFFF8FAFC)),
                                                          borderRadius: BorderRadius.circular(6),
                                                          border: Border.all(
                                                            color: isOut
                                                                ? Colors.redAccent.withValues(alpha: isHovered ? 0.8 : 0.45)
                                                                : isHighlighted
                                                                    ? highlightColor.withValues(alpha: isHovered ? 0.95 : 0.78)
                                                                    : (isHovered
                                                                        ? catColor.withValues(alpha: 0.75)
                                                                        : (isDark
                                                                            ? Colors.white.withValues(alpha: 0.07)
                                                                            : const Color(0xFFE2E8F0))),
                                                            width: isHighlighted ? 1.4 : 1.0,
                                                          ),
                                                          boxShadow: isHighlighted
                                                              ? [
                                                                  BoxShadow(
                                                                    color: highlightColor.withValues(
                                                                      alpha: isDark ? 0.20 : 0.14,
                                                                    ),
                                                                    blurRadius: 5,
                                                                    offset: const Offset(0, 1),
                                                                  ),
                                                                ]
                                                              : null,
                                                        ),
                                                        child: Row(
                                                          children: [
                                                            if (isHighlighted) ...[
                                                              Container(
                                                                width: 7,
                                                                height: 7,
                                                                decoration: BoxDecoration(
                                                                  color: highlightColor,
                                                                  shape: BoxShape.circle,
                                                                ),
                                                              ),
                                                              const SizedBox(width: 5),
                                                            ],
                                                            Expanded(
                                                              child: Text(
                                                                p.sinhalaOrName,
                                                                maxLines: 1,
                                                                overflow: TextOverflow.ellipsis,
                                                                style: GoogleFonts.notoSansSinhala(
                                                                  fontSize: 10.8,
                                                                  fontWeight: isHighlighted
                                                                      ? FontWeight.w800
                                                                      : FontWeight.w700,
                                                                  color: (isDark
                                                                          ? Colors.white
                                                                          : const Color(0xFF0F172A))
                                                                      .withValues(alpha: isOut ? 0.45 : 1.0),
                                                                ),
                                                              ),
                                                            ),
                                                            const SizedBox(width: 6),
                                                            Text(
                                                              Formatters.currencySimple(p.price),
                                                              style: GoogleFonts.inter(
                                                                fontSize: 10.2,
                                                                fontWeight: FontWeight.w800,
                                                                color: (isOut
                                                                        ? Colors.redAccent
                                                                        : const Color(0xFF10B981))
                                                                    .withValues(alpha: isOut ? 0.65 : 1.0),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                              },
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int c = 0; c < colCount; c++) ...[
                          if (c > 0) const SizedBox(width: 7),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final catIdx in columns[c]) buildClusterTile(catIdx),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _addBatchProductToCart(
    Product product,
    ProductBatch selectedBatch, {
    required bool isDark,
    String searchQuery = '',
  }) async {
    final unitPrice = _activeWholesaleOverride(product) ?? selectedBatch.sellingPrice ?? product.price;
    if (product.hasMultipleSellingModes || product.isVariableQuantity) {
      final parsed = SinhalaSearchService.parseSearchQuery(searchQuery);
      if (parsed.hasQuantitySpec && parsed.quantity != null) {
        final isPack = parsed.sellingMode == 'pack';
        ref.read(cartProvider.notifier).addProduct(
          product,
          quantity: parsed.quantity!,
          unit: parsed.unit,
          sellingMode: parsed.sellingMode,
          customPrice: isPack ? product.packPrice : unitPrice,
          batch: selectedBatch,
        );
      } else {
        await VariableQuantityDialog.show(
          context,
          product: product,
          isDark: isDark,
          onConfirmed: (qty, unit, {sellingMode, packSize, packSizeUnit, customPrice}) {
            final isPack = sellingMode == 'pack';
            ref.read(cartProvider.notifier).addProduct(
              product,
              quantity: qty,
              unit: unit,
              sellingMode: sellingMode,
              packSize: packSize,
              packSizeUnit: packSizeUnit,
              customPrice: isPack
                  ? (customPrice ?? product.packPrice)
                  : (selectedBatch.sellingPrice ?? customPrice ?? product.price),
              batch: selectedBatch,
            );
          },
        );
      }
      return;
    }

    if (product.allowPack && !product.allowLoose && product.packPrice != null && product.packPrice! > 0) {
      ref.read(cartProvider.notifier).addProduct(
        product,
        unit: product.packUnit.isNotEmpty ? product.packUnit : 'pack',
        sellingMode: 'pack',
        packSize: product.packSize,
        packSizeUnit: product.packSizeUnit,
        customPrice: product.packPrice,
        batch: selectedBatch,
      );
      return;
    }

    ref.read(cartProvider.notifier).addProduct(
      product,
      customPrice: unitPrice,
      batch: selectedBatch,
    );
  }

  Future<void> _onProductSelected(Product product, bool isDark) async {
    final liveSettings = ref.read(settingsProvider);
    final currentEmp = ref.read(currentEmployeeProvider).value;
    final allowOversell = liveSettings.allowNegativeStock ||
        (currentEmp != null &&
            currentEmp.role != EmployeeRole.owner &&
            currentEmp.rawPermissions.canSellOutOfStock);
    if (product.type == 'product' && !allowOversell) {
      final cart = ref.read(cartProvider);
      double inCartBase = 0.0;
      for (final c in cart) {
        if (c.product?.id != null && c.product!.id == product.id) {
          inCartBase += c.baseQuantity;
        }
      }
      final remaining = product.calculatedStock - inCartBase;
      if (remaining <= 0) {
        final canEnable = currentEmp == null || currentEmp.role == EmployeeRole.owner;
        final action = await OutOfStockPromptDialog.show(
          context,
          productName: product.name,
          currentStock: remaining,
          requestedQty: 1,
          unit: product.unit,
          isSi: liveSettings.languageCode == 'si',
          canEnableSetting: canEnable,
          showRestockOption: true,
        );
        if (!mounted) return;
        if (action == OutOfStockPromptAction.restock) {
          await _showQuickRestockAndBillDialog(product);
          return;
        }
        if (action == OutOfStockPromptAction.enableAndProceed) {
          await ref.read(settingsProvider.notifier).setAllowNegativeStock(true);
          if (!mounted) return;
        } else if (action != OutOfStockPromptAction.allowOnce) {
          return;
        }
      }
    }

    if (product.trackBatches) {
      final selectedBatch = await BatchSelectionSheet.show(context, product);
      if (selectedBatch == null || !mounted) return;
      await _addBatchProductToCart(
        product,
        selectedBatch,
        isDark: isDark,
        searchQuery: _searchController.text,
      );
      return;
    }

    final parsed = SinhalaSearchService.parseSearchQuery(_searchController.text);
    if (product.hasMultipleSellingModes || product.isVariableQuantity) {
      final wholesaleOverride = _activeWholesaleOverride(product);
      if (parsed.hasQuantitySpec && parsed.quantity != null) {
        ref.read(cartProvider.notifier).addProduct(
          product,
          quantity: parsed.quantity!,
          unit: parsed.unit,
          sellingMode: parsed.sellingMode,
          customPrice: parsed.sellingMode == 'pack' ? null : wholesaleOverride,
        );
      } else {
        VariableQuantityDialog.show(
          context,
          product: product,
          isDark: isDark,
          onConfirmed: (qty, unit, {sellingMode, packSize, packSizeUnit, customPrice}) {
            ref.read(cartProvider.notifier).addProduct(
              product,
              quantity: qty,
              unit: unit,
              sellingMode: sellingMode,
              packSize: packSize,
              packSizeUnit: packSizeUnit,
              customPrice: sellingMode == 'pack' ? customPrice : (wholesaleOverride ?? customPrice),
            );
          },
        );
      }
    } else {
      ref.read(cartProvider.notifier).addProduct(
        product,
        customPrice: _activeWholesaleOverride(product),
      );
    }
  }

  Widget _buildViewOptionButton({
    required IconData icon,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    required bool isDark,
    bool showLabel = true,
  }) {
    return Tooltip(
      message: label,
      child: Material(
        color: isSelected
            ? (isDark ? const Color(0xFF334155) : Colors.white)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 10 : 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: isSelected
                      ? const Color(0xFF10B981)
                      : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                ),
                if (showLabel) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected
                          ? (isDark ? Colors.white : const Color(0xFF0F172A))
                          : (isDark ? Colors.white54 : const Color(0xFF64748B)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<int> _buildColumnMenuItem(int count, String title, bool isSelected, bool isDark) {
    return PopupMenuItem<int>(
      value: count,
      child: Row(
        children: [
          Icon(
            isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
            size: 16,
            color: isSelected ? const Color(0xFF10B981) : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? (isDark ? Colors.white : const Color(0xFF0F172A)) : (isDark ? Colors.white70 : const Color(0xFF334155)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Cart Panel ────────────────────────────────────────────────────────────

  Widget _buildCartPanel(bool isDark, WidgetRef cartRef) {
    final cart = cartRef.watch(cartProvider);
    final settings = cartRef.watch(settingsProvider);
    final rushState = cartRef.watch(rushGroupProvider);
    final quickBillsEnabled = settings.showQuickBillsMode;
    final isRushGroupMode = quickBillsEnabled && rushState.isModeActive;
    final rushEntries = rushState.entries;
    final activeRushIdx = rushState.activeIndex;
    final l10n = PosL10n.of(settings.languageCode);
    final taxBreakdown = cartRef.watch(cartTaxBreakdownProvider);
    final grossSubtotal = taxBreakdown.grossSubtotal;
    final totalItemDiscount = taxBreakdown.itemDiscountTotal;
    final totalVat = taxBreakdown.totalVat;
    final total = taxBreakdown.grandTotal;
    final isVatEnabled = taxBreakdown.isVatEnabled;
    final isInclusive = taxBreakdown.pricingType == 'inclusive';

    if (CustomerDisplayServer.instance.isRunning) {
      final activeRush = isRushGroupMode ? rushState.activeEntry : null;
      final liveCashGiven = activeRush?.cashGiven;
      final liveChange = (liveCashGiven != null && liveCashGiven >= total)
          ? (liveCashGiven - total)
          : null;
      CustomerDisplayServer.instance.updateSnapshot(
        shopName: settings.shopName,
        currency: 'Rs.',
        items: _mapCartItemsForCustomerDisplay(cart),
        subtotal: grossSubtotal,
        itemDiscount: totalItemDiscount,
        billDiscount: taxBreakdown.billDiscount,
        savings: taxBreakdown.totalDiscount,
        total: total,
        cashPaid: liveCashGiven,
        change: liveChange,
      );
    }

    final cartBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: cartBg,
        border: Border(
          left: BorderSide(
            color: isRushGroupMode
                ? const Color(0xFFF59E0B).withValues(alpha: 0.8)
                : borderColor,
            width: isRushGroupMode ? 2 : 1,
          ),
        ),
      ),
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
            decoration: BoxDecoration(
              color: isRushGroupMode
                  ? const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.12 : 0.09)
                  : Colors.transparent,
              border: Border(
                bottom: BorderSide(
                  color: isRushGroupMode
                      ? const Color(0xFFF59E0B).withValues(alpha: 0.45)
                      : borderColor,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Row 1: Title + Animated කෙටි බිල් [ON/OFF] Switch (never truncated!)
                Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      key: _cartHeaderKey,
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: (isRushGroupMode
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF10B981))
                            .withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: Icon(
                          isRushGroupMode
                              ? Icons.bolt_rounded
                              : Icons.shopping_cart_rounded,
                          key: ValueKey(isRushGroupMode),
                          color: isRushGroupMode
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981),
                          size: 16,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Text(
                            isRushGroupMode
                                ? (l10n.isSi ? 'කෙටි බිල්' : 'Quick Bills')
                                : l10n.currentBill,
                            key: ValueKey('cart_title_$isRushGroupMode'),
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: isRushGroupMode
                                  ? (isDark
                                      ? const Color(0xFFFCD34D)
                                      : const Color(0xFFB45309))
                                  : textColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                    // Sleek Animated ON/OFF Toggle for කෙටි බිල් (only shown if enabled in Settings)
                    if (quickBillsEnabled)
                    Tooltip(
                      message: l10n.isSi
                          ? 'කෙටි බිල් ON / OFF කරන්න (F6: අලුත් කෙටි බිල • F12: Save)'
                          : 'Toggle Quick Bills ON / OFF (F6: New Quick Bill • F12: Save)',
                      child: InkWell(
                        onTap: _toggleRushGroupMode,
                        borderRadius: BorderRadius.circular(20),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.fromLTRB(8, 3.5, 4, 3.5),
                          decoration: BoxDecoration(
                            color: isRushGroupMode
                                ? const Color(0xFFF59E0B)
                                    .withValues(alpha: isDark ? 0.22 : 0.18)
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.07)
                                    : const Color(0xFFF1F5F9)),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isRushGroupMode
                                  ? const Color(0xFFF59E0B)
                                  : (isDark
                                      ? Colors.white12
                                      : const Color(0xFFCBD5E1)),
                              width: isRushGroupMode ? 1.3 : 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bolt_rounded,
                                size: 13,
                                color: isRushGroupMode
                                    ? const Color(0xFFF59E0B)
                                    : (isDark
                                        ? Colors.white54
                                        : const Color(0xFF64748B)),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                l10n.isSi ? 'කෙටි බිල්' : 'Quick',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 10.8,
                                  fontWeight: FontWeight.w800,
                                  color: isRushGroupMode
                                      ? (isDark
                                          ? const Color(0xFFFCD34D)
                                          : const Color(0xFFB45309))
                                      : (isDark
                                          ? Colors.white70
                                          : const Color(0xFF475569)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                width: 36,
                                height: 19,
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: isRushGroupMode
                                      ? const Color(0xFFF59E0B)
                                      : (isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFCBD5E1)),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Align(
                                      alignment: isRushGroupMode
                                          ? Alignment.centerLeft
                                          : Alignment.centerRight,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 3),
                                        child: Text(
                                          isRushGroupMode ? 'ON' : 'OFF',
                                          style: GoogleFonts.inter(
                                            fontSize: 7.5,
                                            fontWeight: FontWeight.w900,
                                            color: isRushGroupMode
                                                ? Colors.black87
                                                : (isDark
                                                    ? Colors.white60
                                                    : Colors.black54),
                                          ),
                                        ),
                                      ),
                                    ),
                                    AnimatedAlign(
                                      duration: const Duration(milliseconds: 220),
                                      curve: Curves.easeOutCubic,
                                      alignment: isRushGroupMode
                                          ? Alignment.centerRight
                                          : Alignment.centerLeft,
                                      child: Container(
                                        width: 15,
                                        height: 15,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withValues(alpha: 0.22),
                                              blurRadius: 3,
                                              offset: const Offset(0, 1),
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
                      ),
                    ),
                  ],
                ),
                // Row 2: Compact Cart Tools strip (Count badge + Hold + Clear with full labels)
                if (!isRushGroupMode && cart.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(0xFF10B981).withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          l10n.isSi
                              ? 'භාණ්ඩ ${cart.length}'
                              : '${cart.length} items',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF10B981),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Tooltip(
                        message: l10n.isSi
                            ? 'මෙම බිල minimize කර අලුත් බිලක් ආරම්භ කරන්න (F6)'
                            : 'Minimize this bill & start a new bill (F6)',
                        child: InkWell(
                          onTap: _holdCurrentBill,
                          borderRadius: BorderRadius.circular(7),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 4),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.07)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFCBD5E1),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.minimize_rounded,
                                  size: 13,
                                  color: isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF475569),
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  l10n.isSi ? 'තබන්න' : 'Hold',
                                  style: GoogleFonts.notoSansSinhala(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF1E293B),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message: l10n.clearBillBtn,
                        child: InkWell(
                          onTap: () =>
                              _showClearCartConfirmationDialog(context, ref),
                          borderRadius: BorderRadius.circular(7),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: Colors.redAccent.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.delete_sweep_rounded,
                                    size: 13, color: Colors.redAccent),
                                const SizedBox(width: 3),
                                Text(
                                  l10n.isSi ? 'ඉවත්' : l10n.clear,
                                  style: GoogleFonts.notoSansSinhala(
                                    color: Colors.redAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          // ── Minimized Multi-Bill Tabs Dock (1-click instant bill switching) ──
          Consumer(
            builder: (context, ref, _) {
              final heldBills = ref.watch(heldBillsProvider);
              if (heldBills.isEmpty) return const SizedBox.shrink();

              final dockBg = isDark
                  ? const Color(0xFF0F172A).withValues(alpha: 0.75)
                  : const Color(0xFFF8FAFC);
              final dockBorder = isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFE2E8F0);
              final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
              final cardBorder = isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : const Color(0xFFCBD5E1);
              final labelColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
              final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
              final subColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

              return Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                decoration: BoxDecoration(
                  color: dockBg,
                  border: Border(bottom: BorderSide(color: dockBorder)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.layers_rounded,
                          size: 13,
                          color: AppTheme.primaryBlue,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            l10n.isSi
                                ? 'තාවකාලික බිල්පත් (${heldBills.length})'
                                : 'Minimized Bills (${heldBills.length})',
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: labelColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final bill in heldBills)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Material(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  onTap: () => _resumeHeldBill(bill),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: cardBorder),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 3.5,
                                          height: 26,
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryBlue,
                                            borderRadius: BorderRadius.circular(2),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              bill.label,
                                              style: GoogleFonts.notoSansSinhala(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: titleColor,
                                              ),
                                            ),
                                            const SizedBox(height: 1),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  '${bill.itemCount} items • ',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10.5,
                                                    color: subColor,
                                                  ),
                                                ),
                                                Text(
                                                  Formatters.currency(bill.total),
                                                  style: GoogleFonts.inter(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: const Color(0xFF10B981),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                        const SizedBox(width: 8),
                                        InkWell(
                                          onTap: () => _confirmDeleteHeldBill(bill),
                                          borderRadius: BorderRadius.circular(6),
                                          child: Padding(
                                            padding: const EdgeInsets.all(3),
                                            child: Icon(
                                              Icons.close_rounded,
                                              size: 14,
                                              color: subColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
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
          // Customer selection strip (hidden in Rush Group mode for maximum space)
          if (!isRushGroupMode)
          Consumer(
            builder: (context, ref, _) {
              final selectedCustomer = ref.watch(selectedCustomerProvider);
              final stripBg = selectedCustomer != null
                  ? AppTheme.primaryBlue.withValues(alpha: 0.15)
                  : (isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9));
              final stripBorder = selectedCustomer != null
                  ? AppTheme.primaryBlue.withValues(alpha: 0.4)
                  : (isDark ? Colors.white10 : const Color(0xFFE2E8F0));
              final iconColor = selectedCustomer != null ? AppTheme.primaryBlue : (isDark ? Colors.white54 : const Color(0xFF64748B));
              final textColor = selectedCustomer != null ? (isDark ? Colors.white : AppTheme.primaryBlue) : (isDark ? Colors.white54 : const Color(0xFF64748B));

              return Container(
                margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: InkWell(
                  onTap: () async {
                    final cust = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const CustomerListScreen(isSelectionMode: true),
                      ),
                    );
                    if (cust != null) {
                      ref.read(selectedCustomerProvider.notifier).state = cust;
                    }
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: stripBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: stripBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          selectedCustomer != null ? Icons.person_rounded : Icons.person_add_alt_1_rounded,
                          size: 16,
                          color: iconColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  selectedCustomer?.name ?? l10n.attachCustomer,
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 13,
                                    fontWeight: selectedCustomer != null ? FontWeight.w600 : FontWeight.w400,
                                    color: textColor,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (selectedCustomer?.id != null && selectedCustomer!.totalDebt > 0) ...[
                                const SizedBox(width: 6),
                                Builder(
                                  builder: (_) {
                                    final riskMap = ref.watch(customerCreditRiskMapProvider).valueOrNull;
                                    final risk = riskMap?[selectedCustomer.id!];
                                    if (risk == null) return const SizedBox.shrink();
                                    final badgeColor = risk.level == CreditRiskLevel.high
                                        ? Colors.redAccent
                                        : (risk.level == CreditRiskLevel.medium
                                            ? Colors.orange
                                            : AppTheme.primaryGreen);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: badgeColor.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
                                      ),
                                      child: Text(
                                        l10n.isSi ? risk.badgeSi : risk.badgeEn,
                                        style: GoogleFonts.notoSansSinhala(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: badgeColor,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (selectedCustomer != null)
                          GestureDetector(
                            onTap: () {
                              ref.read(selectedCustomerProvider.notifier).state = null;
                            },
                            child: Icon(Icons.close_rounded, size: 16, color: iconColor),
                          )
                        else
                          Icon(Icons.chevron_right_rounded, size: 16, color: iconColor),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          // ⚡ 1-Tap Quick Price Chips (customizable in Settings) for fast small items
          if (settings.showQuickItemChips &&
              settings.quickItemAmounts.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: borderColor)),
              ),
              child: Row(
                children: [
                  Tooltip(
                    message: l10n.isSi
                        ? 'ටොෆි/අයිස්ක්‍රීම් වැනි කුඩා බිල් ඉක්මනින් දාන්න (Settings වලින් වෙනස් කළ හැක)'
                        : '1-Tap Quick Small Item Prices (Customizable in Settings)',
                    child: const Icon(
                      Icons.bolt_rounded,
                      size: 16,
                      color: Color(0xFFF59E0B),
                    ),
                  ),
                  const SizedBox(width: 4),
                  for (int idx = 0;
                      idx < settings.quickItemAmounts.length;
                      idx++) ...[
                    if (idx > 0) const SizedBox(width: 5),
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final amt = settings.quickItemAmounts[idx];
                          return HoverHighlight(
                            hoverScale: 1.03,
                            builder: (chipCtx, isHovered) => InkWell(
                              onTap: () {
                                _triggerFlyToCart(
                                  chipCtx,
                                  'Rs.$amt',
                                  const Color(0xFFF59E0B),
                                );
                                ref.read(cartProvider.notifier).addQuickItem(
                                      name: l10n.isSi
                                          ? 'ඉක්මන් (Rs. $amt)'
                                          : 'Quick (Rs. $amt)',
                                      price: amt.toDouble(),
                                      mergeSameNameAndPrice: true,
                                    );
                                PosSoundService.instance.playSuccess();
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 130),
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isHovered
                                      ? const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.28 : 0.35)
                                      : (isDark
                                          ? const Color(0xFFF59E0B).withValues(alpha: 0.14)
                                          : const Color(0xFFFEF3C7)),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFF59E0B).withValues(
                                        alpha: isHovered ? 0.9 : 0.45),
                                  ),
                                ),
                                child: Text(
                                  'Rs.$amt',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: isDark
                                        ? const Color(0xFFFBBF24)
                                        : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          Expanded(
            child: isRushGroupMode
                ? RushGroupVerticalList(
                    entries: rushEntries,
                    activeIndex: activeRushIdx,
                    liveActiveCart: cart,
                    isDark: isDark,
                    isSi: l10n.isSi,
                    scrollController: _rushListScrollCtrl,
                    onBarcodeScanned: _enqueueBarcodeScan,
                    onSelectGroup: _selectRushGroup,
                    onUpdateCashGiven: (idx, cashVal) {
                      ref.read(rushGroupProvider.notifier).updateCashGiven(idx, cashVal);
                    },
                    onToggleSettled: (idx) {
                      final updated =
                          ref.read(rushGroupProvider.notifier).toggleSettled(idx);
                      if (updated != null &&
                          updated.changeSettled &&
                          updated.changeDue > 0.009 &&
                          settings.autoOpenCashDrawerOnCashStart) {
                        CashDrawerService.instance.openCashDrawer(settings);
                      }
                    },
                    onRemoveGroup: _removeRushGroup,
                    onAdjustActiveItemQty: (itemIdx, delta) {
                      final items = List<CartItem>.from(ref.read(cartProvider));
                      if (itemIdx < 0 || itemIdx >= items.length) return;
                      final nextQty = items[itemIdx].quantity + delta;
                      if (nextQty <= 0) {
                        items.removeAt(itemIdx);
                      } else {
                        items[itemIdx] = items[itemIdx].copyWith(quantity: nextQty);
                      }
                      ref.read(cartProvider.notifier).state = items;
                    },
                    onRemoveActiveItem: (itemIdx) {
                      final items = List<CartItem>.from(ref.read(cartProvider));
                      if (itemIdx < 0 || itemIdx >= items.length) return;
                      items.removeAt(itemIdx);
                      ref.read(cartProvider.notifier).state = items;
                    },
                    onAddNewGroup: _enqueueNewRushGroup,
                  )
                : cart.isEmpty
                ? Center(
                    child: EmptyCartMiniGame(
                      isDark: isDark,
                      emptyTitle: l10n.cartIsEmpty,
                      emptySubtitle: l10n.scanOrTapProduct,
                    ),
                  )
                : NotificationListener<ScrollMetricsNotification>(
                    onNotification: (n) {
                      final m = n.metrics;
                      final shouldShow =
                          m.maxScrollExtent > 12 && m.pixels < m.maxScrollExtent - 24;
                      if (shouldShow != _showCartScrollDown) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && shouldShow != _showCartScrollDown) {
                            setState(() => _showCartScrollDown = shouldShow);
                          }
                        });
                      }
                      return false;
                    },
                    child: Stack(
                      children: [
                        if (_cartPanelWidth >= 560)
                          SingleChildScrollView(
                            controller: _cartScrollCtrl,
                            padding: const EdgeInsets.fromLTRB(10, 10, 10, 48),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                const gap = 8.0;
                                final cardW = (constraints.maxWidth - gap) / 2;
                                return Wrap(
                                  spacing: gap,
                                  runSpacing: gap,
                                  children: List.generate(
                                    cart.length,
                                    (i) => Container(
                                      width: cardW,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.white.withValues(alpha: 0.03)
                                            : const Color(0xFFF8FAFC),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: borderColor),
                                      ),
                                      child: _CartItemTile(
                                        item: cart[i],
                                        index: i,
                                        isDark: isDark,
                                        compact: true,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          )
                        else
                          ListView.separated(
                            controller: _cartScrollCtrl,
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 48),
                            itemCount: cart.length,
                            separatorBuilder: (_, __) =>
                                Divider(color: borderColor),
                            itemBuilder: (_, i) => _CartItemTile(
                              item: cart[i],
                              index: i,
                              isDark: isDark,
                            ),
                          ),
                        if (_showCartScrollDown)
                          Positioned(
                            bottom: 8,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    if (_cartScrollCtrl.hasClients) {
                                      _cartScrollCtrl.animateTo(
                                        _cartScrollCtrl.position.maxScrollExtent,
                                        duration:
                                            const Duration(milliseconds: 260),
                                        curve: Curves.easeOutCubic,
                                      );
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(20),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryGreen,
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.28),
                                          blurRadius: 8,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.arrow_downward_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          l10n.isSi
                                              ? 'පහළට (${cart.length})'
                                              : 'Bottom (${cart.length})',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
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
                    ),
                  ),
          ),
          // #2 Smart Frequently Bought Together (1-Click POS Upsell Strip)
          if (cart.isNotEmpty && !_hideUpsellStrip)
            Consumer(
              builder: (context, ref, _) {
                final ids = cart
                    .map((c) => c.product?.id)
                    .whereType<int>()
                    .toSet()
                    .toList()
                  ..sort();
                if (ids.isEmpty) return const SizedBox.shrink();
                final upsells = ref
                        .watch(cartUpsellSuggestionsProvider(ids.join(',')))
                        .valueOrNull ??
                    const <SmartUpsellSuggestion>[];
                if (upsells.isEmpty) return const SizedBox.shrink();
                final allProducts = ref.watch(productsProvider).valueOrNull ?? const <Product>[];

                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: isDark ? 0.08 : 0.06),
                    border: Border(top: BorderSide(color: borderColor)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.isSi
                                  ? '💡 එකට ගන්න බඩු (1-Click):'
                                  : '💡 Frequently Bought Together:',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() => _hideUpsellStrip = true),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: isDark ? Colors.white54 : Colors.black54,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: upsells.map((sug) {
                          return InkWell(
                            onTap: () {
                              final match = allProducts.where((p) => p.id == sug.productId).firstOrNull;
                              if (match != null) {
                                ref.read(cartProvider.notifier).addProduct(match);
                              }
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppTheme.primaryGreen.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                '+ ${sug.displayName}',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                );
              },
            ),
          Container(
            padding: EdgeInsets.all(isRushGroupMode ? 12 : 16),
            decoration: BoxDecoration(
                border: Border(top: BorderSide(color: borderColor))),
            child: Column(
              children: [
                if (!isRushGroupMode &&
                    cart.isNotEmpty &&
                    settings.showQuickCashNoBillButton) ...[
                  Builder(
                    builder: (_) {
                      double totalPcs = 0.0;
                      for (final c in cart) {
                        final u = c.itemUnit.toLowerCase();
                        if (u == 'g' ||
                            u == 'kg' ||
                            u == 'ml' ||
                            u == 'l' ||
                            c.sellingMode == 'weight' ||
                            c.sellingMode == 'liquid') {
                          totalPcs += 1.0;
                        } else if (c.quantity > 0 && c.quantity < 1) {
                          totalPcs += 1.0;
                        } else {
                          totalPcs += c.quantity;
                        }
                      }
                      final pcsStr = totalPcs == totalPcs.roundToDouble()
                          ? totalPcs.toInt().toString()
                          : totalPcs.toStringAsFixed(2);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              l10n.isSi
                                  ? 'වර්ග ගණන: ${cart.length}'
                                  : 'Items: ${cart.length}',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white70 : const Color(0xFF334155),
                              ),
                            ),
                            Text(
                              l10n.isSi
                                  ? 'කෑලි (Pcs): $pcsStr'
                                  : 'Pcs: $pcsStr',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                if (!isRushGroupMode) ...[
                _TotalRow(
                    label: l10n.subtotal,
                    value: Formatters.currency(grossSubtotal),
                    isDark: isDark),
                if (totalItemDiscount > 0) ...[
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Remove Discounts?'),
                          content: Text(
                            'There is a discount of ${Formatters.currency(totalItemDiscount)}. Do you want to remove all discounts?',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('Keep'),
                            ),
                            ElevatedButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('Remove All'),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        final items = ref.read(cartProvider);
                        ref.read(cartProvider.notifier).state = [
                          for (final item in items) item.copyWith(discount: 0),
                        ];
                      }
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: _TotalRow(
                      label: 'Item Discounts (Tap to clear)',
                      value: '-${Formatters.currency(totalItemDiscount)}',
                      color: Colors.amber,
                      isDark: isDark,
                    ),
                  ),
                ],
                if (isVatEnabled && totalVat > 0) ...[
                  const SizedBox(height: 6),
                  _TotalRow(
                    label: isInclusive
                        ? 'VAT (${taxBreakdown.defaultRate.toStringAsFixed(0)}% incl.)'
                        : 'VAT (${taxBreakdown.defaultRate.toStringAsFixed(0)}%)',
                    value: Formatters.currency(totalVat),
                    color: const Color(0xFF6366F1),
                    isDark: isDark,
                  ),
                ],
                const SizedBox(height: 8),
                Divider(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                ],
                _TotalRow(
                    label: isRushGroupMode
                        ? (l10n.isSi
                            ? 'මුළු කෙටි බිල් (${rushEntries.length})'
                            : 'Quick Bills (${rushEntries.length})')
                        : l10n.total,
                    value: Formatters.currency(
                        isRushGroupMode ? _computeRushGroupsGrandTotal(cart) : total),
                    isTotal: true,
                    isDark: isDark),
                const SizedBox(height: 10),
                if (isRushGroupMode) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: (_isRushGroupSaving ||
                              _computeRushGroupsGrandTotal(cart) <= 0)
                          ? null
                          : () => _saveRushGroupsAsSeparateBills(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor:
                            isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: _isRushGroupSaving
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_rounded, size: 17),
                      label: Text(
                        l10n.isSi
                            ? 'බිල් වෙන වෙනම Save (No Print)'
                            : 'Save Separate Bills (No Print)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                if (cart.isNotEmpty &&
                    settings.showQuickCashNoBillButton) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 40,
                    child: OutlinedButton(
                      onPressed: _isQuickCashProcessing
                          ? null
                          : () => _completeQuickCashNoBill(
                                cartItems: cart,
                                customer: ref.read(selectedCustomerProvider),
                                taxBreakdown: taxBreakdown,
                                netTotal: total,
                              ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFF59E0B),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        side: BorderSide(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.7),
                          width: 1.4,
                        ),
                        backgroundColor: const Color(0xFFF59E0B)
                            .withValues(alpha: isDark ? 0.10 : 0.08),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_isQuickCashProcessing)
                            const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFFF59E0B),
                              ),
                            )
                          else
                            const Icon(Icons.bolt_rounded, size: 17),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              l10n.isSi
                                  ? 'ඉක්මන් Cash (බිල Print නැතිව)'
                                  : 'Quick Cash (No Bill)',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed:
                        cart.isEmpty ? null : () => _showCheckout(total),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      disabledBackgroundColor: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      elevation: 4,
                      shadowColor: const Color(0xFF10B981).withValues(alpha: 0.4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            l10n.checkout,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white),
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
    );
  }

  double _computeRushGroupsGrandTotal(List<CartItem> liveActiveCart) {
    final rushState = ref.read(rushGroupProvider);
    double sum = 0.0;
    for (int i = 0; i < rushState.entries.length; i++) {
      if (i == rushState.activeIndex) {
        sum += liveActiveCart.fold<double>(0.0, (s, c) => s + c.total);
      } else {
        sum += rushState.entries[i].total;
      }
    }
    return sum;
  }

  void _toggleRushGroupMode() {
    FocusManager.instance.primaryFocus?.unfocus();
    final liveCart = ref.read(cartProvider);
    _isSwitchingRushGroup = true;
    try {
      final itemsToLoad =
          ref.read(rushGroupProvider.notifier).toggleMode(liveCart);
      if (itemsToLoad != null) {
        ref.read(cartProvider.notifier).state = itemsToLoad;
      }
    } finally {
      _isSwitchingRushGroup = false;
    }
  }

  void _selectRushGroup(int newIndex) {
    FocusManager.instance.primaryFocus?.unfocus();
    _isSwitchingRushGroup = true;
    try {
      final itemsToLoad = ref
          .read(rushGroupProvider.notifier)
          .selectGroup(newIndex, ref.read(cartProvider));
      if (itemsToLoad != null) {
        ref.read(cartProvider.notifier).state = itemsToLoad;
      }
    } finally {
      _isSwitchingRushGroup = false;
    }
  }

  /// Serializes Shift / F6 / +Next Quick Bill actions with the barcode scan queue
  /// so a fast scan right before pressing Shift finishes into the previous box
  /// and all scans AFTER Shift reliably land in the newly opened box.
  void _enqueueNewRushGroup() {
    if (_barcodeBuffer.length >= 4 &&
        _lastKeystroke != null &&
        DateTime.now().difference(_lastKeystroke!).inMilliseconds <= 450) {
      final pendingBarcode = _barcodeBuffer.toString().trim();
      _scanCompletionTimer?.cancel();
      _barcodeBuffer.clear();
      _lastKeystroke = null;
      if (pendingBarcode.isNotEmpty) {
        _scanQueue.add(pendingBarcode);
      }
    }

    if (_isProcessingQueue || _scanQueue.isNotEmpty) {
      if (_scanQueue.isEmpty || _scanQueue.last != _kQueueActionNewRushGroup) {
        _scanQueue.add(_kQueueActionNewRushGroup);
      }
      _processScanQueue();
      return;
    }
    _performAddNewRushGroupNow();
  }

  void _performAddNewRushGroupNow() {
    _scanCompletionTimer?.cancel();
    _barcodeBuffer.clear();
    _lastKeystroke = null;
    if (mounted && _searchController.text.isNotEmpty) {
      _searchController.clear();
      if (_searchQuery.isNotEmpty) {
        setState(() => _searchQuery = '');
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();

    bool switchedOrCreated = false;
    _isSwitchingRushGroup = true;
    try {
      switchedOrCreated = ref
          .read(rushGroupProvider.notifier)
          .addNewGroup(ref.read(cartProvider));
      if (switchedOrCreated) {
        ref.read(cartProvider.notifier).clear();
      }
    } finally {
      _isSwitchingRushGroup = false;
    }

    if (switchedOrCreated) {
      PosSoundService.instance.playSuccess();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _rushListScrollCtrl.hasClients) {
          _rushListScrollCtrl.animateTo(
            0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  void _removeRushGroup(int index) {
    _isSwitchingRushGroup = true;
    try {
      final nextItems = ref
          .read(rushGroupProvider.notifier)
          .removeGroup(index, ref.read(cartProvider));
      ref.read(cartProvider.notifier).state = nextItems;
    } finally {
      _isSwitchingRushGroup = false;
    }
  }

  /// Saves each non-empty Rush Group customer entry as its OWN separate Cash
  /// sale (no auto-print), so any individual group's bill can be found in
  /// Sales and reprinted later on demand.
  Future<void> _saveRushGroupsAsSeparateBills({
    bool allowNegativeOverride = false,
  }) async {
    if (_isRushGroupSaving) return;
    ref.read(rushGroupProvider.notifier).syncActiveCart(ref.read(cartProvider));
    final nonEmptyEntries = ref
        .read(rushGroupProvider)
        .entries
        .where((e) => e.items.isNotEmpty)
        .toList()
      ..sort((a, b) => a.customerNumber.compareTo(b.customerNumber));

    if (nonEmptyEntries.isEmpty) return;

    final settings = ref.read(settingsProvider);
    final currentEmp = ref.read(currentEmployeeProvider).value;
    final staffCanOversell = currentEmp != null &&
        currentEmp.role != EmployeeRole.owner &&
        currentEmp.rawPermissions.canSellOutOfStock;
    bool effectiveAllowNegative = allowNegativeOverride ||
        settings.allowNegativeStock ||
        staffCanOversell;

    // Up-front combined stock check across ALL groups before creating any sale,
    // preventing partial saves or duplicate bills when stock is insufficient.
    if (!effectiveAllowNegative) {
      final liveProducts = ref.read(productsProvider).value ?? const <Product>[];
      final liveProductMap = <int, Product>{
        for (final p in liveProducts)
          if (p.id != null) p.id!: p,
      };
      final neededByProduct = <int, double>{};
      final sampleByProduct = <int, Product>{};
      for (final entry in nonEmptyEntries) {
        for (final item in entry.items) {
          final p = item.product;
          if (!item.isQuickItem && p != null && p.id != null && p.type == 'product') {
            final fresh = liveProductMap[p.id!] ?? p;
            neededByProduct[p.id!] = (neededByProduct[p.id!] ?? 0.0) + item.baseQuantity;
            sampleByProduct[p.id!] = fresh;
          }
        }
      }
      final minusItems = <String>[];
      Product? firstMinusProduct;
      for (final mapEntry in neededByProduct.entries) {
        final prod = sampleByProduct[mapEntry.key]!;
        final avail = prod.trackBatches ? prod.calculatedStock : prod.stock;
        final after = avail - mapEntry.value;
        if (after < -0.0001) {
          firstMinusProduct ??= prod;
          minusItems.add(
            '${prod.name}: ${avail.toStringAsFixed(0)} ➔ ${after.toStringAsFixed(0)} ${prod.unit}',
          );
        }
      }
      if (minusItems.isNotEmpty) {
        if (!mounted) return;
        final canEnable =
            currentEmp == null || currentEmp.role == EmployeeRole.owner;
        final action = await OutOfStockPromptDialog.show(
          context,
          productName: firstMinusProduct?.name ?? 'Product',
          currentStock: firstMinusProduct == null
              ? 0
              : (firstMinusProduct.trackBatches
                  ? firstMinusProduct.calculatedStock
                  : firstMinusProduct.stock),
          unit: firstMinusProduct?.unit ?? 'pcs',
          isSi: settings.languageCode == 'si',
          canEnableSetting: canEnable,
          isCheckoutContext: true,
          affectedItemsSummary: minusItems,
        );
        if (action == OutOfStockPromptAction.enableAndProceed) {
          await ref.read(settingsProvider.notifier).setAllowNegativeStock(true);
          effectiveAllowNegative = true;
        } else if (action == OutOfStockPromptAction.allowOnce) {
          effectiveAllowNegative = true;
        } else {
          return;
        }
      }
    }

    if (!mounted) return;
    setState(() => _isRushGroupSaving = true);
    final saleActions = ref.read(saleActionsProvider);
    final createdSales = <Sale>[];
    final savedCustomerNumbers = <int>{};
    double grandTotal = 0.0;

    try {
      for (final entry in nonEmptyEntries) {
        final taxInputs = entry.items
            .map((c) => TaxInputItem(
                  productId: c.itemType == 'product' && !c.isQuickItem
                      ? (c.product?.id ?? 0)
                      : 0,
                  name: c.itemName,
                  quantity: c.pricingQuantity,
                  unitPrice: c.itemPrice,
                  itemDiscount: c.discount,
                  taxStatus: c.taxStatus,
                  customTaxRate: c.customTaxRate,
                ))
            .toList();
        final taxBreakdown = TaxCalculator.calculate(
          items: taxInputs,
          defaultVatRate: settings.defaultVatRate,
          isVatEnabled: settings.isVatEnabled,
          pricingType: settings.vatPricingType,
          billDiscount: 0.0,
        );
        final baseAmount = (taxBreakdown.grossSubtotal - taxBreakdown.totalDiscount)
            .clamp(0.0, double.infinity);
        final serviceCharge = settings.serviceChargeRate > 0
            ? TaxCalculator.round2(baseAmount * (settings.serviceChargeRate / 100))
            : 0.0;
        final netTotal =
            TaxCalculator.round2(taxBreakdown.grandTotal + serviceCharge);

        final noteText = entry.hasCashGiven
            ? 'Quick Bills #${entry.customerNumber} • Paid Rs. ${entry.cashGiven!.toStringAsFixed(0)}'
            : 'Quick Bills #${entry.customerNumber}';

        final createdSale = await saleActions.createSale(
          cartItems: entry.items,
          total: netTotal,
          discount: 0.0,
          tax: taxBreakdown.totalVat,
          serviceCharge: serviceCharge,
          taxableAmount: taxBreakdown.taxableAmount,
          taxExemptAmount: taxBreakdown.exemptAmount,
          taxZeroRatedAmount: taxBreakdown.zeroRatedAmount,
          isVatEnabled: settings.isVatEnabled,
          vatRate: settings.defaultVatRate,
          pricingType: settings.vatPricingType,
          invoiceType: settings.vatInvoiceMode,
          paymentMethod: 'cash',
          notes: noteText,
          allowNegativeStockOverride: effectiveAllowNegative,
          skipInvalidate: true,
        );
        createdSales.add(createdSale);
        savedCustomerNumbers.add(entry.customerNumber);
        grandTotal = TaxCalculator.round2(grandTotal + netTotal);
      }

      saleActions.invalidateAfterSales();

      if (settings.autoOpenCashDrawerOnSaleComplete ||
          settings.autoOpenCashDrawerOnCashStart) {
        CashDrawerService.instance.openCashDrawer(settings);
      }

      SmartIntelligenceService.instance.invalidateBasketCache();
      _isSwitchingRushGroup = true;
      try {
        ref.read(cartProvider.notifier).clear();
        ref.read(rushGroupProvider.notifier).resetAfterSave();
      } finally {
        _isSwitchingRushGroup = false;
      }
      PosSoundService.instance.playSuccess();

      if (mounted) {
        final isSi = settings.languageCode == 'si';
        if (createdSales.length == 1) {
          final groupNo = nonEmptyEntries.first.customerNumber;
          _showBarcodeSnack(
            isSi
                ? '✓ කෙටි බිල #$groupNo සටහන් විය • ${Formatters.currency(grandTotal)} (#${createdSales.first.billNumber})'
                : '✓ Quick Bill #$groupNo saved • ${Formatters.currency(grandTotal)} (#${createdSales.first.billNumber})',
          );
        } else {
          _showBarcodeSnack(
            isSi
                ? '✓ කෙටි බිල් ${createdSales.length}ක් වෙන වෙනම Save වුණා • ${Formatters.currency(grandTotal)} (#${createdSales.first.billNumber} – #${createdSales.last.billNumber})'
                : '✓ ${createdSales.length} separate Quick Bills saved • ${Formatters.currency(grandTotal)} (#${createdSales.first.billNumber} – #${createdSales.last.billNumber})',
          );
        }
      }
    } catch (e) {
      if (createdSales.isNotEmpty) {
        saleActions.invalidateAfterSales();
        for (final savedNo in savedCustomerNumbers) {
          final idx = ref
              .read(rushGroupProvider)
              .entries
              .indexWhere((entry) => entry.customerNumber == savedNo);
          if (idx != -1) {
            _isSwitchingRushGroup = true;
            try {
              final nextItems = ref
                  .read(rushGroupProvider.notifier)
                  .removeGroup(idx, ref.read(cartProvider));
              ref.read(cartProvider.notifier).state = nextItems;
            } finally {
              _isSwitchingRushGroup = false;
            }
          }
        }
      }
      if (mounted) {
        final msg = e.toString();
        final isOutOfStockError = msg.contains('Insufficient stock') ||
            msg.contains('Insufficient batch stock');
        if (isOutOfStockError) {
          final liveSettings = ref.read(settingsProvider);
          final emp = ref.read(currentEmployeeProvider).value;
          final canEnable = emp == null || emp.role == EmployeeRole.owner;
          final remainingEntries = ref
              .read(rushGroupProvider)
              .entries
              .where((entry) => entry.items.isNotEmpty)
              .toList();
          final minusItems = <String>[];
          Product? firstProd;
          for (final entry in remainingEntries) {
            for (final item in entry.items) {
              final p = item.product;
              if (p != null && p.type == 'product') {
                final avail = p.trackBatches ? p.calculatedStock : p.stock;
                final after = avail - item.baseQuantity;
                if (after < -0.0001) {
                  firstProd ??= p;
                  minusItems.add(
                    '${p.name}: ${avail.toStringAsFixed(0)} ➔ ${after.toStringAsFixed(0)} ${p.unit}',
                  );
                }
              }
            }
          }
          final action = await OutOfStockPromptDialog.show(
            context,
            productName: firstProd?.name ?? 'Product',
            currentStock: firstProd == null
                ? 0
                : (firstProd.trackBatches
                    ? firstProd.calculatedStock
                    : firstProd.stock),
            unit: firstProd?.unit ?? 'pcs',
            isSi: liveSettings.languageCode == 'si',
            canEnableSetting: canEnable,
            isCheckoutContext: true,
            affectedItemsSummary: minusItems.isNotEmpty ? minusItems : null,
          );
          if (action == OutOfStockPromptAction.enableAndProceed && mounted) {
            await ref.read(settingsProvider.notifier).setAllowNegativeStock(true);
            setState(() => _isRushGroupSaving = false);
            await _saveRushGroupsAsSeparateBills(allowNegativeOverride: true);
            return;
          } else if (action == OutOfStockPromptAction.allowOnce && mounted) {
            setState(() => _isRushGroupSaving = false);
            await _saveRushGroupsAsSeparateBills(allowNegativeOverride: true);
            return;
          }
        } else {
          _showBarcodeSnack('Error saving group bill: $e', isError: true);
        }
      }
    } finally {
      if (mounted) setState(() => _isRushGroupSaving = false);
    }
  }

  /// 1-Tap Express Cash completion for fast small sales (toffees, ice cream, etc.):
  /// Saves sale as exact Cash, awards loyalty points if customer selected, opens
  /// cash drawer, clears cart, and skips the receipt preview/print popup entirely.
  Future<void> _completeQuickCashNoBill({
    required List<CartItem> cartItems,
    required Customer? customer,
    required TaxBreakdown taxBreakdown,
    required double netTotal,
  }) async {
    if (_isQuickCashProcessing || cartItems.isEmpty) return;
    setState(() => _isQuickCashProcessing = true);

    try {
      final settings = ref.read(settingsProvider);
      final saleActions = ref.read(saleActionsProvider);
      final createdSale = await saleActions.createSale(
        cartItems: List<CartItem>.from(cartItems),
        total: netTotal,
        discount: 0.0,
        paymentMethod: 'cash',
        customerId: customer?.id,
        customerName: customer?.name,
        customerPhone: customer?.phone,
        taxableAmount: taxBreakdown.taxableAmount,
        taxExemptAmount: taxBreakdown.exemptAmount,
        taxZeroRatedAmount: taxBreakdown.zeroRatedAmount,
        tax: taxBreakdown.totalVat,
        isVatEnabled: settings.isVatEnabled,
        vatRate: settings.defaultVatRate,
        pricingType: settings.vatPricingType,
        invoiceType: settings.vatInvoiceMode,
      );

      if (customer?.id != null) {
        await LoyaltyPointsService.instance.recordSaleLoyalty(
          customerId: customer!.id!,
          netSaleTotal: netTotal,
          redeemedPoints: 0,
        );
      }

      if (settings.autoOpenCashDrawerOnSaleComplete ||
          settings.autoOpenCashDrawerOnCashStart) {
        CashDrawerService.instance.openCashDrawer(settings);
      }

      SmartIntelligenceService.instance.invalidateBasketCache();
      ref.read(cartProvider.notifier).clear();
      ref.read(selectedCustomerProvider.notifier).state = null;
      PosSoundService.instance.playSuccess();

      if (mounted) {
        final isSi = settings.languageCode == 'si';
        _showBarcodeSnack(
          isSi
              ? '⚡ ${Formatters.currency(netTotal)} Cash සම්පූර්ණයි! (බිල #${createdSale.billNumber})'
              : '⚡ Quick Cash ${Formatters.currency(netTotal)} completed! (#${createdSale.billNumber})',
        );
      }
    } catch (e) {
      if (mounted) {
        _showBarcodeSnack('Error completing quick cash: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _isQuickCashProcessing = false);
    }
  }

  void _showCheckout(double total) {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) return;
    final currentEmployee = ref.read(currentEmployeeProvider).valueOrNull;
    final selectedCustomer = ref.read(selectedCustomerProvider);

    showDialog(
      context: context,
      builder: (ctx) => _DesktopCheckoutDialog(
        total: total,
        cartItems: List.from(cart),
        customer: selectedCustomer,
        employee: currentEmployee,
      ),
    );
  }

  // ─── Cashier Management Panel ──────────────────────────────────────────────

  Widget _buildCashierPanel(bool isDark) {
    final employeesAsync = ref.watch(employeeListProvider);
    final panelBg = isDark ? const Color(0xFF0F1929) : const Color(0xFFF8FAFC);
    final borderColor = isDark ? Colors.white10 : const Color(0xFFE2E8F0);
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return Container(
      decoration: BoxDecoration(
        color: panelBg,
        border: Border(left: BorderSide(color: borderColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 12),
            child: Row(
              children: [
                const Icon(Icons.group_rounded,
                    color: AppTheme.primaryBlue, size: 20),
                const SizedBox(width: 8),
                Text('Cashier Management',
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: textColor)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close,
                      color: Colors.white38, size: 18),
                  onPressed: () =>
                      setState(() => _showCashierPanel = false),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ElevatedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const AddEmployeeScreen()),
              ),
              icon: const Icon(Icons.person_add_rounded, size: 16),
              label: Text('Add New Cashier',
                  style: GoogleFonts.inter(fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 40),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(color: Colors.white10, height: 1),
          Expanded(
            child: employeesAsync.when(
              data: (employees) => ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: employees.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(height: 8),
                itemBuilder: (_, i) =>
                    _CashierTile(employee: employees[i], isDark: isDark),
              ),
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                  child: Text('Error',
                      style: GoogleFonts.inter(color: Colors.red))),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Sub-widgets ──────────────────────────────────────────────────────────────

({double remaining, String label, String status}) _liveRemainingStock(
    WidgetRef ref, Product product) {
  if (product.type != 'product') {
    return (remaining: 0, label: product.formattedStock, status: product.stockStatus);
  }
  final cart = ref.watch(cartProvider);
  double inCartBase = 0.0;
  for (final c in cart) {
    if (c.product?.id != null && c.product!.id == product.id) {
      inCartBase += c.baseQuantity;
    }
  }
  final remaining = (product.calculatedStock - inCartBase).clamp(0.0, double.infinity);
  final cleanNum = remaining == remaining.roundToDouble()
      ? remaining.toInt().toString()
      : double.parse(remaining.toStringAsFixed(3)).toString();
  final label = '$cleanNum ${product.unit}';
  final status = remaining <= 0
      ? 'Out of Stock'
      : (remaining < product.minStock ? 'Low Stock' : 'In Stock');
  return (remaining: remaining, label: label, status: status);
}

class _TopBarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isActive;
  final bool isDark;
  final Color? accentColor;

  const _TopBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.isActive = false,
    this.isDark = true,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveAccent = accentColor ?? (isActive ? const Color(0xFF3B82F6) : const Color(0xFF10B981));
    final bg = isActive
        ? effectiveAccent.withValues(alpha: 0.18)
        : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9));
    final fg = isActive
        ? effectiveAccent
        : (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF334155));
    final border = isActive
        ? effectiveAccent.withValues(alpha: 0.6)
        : (isDark ? Colors.white10 : const Color(0xFFE2E8F0));

    return HoverHighlight(
      builder: (context, isHovered) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: isHovered && !isActive
                ? effectiveAccent.withValues(alpha: 0.14)
                : bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isHovered
                  ? effectiveAccent.withValues(alpha: 0.65)
                  : border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: isHovered ? effectiveAccent : fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBarIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isActive;
  final bool isDark;
  final Color? accentColor;

  const _TopBarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isActive = false,
    this.isDark = true,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveAccent = accentColor ?? (isActive ? const Color(0xFF3B82F6) : const Color(0xFF10B981));
    final bg = isActive
        ? effectiveAccent.withValues(alpha: 0.18)
        : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9));
    final fg = isActive
        ? effectiveAccent
        : (accentColor ?? (isDark ? const Color(0xFFF1F5F9) : const Color(0xFF334155)));
    final border = isActive
        ? effectiveAccent.withValues(alpha: 0.6)
        : (isDark ? Colors.white10 : const Color(0xFFE2E8F0));

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          child: Icon(icon, size: 17, color: fg),
        ),
      ),
    );
  }
}

// ─── "More" Overflow Menu for Desktop Top Bar ─────────────────────────────────
// Shows all features the mobile app exposes, gated by permissions.

class _MoreMenuButton extends ConsumerWidget {
  final Employee? employee;
  final bool isOwner;
  final bool canViewReports;
  final bool canManageStock;
  final bool canManageEmployees;
  final bool canDeleteBill;
  final BusinessModules modules;
  final bool isDark;

  const _MoreMenuButton({
    required this.employee,
    required this.isOwner,
    required this.canViewReports,
    required this.canManageStock,
    required this.canManageEmployees,
    required this.canDeleteBill,
    required this.modules,
    this.isDark = true,
  });

  void _push(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Build the list of menu items based on permissions & enabled modules
    final List<PopupMenuEntry<String>> items = [];

    void addItem(String value, IconData icon, String label, Color color) {
      items.add(PopupMenuItem<String>(
        value: value,
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(width: 10),
            Text(label,
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black87)),
          ],
        ),
      ));
    }

    void addDivider() {
      if (items.isNotEmpty && items.last is! PopupMenuDivider) {
        items.add(const PopupMenuDivider());
      }
    }

    // ── SALES & BILLING ──
    addItem('bill_history', Icons.receipt_long_rounded, 'Bill History', AppTheme.primaryBlue);
    if (canDeleteBill) {
      addItem('returns', Icons.assignment_return_rounded, 'Returns / Refunds', AppTheme.errorRed);
    }

    // ── INVENTORY ──
    addItem('new_product', Icons.add_circle_outline_rounded, 'Add New Product (F3)', AppTheme.primaryGreen);
    if (canManageStock && modules.enableProducts) {
      addItem('discounts', Icons.local_offer_rounded, 'Discounts', AppTheme.primaryBlue);
      addItem('purchases', Icons.shopping_bag_rounded, 'Purchases', AppTheme.primaryGreen);
      addItem('suppliers', Icons.business_rounded, 'Suppliers', const Color(0xFF64748B));
    }

    // ── REPORTS & FINANCE ──
    if (canViewReports) {
      addItem('vat_report', Icons.receipt_long_rounded, 'VAT / Tax Report', const Color(0xFF6366F1));
      addItem('expenses', Icons.money_off_rounded, 'Expenses', AppTheme.errorRed);
    }

    // ── SERVICES & APPOINTMENTS ──
    if (modules.enableServices && canManageStock) {
      addDivider();
      addItem('services', Icons.spa_rounded, 'Services', AppTheme.primaryGreen);
    }
    if (modules.enableAppointments) {
      if (items.isNotEmpty && items.last is! PopupMenuDivider) addDivider();
      addItem('appointments', Icons.calendar_month_rounded, 'Appointments', AppTheme.primaryPurple);
    }

    // ── CUSTOM ORDERS ──
    if (modules.enableCustomOrders) {
      if (items.isNotEmpty && items.last is! PopupMenuDivider) addDivider();
      addItem('orders', Icons.assignment_rounded, 'Custom Orders', AppTheme.errorRed);
    }

    // ── MANAGEMENT ──
    addDivider();
    if (canManageEmployees) {
      addItem('employees', Icons.people_outline_rounded, 'Manage Employees', AppTheme.primaryPurple);
    }
    addItem('home', Icons.dashboard_customize_rounded, 'Store Dashboard / All Modules', AppTheme.primaryGreen);
    addItem('ai', Icons.auto_awesome_rounded, 'AI Assistant', AppTheme.primaryGreen);
    addItem('theme', isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, isDark ? 'Light Mode' : 'Dark Mode', isDark ? Colors.amber : Colors.indigo);
    addItem('settings', Icons.settings_rounded, 'Settings', Colors.grey);

    if (items.isEmpty) return const SizedBox.shrink();

    final menuBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final btnBg = isDark ? Colors.white10 : const Color(0xFFF1F5F9);
    final btnFg = isDark ? Colors.white54 : const Color(0xFF475569);
    final border = isDark ? Colors.transparent : const Color(0xFFCBD5E1);

    return PopupMenuButton<String>(
      tooltip: 'More Features',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: menuBg,
      shadowColor: Colors.black54,
      elevation: 8,
      itemBuilder: (_) => items,
      onSelected: (value) {
        switch (value) {
          case 'home':
            ref.read(desktopNavIndexProvider.notifier).state = 1;
            break;
          case 'bill_history':
            ref.read(desktopNavIndexProvider.notifier).state = 3;
            break;
          case 'new_product':
            _push(context, const AddProductScreen());
            break;
          case 'returns':
            QuickReturnExchangeDialog.show(context);
            break;
          case 'discounts':
            _push(context, const DiscountListScreen());
            break;
          case 'purchases':
            _push(context, const PurchaseManagementScreen());
            break;
          case 'suppliers':
            ref.read(desktopNavIndexProvider.notifier).state = 5;
            break;
          case 'vat_report':
            _push(context, const VatReportScreen());
            break;
          case 'expenses':
            ref.read(desktopNavIndexProvider.notifier).state = 6;
            break;
          case 'services':
            _push(context, const ServicesListScreen());
            break;
          case 'appointments':
            _push(context, const AppointmentsCalendarScreen());
            break;
          case 'orders':
            _push(context, const OrdersBoardScreen());
            break;
          case 'employees':
            _push(context, const EmployeeListScreen());
            break;
          case 'ai':
            _push(context, const AIAssistantScreen());
            break;
          case 'theme':
            ref.read(settingsProvider.notifier).updateDarkMode(!isDark);
            break;
          case 'settings':
            ref.read(desktopNavIndexProvider.notifier).state = 7;
            break;
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: btnBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.grid_view_rounded, size: 16, color: btnFg),
            const SizedBox(width: 5),
            Text('More', style: GoogleFonts.inter(fontSize: 13, color: btnFg)),
            const SizedBox(width: 3),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: btnFg),
          ],
        ),
      ),
    );
  }
}



void _showProductActionSheet(BuildContext context, WidgetRef ref, Product product, bool isDark) {
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (_) => Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black12,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          if (product.id != null)
            Consumer(
              builder: (context, tileRef, _) {
                final isPinned = tileRef.watch(pinnedProductsProvider).contains(product.id);
                return ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (isPinned ? Colors.amber : AppTheme.primaryGreen).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      color: isPinned ? Colors.amber : AppTheme.primaryGreen,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    isPinned ? 'Remove from Quick Products' : 'Add to Quick Products',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  subtitle: Text(
                    isPinned
                        ? 'Pinned in POS Quick Products strip'
                        : 'Pin this item to POS Quick Products strip',
                    style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54),
                  ),
                  onTap: () {
                    tileRef.read(pinnedProductsProvider.notifier).togglePin(product.id!);
                    Navigator.pop(context);
                  },
                );
              },
            ),
          ListTile(
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.add_box_rounded, color: Color(0xFF10B981), size: 20),
            ),
            title: Text('Add Stock / Receive Delivery', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, color: isDark ? Colors.white : const Color(0xFF0F172A))),
            subtitle: Text('Receive wholesale bags (50kg), direct units, or packaged shipments', style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54)),
            onTap: () {
              Navigator.pop(context);
              AddStockDialog.show(context, product: product, isDark: isDark);
            },
          ),
          if (product.id != null)
            Consumer(
              builder: (context, tileRef, _) {
                final isPinned = tileRef.watch(pinnedProductsProvider).contains(product.id);
                return ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (isPinned ? Colors.amber : AppTheme.primaryGreen).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      color: isPinned ? Colors.amber : AppTheme.primaryGreen,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    isPinned ? 'Remove from Quick Products' : 'Add to Quick Products',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  subtitle: Text(
                    isPinned
                        ? 'Pinned in POS Quick Products strip'
                        : 'Pin this item to POS Quick Products strip',
                    style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54),
                  ),
                  onTap: () {
                    tileRef.read(pinnedProductsProvider.notifier).togglePin(product.id!);
                    Navigator.pop(context);
                  },
                );
              },
            ),
          ListTile(
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.bolt_rounded, color: Colors.amber, size: 20),
            ),
            title: Text('Quick Price & Stock Update', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, color: isDark ? Colors.white : const Color(0xFF0F172A))),
            subtitle: Text('Instantly update price, cost price, and stock levels', style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54)),
            onTap: () {
              Navigator.pop(context);
              showDialog(
                context: context,
                builder: (_) => _QuickStockPriceDialog(product: product, isDark: isDark),
              );
            },
          ),
          if (product.id != null)
            Consumer(
              builder: (context, tileRef, _) {
                final isPinned = tileRef.watch(pinnedProductsProvider).contains(product.id);
                return ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (isPinned ? Colors.amber : AppTheme.primaryGreen).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      color: isPinned ? Colors.amber : AppTheme.primaryGreen,
                      size: 20,
                    ),
                  ),
                  title: Text(
                    isPinned ? 'Remove from Quick Products' : 'Add to Quick Products',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  subtitle: Text(
                    isPinned
                        ? 'Pinned in POS Quick Products strip'
                        : 'Pin this item to POS Quick Products strip',
                    style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54),
                  ),
                  onTap: () {
                    tileRef.read(pinnedProductsProvider.notifier).togglePin(product.id!);
                    Navigator.pop(context);
                  },
                );
              },
            ),
          ListTile(
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.edit_note_rounded, color: AppTheme.primaryBlue, size: 20),
            ),
            title: Text('Full Edit Product Details', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, color: isDark ? Colors.white : const Color(0xFF0F172A))),
            subtitle: Text('Edit Sinhala name, barcodes, categories & supplier', style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54)),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => AddProductScreen(product: product)));
            },
          ),
          if (product.trackBatches)
            ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  CategoryIconUtil.getIconForCategory(product.category),
                  color: CategoryIconUtil.getColorForCategory(product.category),
                  size: 20,
                ),
              ),
              title: Text('Add / Manage Batches', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700, color: isDark ? Colors.white : const Color(0xFF0F172A))),
              subtitle: Text('Add expiry dates and batch lot tracking', style: GoogleFonts.inter(fontSize: 12, color: isDark ? Colors.white54 : Colors.black54)),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => AddBatchScreen(product: product)));
              },
            ),
        ],
      ),
    ),
  );
}

class _ProductTile extends ConsumerWidget {
  final Product product;
  final VoidCallback onTap;
  final bool isDark;

  const _ProductTile({
    super.key,
    required this.product,
    required this.onTap,
    this.isDark = true,
  });

  void _showActionSheet(BuildContext context, WidgetRef ref) {
    _showProductActionSheet(context, ref, product, isDark);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasImage = product.imageUrl != null && product.imageUrl!.trim().isNotEmpty;
    final tileBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    final secondaryName = product.nameSinhala?.isNotEmpty == true && product.nameSinhala != product.name
        ? product.nameSinhala!
        : (product.nameEnglish?.isNotEmpty == true && product.nameEnglish != product.name
            ? product.nameEnglish!
            : null);

    final isMulti = product.hasMultipleSellingModes;
    final liveStock = _liveRemainingStock(ref, product);
    final isOutOfStock = product.type == 'product' && liveStock.remaining <= 0;

    return Tooltip(
      message: isOutOfStock
          ? 'තොග ඉවරයි (0) — Click කර Stock දමා බිලට ගන්න'
          : product.sinhalaOrName,
      waitDuration: const Duration(milliseconds: 450),
      child: Opacity(
        opacity: isOutOfStock ? 0.56 : 1.0,
        child: HoverHighlight(
          hoverScale: 1.015,
          builder: (context, isHovered) => InkWell(
          onTap: onTap,
          onSecondaryTap: () {
            showDialog(
              context: context,
              builder: (_) => _QuickStockPriceDialog(product: product, isDark: isDark),
            );
          },
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              color: isHovered
                  ? (isDark ? const Color(0xFF263449) : const Color(0xFFF8FAFC))
                  : tileBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isHovered
                    ? AppTheme.primaryGreen.withValues(alpha: 0.7)
                    : (isOutOfStock
                        ? Colors.redAccent.withValues(alpha: 0.45)
                        : borderColor),
                width: isHovered ? 1.5 : 1.2,
              ),
          boxShadow: [
            BoxShadow(
              color: isHovered
                  ? AppTheme.primaryGreen.withValues(alpha: isDark ? 0.16 : 0.12)
                  : Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
              blurRadius: isHovered ? 14 : 8,
              offset: Offset(0, isHovered ? 5 : 3),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Image container with stock badge & quick edit overlay
            Expanded(
              flex: 3,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: hasImage
                        ? CachedProductImage(
                            imageUrl: product.imageUrl!,
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.cover,
                            category: product.category,
                            productName: product.name,
                            placeholder: CategoryProductImage(
                              category: product.category,
                              productName: product.name,
                              isDark: isDark,
                            ),
                          )
                        : CategoryProductImage(
                            category: product.category,
                            productName: product.name,
                            isDark: isDark,
                          ),
                  ),
                  // Clickable stock badge
                  Positioned(
                    top: 6,
                    left: 6,
                    child: InkWell(
                      onTap: () => AddStockDialog.show(context, product: product, isDark: isDark),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A).withValues(alpha: 0.82),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppTheme.stockStatusColor(liveStock.status).withValues(alpha: 0.5),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: AppTheme.stockStatusColor(liveStock.status),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              liveStock.label,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10.5,
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(Icons.add_rounded, color: AppTheme.stockStatusColor(liveStock.status), size: 12),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Multi mode pill
                  if (isMulti)
                    Positioned(
                      bottom: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          PosL10n.of(ref.watch(settingsProvider).languageCode).multiModeBadge,
                          style: GoogleFonts.notoSansSinhala(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    ),
                  // More action button
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _showActionSheet(context, ref),
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 15),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    product.sinhalaOrName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: titleColor,
                    ),
                  ),
                  if (secondaryName != null)
                    Text(
                      secondaryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          Formatters.currency(product.price),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            color: const Color(0xFF10B981),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '/ ${product.unit}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
        ),
        ),
      ),
    );
  }
}

class _ProductListRow extends ConsumerWidget {
  final Product product;
  final bool isDark;
  final VoidCallback onTap;

  const _ProductListRow({
    required this.product,
    this.isDark = true,
    required this.onTap,
  });

  void _showActionSheet(BuildContext context, WidgetRef ref) {
    _showProductActionSheet(context, ref, product, isDark);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tileBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final subColor = isDark ? Colors.white54 : const Color(0xFF64748B);
    final hasImage = product.imageUrl != null && product.imageUrl!.trim().isNotEmpty;

    final secondaryName = product.nameSinhala?.isNotEmpty == true && product.nameSinhala != product.name
        ? product.nameSinhala!
        : (product.nameEnglish?.isNotEmpty == true && product.nameEnglish != product.name
            ? product.nameEnglish!
            : null);

    final isMulti = product.hasMultipleSellingModes;
    final liveStock = _liveRemainingStock(ref, product);
    final isOutOfStock = product.type == 'product' && liveStock.remaining <= 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 520;
        final isVeryCompact = constraints.maxWidth < 340;
        final isNarrowTile = constraints.maxWidth < 310;

        return Tooltip(
          message: isOutOfStock
              ? 'තොග ඉවරයි (0) — Click කර Stock දමා බිලට ගන්න'
              : product.sinhalaOrName,
          waitDuration: const Duration(milliseconds: 450),
          child: Opacity(
            opacity: isOutOfStock ? 0.56 : 1.0,
            child: HoverHighlight(
              builder: (context, isHovered) => InkWell(
              onTap: onTap,
              onLongPress: () => _showActionSheet(context, ref),
              onSecondaryTap: () {
                showDialog(
                  context: context,
                  builder: (_) => _QuickStockPriceDialog(product: product, isDark: isDark),
                );
              },
              borderRadius: BorderRadius.circular(12),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 10, vertical: 7),
                decoration: BoxDecoration(
                  color: isHovered
                      ? (isDark ? const Color(0xFF263449) : const Color(0xFFF8FAFC))
                      : tileBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isHovered
                        ? AppTheme.primaryGreen.withValues(alpha: 0.7)
                        : (isOutOfStock
                            ? Colors.redAccent.withValues(alpha: 0.45)
                            : borderColor),
                    width: isHovered ? 1.4 : 1.1,
                  ),
              boxShadow: [
                BoxShadow(
                  color: isHovered
                      ? AppTheme.primaryGreen.withValues(alpha: isDark ? 0.14 : 0.10)
                      : Colors.black.withValues(alpha: isDark ? 0.15 : 0.03),
                  blurRadius: isHovered ? 10 : 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                // Thumbnail Image with Category fallback
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                    height: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                    child: hasImage
                        ? CachedProductImage(
                            imageUrl: product.imageUrl!,
                            width: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                            height: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                            fit: BoxFit.cover,
                            category: product.category,
                            productName: product.name,
                            placeholder: CategoryProductImage(
                              category: product.category,
                              productName: product.name,
                              width: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                              height: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                              showLabel: false,
                              isDark: isDark,
                            ),
                          )
                        : CategoryProductImage(
                            category: product.category,
                            productName: product.name,
                            width: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                            height: isVeryCompact ? 38 : (isCompact ? 42 : 48),
                            showLabel: false,
                            isDark: isDark,
                          ),
                  ),
                ),
                const SizedBox(width: 8),

                // Product Details
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              product.sinhalaOrName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: isCompact ? 12.5 : 13,
                                fontWeight: FontWeight.bold,
                                color: titleColor,
                              ),
                            ),
                          ),
                          if (isMulti) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
                              ),
                              child: Text(
                                PosL10n.of(ref.watch(settingsProvider).languageCode).multiModeBadge,
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF10B981),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      if (isNarrowTile)
                        Row(
                          children: [
                            InkWell(
                              onTap: () => AddStockDialog.show(context, product: product, isDark: isDark),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppTheme.stockStatusColor(liveStock.status).withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: AppTheme.stockStatusColor(liveStock.status),
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      liveStock.label,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  Formatters.currency(product.price),
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                    color: const Color(0xFF10B981),
                                  ),
                                ),
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => _showActionSheet(context, ref),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Icon(Icons.more_vert_rounded, color: subColor, size: 15),
                              ),
                            ),
                          ],
                        )
                      else
                      Row(
                        children: [
                          if (product.category != null && product.category!.isNotEmpty)
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: CategoryIconUtil.getColorForCategory(product.category).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  context.getLocalizedCategory(product.category!),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    color: CategoryIconUtil.getColorForCategory(product.category),
                                  ),
                                ),
                              ),
                            ),
                          if (secondaryName != null && !isCompact) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                secondaryName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: subColor,
                                ),
                              ),
                            ),
                          ],
                          if (product.baseBarcode?.isNotEmpty == true && constraints.maxWidth > 580) ...[
                            const SizedBox(width: 6),
                            Icon(Icons.qr_code_2_rounded, size: 11, color: subColor),
                            const SizedBox(width: 2),
                            Text(
                              product.baseBarcode!,
                              style: GoogleFonts.robotoMono(fontSize: 9.5, color: subColor),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isNarrowTile) ...[
                const SizedBox(width: 8),

                // Clickable Stock Badge
                InkWell(
                  onTap: () => AddStockDialog.show(context, product: product, isDark: isDark),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: isCompact ? 5 : 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: AppTheme.stockStatusColor(liveStock.status).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.stockStatusColor(liveStock.status),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          liveStock.label,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white70 : const Color(0xFF334155),
                          ),
                        ),
                        if (!isCompact) ...[
                          const SizedBox(width: 2),
                          Icon(Icons.add_rounded, color: AppTheme.stockStatusColor(liveStock.status), size: 12),
                        ],
                      ],
                    ),
                  ),
                ),
                SizedBox(width: isCompact ? 6 : 12),

                // Price & Unit
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      Formatters.currency(product.price),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: isCompact ? 12.5 : 13.5,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF10B981),
                      ),
                    ),
                    Text(
                      '/ ${product.unit}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: subColor,
                      ),
                    ),
                  ],
                ),
                if (!isCompact) ...[
                  const SizedBox(width: 6),
                  // Quick Add Action Icon
                  Material(
                    color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.2 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: onTap,
                      child: const Padding(
                        padding: EdgeInsets.all(5),
                        child: Icon(Icons.add_shopping_cart_rounded, color: Color(0xFF10B981), size: 15),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 2),

                // Options Action Icon
                Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _showActionSheet(context, ref),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.more_vert_rounded, color: subColor, size: 16),
                    ),
                  ),
                ),
                ],
              ],
            ),
          ),
        ),
          ),
          ),
        );
      },
    );
  }
}

class _CartItemTile extends ConsumerWidget {
  final CartItem item;
  final int index;
  final bool isDark;
  final bool compact;

  const _CartItemTile({
    required this.item,
    required this.index,
    this.isDark = true,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final qtyColor = isDark ? Colors.white : const Color(0xFF0F172A);

    final imageUrl = item.product?.imageUrl;
    final hasImage = imageUrl != null && imageUrl.trim().isNotEmpty;
    final imgBg = isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9);
    final iconColor = isDark ? Colors.white24 : const Color(0xFF94A3B8);

    return Row(
      children: [
        // Row Index Number
        Container(
          width: compact ? 18 : 22,
          height: compact ? 18 : 22,
          margin: EdgeInsets.only(right: compact ? 4 : 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFFE2E8F0),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${index + 1}',
            style: GoogleFonts.inter(
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white70 : const Color(0xFF334155),
            ),
          ),
        ),
        // Product Thumbnail Image
        if (!compact)
          Container(
            width: 44,
            height: 44,
            margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            color: imgBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: hasImage
                ? CachedProductImage(
                    imageUrl: imageUrl,
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    category: item.product?.category,
                    productName: item.itemName,
                    placeholder: CategoryProductImage(
                      category: item.product?.category,
                      productName: item.itemName,
                      width: 44,
                      height: 44,
                      showLabel: false,
                      isDark: isDark,
                    ),
                  )
                : (item.itemType == 'service'
                    ? Container(
                        color: imgBg,
                        child: Icon(Icons.build_rounded, color: iconColor, size: 20),
                      )
                    : (item.isQuickItem
                        ? Container(
                            color: imgBg,
                            child: Icon(Icons.flash_on_rounded, color: iconColor, size: 20),
                          )
                        : CategoryProductImage(
                            category: item.product?.category,
                            productName: item.itemName,
                            width: 44,
                            height: 44,
                            showLabel: false,
                            isDark: isDark,
                          ))),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.itemName,
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: titleColor),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 2,
                children: [
                  Text(
                    Formatters.currency(item.total),
                    style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppTheme.primaryGreen,
                        fontWeight: FontWeight.w700),
                  ),
                  if (item.discount > 0)
                    Text(
                      Formatters.currency(item.subtotal),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                        decoration: TextDecoration.lineThrough,
                        decorationColor: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                      ),
                    ),
                  Text(
                    '(${Formatters.currency(item.itemPrice)}/${item.productBaseUnit})',
                    style: GoogleFonts.inter(
                        fontSize: 10,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // Discount badge or Add discount button
              if (item.discount > 0)
                InkWell(
                  onTap: () => CartItemDiscountDialog.show(
                    context,
                    item: item,
                    index: index,
                    isDark: isDark,
                  ),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.amber.withValues(alpha: isDark ? 0.45 : 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.local_offer_rounded, size: 10, color: Colors.amber),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            '-${Formatters.currency(item.discount)}${item.discountPercent > 0 ? " (${item.discountPercent.toStringAsFixed(item.discountPercent == item.discountPercent.round() ? 0 : 1)}%)" : ""}',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.amberAccent : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(Icons.edit_rounded, size: 9, color: isDark ? Colors.amberAccent : const Color(0xFFB45309)),
                      ],
                    ),
                  ),
                )
              else
                InkWell(
                  onTap: () => CartItemDiscountDialog.show(
                    context,
                    item: item,
                    index: index,
                    isDark: isDark,
                  ),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isDark ? Colors.white10 : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.local_offer_outlined, size: 10, color: isDark ? Colors.white54 : const Color(0xFF64748B)),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            '+ % Disc',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: GoogleFonts.inter(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white60 : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _QtyButton(
              icon: Icons.remove,
              isDark: isDark,
              onTap: () => ref
                  .read(cartProvider.notifier)
                  .decrementQuantity(index: index),
            ),
            InkWell(
              onTap: () => CartQuantityEditDialog.show(
                context,
                item: item,
                index: index,
                isDark: isDark,
              ),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark
                        ? Colors.white12
                        : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Text(
                  item.formattedQuantity,
                  style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: qtyColor),
                ),
              ),
            ),
            _QtyButton(
              icon: Icons.add,
              isDark: isDark,
              enabled: ref.read(cartProvider.notifier).canIncrementIndex(index),
              onTap: () => ref
                  .read(cartProvider.notifier)
                  .incrementQuantity(index: index),
            ),
            const SizedBox(width: 3),
            Tooltip(
              message: PosL10n.of(ref.watch(settingsProvider).languageCode).isSi
                  ? 'මෙම භාණ්ඩය ඉවත් කරන්න'
                  : 'Remove item',
              child: InkWell(
                onTap: () => ref
                    .read(cartProvider.notifier)
                    .removeItem(index: index),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: isDark ? 0.16 : 0.10),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: Colors.redAccent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _QtyButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool isDark;
  final bool enabled;

  const _QtyButton({
    required this.icon,
    required this.onTap,
    this.isDark = true,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? Colors.white10 : const Color(0xFFF1F5F9);
    final fg = isDark ? Colors.white70 : const Color(0xFF475569);
    final border = isDark ? Colors.transparent : const Color(0xFFCBD5E1);

    return Opacity(
      opacity: enabled ? 1.0 : 0.35,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border),
          ),
          child: Icon(icon, size: 14, color: fg),
        ),
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isTotal;
  final bool isDark;
  final Color? color;

  const _TotalRow({
    required this.label,
    required this.value,
    this.isTotal = false,
    this.isDark = true,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = isTotal
        ? (isDark ? Colors.white : const Color(0xFF0F172A))
        : (color != null ? color! : (isDark ? Colors.white60 : const Color(0xFF64748B)));
    final valueColor = color ??
        (isTotal
            ? AppTheme.primaryGreen
            : (isDark ? Colors.white70 : const Color(0xFF334155)));

    return Row(
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: isTotal ? 15 : 13,
            fontWeight: isTotal ? FontWeight.w700 : FontWeight.normal,
            color: labelColor,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: isTotal ? 18 : 13,
            fontWeight: isTotal ? FontWeight.w800 : FontWeight.w500,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _CashierTile extends StatelessWidget {
  final Employee employee;
  final bool isDark;

  const _CashierTile({
    required this.employee,
    this.isDark = true,
  });

  @override
  Widget build(BuildContext context) {
    final isOwner = employee.rawRole == EmployeeRole.owner;
    final tileBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0);
    final nameColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark ? Colors.white38 : const Color(0xFF64748B);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tileBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isOwner
                  ? AppTheme.primaryBlue.withValues(alpha: 0.2)
                  : AppTheme.primaryPurple.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isOwner
                  ? Icons.admin_panel_settings_rounded
                  : Icons.person_rounded,
              color: isOwner
                  ? AppTheme.primaryBlue
                  : AppTheme.primaryPurple,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(employee.name,
                    style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: nameColor)),
                Text(isOwner ? 'Owner' : 'Cashier',
                    style: GoogleFonts.inter(
                        fontSize: 11, color: subColor)),
              ],
            ),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color:
                  employee.status == EmployeeStatus.active
                      ? AppTheme.primaryGreen.withValues(alpha: 0.15)
                      : Colors.red.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              employee.status == EmployeeStatus.active ? 'Active' : 'Off',
              style: GoogleFonts.inter(
                  fontSize: 11,
                  color: employee.status == EmployeeStatus.active
                      ? AppTheme.primaryGreen
                      : Colors.red,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Checkout Dialog & Post-Sale Actions ─────────────────────────────────────

List<Map<String, dynamic>> _mapCartItemsForCustomerDisplay(List<CartItem> cart) {
  return cart
      .map((c) => {
            'name': c.itemName,
            'qty': c.formattedQuantity,
            'unitPrice': c.itemPrice,
            'grossTotal': c.subtotal,
            'discount': c.discount,
            'discountPercent': c.discountPercent,
            'total': c.total,
          })
      .toList();
}

class _DesktopCheckoutDialog extends ConsumerStatefulWidget {
  final double total;
  final List<CartItem> cartItems;
  final Customer? customer;
  final Employee? employee;

  const _DesktopCheckoutDialog({
    super.key,
    required this.total,
    required this.cartItems,
    required this.customer,
    required this.employee,
  });

  @override
  ConsumerState<_DesktopCheckoutDialog> createState() => _DesktopCheckoutDialogState();
}

class _DesktopCheckoutDialogState extends ConsumerState<_DesktopCheckoutDialog> {
  String _paymentMethod = 'cash'; // 'cash', 'card', 'credit', 'other'
  late String _invoiceType;
  final _cashController = TextEditingController();
  final _cashFocusNode = FocusNode();
  final _discountController = TextEditingController();
  final _customerTinController = TextEditingController();
  final _customerVatController = TextEditingController();
  bool _isProcessing = false;
  bool _drawerOpenedForSale = false;
  bool _saleCompleted = false;
  int _customerLoyaltyPoints = 0;
  int _redeemedPoints = 0;
  late String _shopName;
  late TaxBreakdown _initialCartBreakdown;
  Timer? _cashDrawerDebounce;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _shopName = settings.shopName;
    _invoiceType = settings.vatInvoiceMode;
    final initialBreakdown = _getTaxBreakdown();
    _initialCartBreakdown = initialBreakdown;
    _cashController.text = _formatExactAmount(initialBreakdown.grandTotal);
    if (widget.customer?.id != null) {
      LoyaltyPointsService.instance.getPoints(widget.customer!.id!).then((pts) {
        if (mounted) setState(() => _customerLoyaltyPoints = pts);
      });
    }
    // Automatically eject cash drawer on desktop when starting cash payment (at most once per sale)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _pushCustomerDisplayUpdate();
        if (_paymentMethod == 'cash' &&
            settings.autoOpenCashDrawerOnCashStart &&
            !_drawerOpenedForSale) {
          _drawerOpenedForSale = true;
          CashDrawerService.instance.openCashDrawer(settings);
        }
      }
    });
  }

  void _pushCustomerDisplayUpdate() {
    if (!CustomerDisplayServer.instance.isRunning) return;
    final tb = _getTaxBreakdown();
    final isCash = _paymentMethod == 'cash';
    CustomerDisplayServer.instance.updateSnapshot(
      shopName: _shopName,
      currency: 'Rs.',
      items: _mapCartItemsForCustomerDisplay(widget.cartItems),
      subtotal: tb.grossSubtotal,
      itemDiscount: tb.itemDiscountTotal,
      billDiscount: tb.billDiscount,
      savings: tb.totalDiscount,
      total: tb.grandTotal,
      cashPaid: isCash && _cashPaid > 0 ? _cashPaid : null,
      change: isCash && _cashPaid >= tb.grandTotal ? (_cashPaid - tb.grandTotal) : null,
    );
  }

  @override
  void dispose() {
    if (!_saleCompleted && CustomerDisplayServer.instance.isRunning) {
      // Revert 2nd monitor to cart-only totals if checkout was cancelled
      CustomerDisplayServer.instance.updateSnapshot(
        shopName: _shopName,
        currency: 'Rs.',
        items: _mapCartItemsForCustomerDisplay(widget.cartItems),
        subtotal: _initialCartBreakdown.grossSubtotal,
        itemDiscount: _initialCartBreakdown.itemDiscountTotal,
        billDiscount: 0.0,
        savings: _initialCartBreakdown.itemDiscountTotal,
        total: _initialCartBreakdown.grandTotal,
      );
    }
    _cashDrawerDebounce?.cancel();
    _cashController.dispose();
    _cashFocusNode.dispose();
    _discountController.dispose();
    _customerTinController.dispose();
    _customerVatController.dispose();
    super.dispose();
  }

  TaxBreakdown _getTaxBreakdown() {
    final settings = ref.read(settingsProvider);
    final taxInputs = widget.cartItems
        .map((c) => TaxInputItem(
              productId: c.itemType == 'product' && !c.isQuickItem ? (c.product?.id ?? 0) : 0,
              name: c.itemName,
              quantity: c.pricingQuantity,
              unitPrice: c.itemPrice,
              itemDiscount: c.discount,
              taxStatus: c.taxStatus,
              customTaxRate: c.customTaxRate,
            ))
        .toList();

    return TaxCalculator.calculate(
      items: taxInputs,
      defaultVatRate: settings.defaultVatRate,
      isVatEnabled: settings.isVatEnabled,
      pricingType: settings.vatPricingType,
      billDiscount: _discount,
    );
  }

  String _formatExactAmount(double amount) {
    final rounded = (amount * 100).round() / 100.0;
    if (rounded == rounded.roundToDouble()) {
      return rounded.toInt().toString();
    }
    return rounded.toStringAsFixed(2);
  }

  double get _discount => double.tryParse(_discountController.text.replaceAll(',', '')) ?? 0;
  double get _netTotal => (_getTaxBreakdown().grandTotal * 100).round() / 100.0;
  double get _cashPaid => double.tryParse(_cashController.text.replaceAll(',', '')) ?? 0;
  bool get _isCashSufficient => _cashPaid + 0.009 >= _netTotal;
  double get _change {
    final diff = _cashPaid - _netTotal;
    return diff < 0.009 ? 0.0 : diff;
  }

  void _triggerCashDrawerOnAmountSelected({bool allowPartialTap = false}) {
    if (_paymentMethod != 'cash' || _drawerOpenedForSale) return;
    if (_netTotal <= 0) return;
    if (!allowPartialTap && !_isCashSufficient) return;
    if (allowPartialTap && _cashPaid <= 0) return;
    final settings = ref.read(settingsProvider);
    if (settings.autoOpenCashDrawerOnSaleComplete ||
        settings.autoOpenCashDrawerOnCashStart) {
      _drawerOpenedForSale = true;
      CashDrawerService.instance.openCashDrawer(settings).then((res) {
        // If kick failed (e.g. printer momentarily asleep), allow retry on sale completion
        if (!res.success && mounted) {
          _drawerOpenedForSale = false;
        }
      });
    }
  }

  void _setAmount(double amount) {
    _cashDrawerDebounce?.cancel();
    setState(() {
      _cashController.text = _formatExactAmount(amount);
    });
    _cashFocusNode.requestFocus();
    _pushCustomerDisplayUpdate();
    // Open the cash drawer immediately when the cashier selects the cash given amount
    // (at most once per sale; _drawerOpenedForSale prevents double-opening on completion).
    _triggerCashDrawerOnAmountSelected(allowPartialTap: true);
  }

  Future<void> _processSale({bool allowNegativeOverride = false}) async {
    final isCredit = _paymentMethod == 'credit';
    if (isCredit && widget.customer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a customer for credit sales'),
          backgroundColor: AppTheme.warningOrange,
        ),
      );
      return;
    }

    if (_paymentMethod == 'cash' && !_isCashSufficient && !isCredit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cash paid is less than the net total'),
          backgroundColor: AppTheme.warningOrange,
        ),
      );
      return;
    }

    final rootNavContext = Navigator.of(context, rootNavigator: true).context;

    // Cashier Max Discount Cap Check (requires Owner PIN if exceeded)
    final secSettings = ref.read(settingsProvider);
    final preCheckBreakdown = _getTaxBreakdown();
    final totalDiscPct = preCheckBreakdown.grossSubtotal > 0
        ? (preCheckBreakdown.totalDiscount / preCheckBreakdown.grossSubtotal) * 100.0
        : 0.0;
    if (isCurrentStaffCashier(ref) &&
        secSettings.maxCashierDiscountPercent < 100.0 &&
        totalDiscPct > secSettings.maxCashierDiscountPercent + 0.01) {
      final allowed = await verifyOwnerPin(
        context,
        ref,
        reasonSi:
            'මෙම බිලේ සම්පූර්ණ වට්ටම (${totalDiscPct.toStringAsFixed(1)}%) කැෂියර් සීමාව (${secSettings.maxCashierDiscountPercent.toStringAsFixed(0)}%) ඉක්මවා ඇත. ඉදිරියට යාමට Owner PIN ලබා දෙන්න.',
        reasonEn:
            'Total discount (${totalDiscPct.toStringAsFixed(1)}%) exceeds the cashier limit (${secSettings.maxCashierDiscountPercent.toStringAsFixed(0)}%). Enter Owner PIN to authorize.',
      );
      if (!allowed || !mounted) return;
    }

    // Expiry Billing Safety Check
    final expiredItems = widget.cartItems.where((item) => item.isExpired).toList();
    if (expiredItems.isNotEmpty) {
      final names = expiredItems.map((e) => e.itemName).toSet().join(', ');
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: AppTheme.errorRed, size: 24),
              const SizedBox(width: 8),
              const Text('Expired Stock Warning'),
            ],
          ),
          content: Text(
            'The following item(s) in cart have expired: $names.\n\nSelling expired products is prohibited under supermarket safety rules. Do you wish to override and proceed?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel & Review Cart'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Manager Override'),
            ),
          ],
        ),
      );
      if (proceed != true) {
        return;
      }
    }

    setState(() => _isProcessing = true);

    try {
      final settings = ref.read(settingsProvider);
      final taxBreakdown = _getTaxBreakdown();
      final saleActions = ref.read(saleActionsProvider);
      final createdSale = await saleActions.createSale(
        cartItems: widget.cartItems,
        total: _netTotal,
        discount: _discount,
        paymentMethod: _paymentMethod,
        customerId: widget.customer?.id,
        customerName: widget.customer?.name,
        customerPhone: widget.customer?.phone,
        taxableAmount: taxBreakdown.taxableAmount,
        taxExemptAmount: taxBreakdown.exemptAmount,
        taxZeroRatedAmount: taxBreakdown.zeroRatedAmount,
        tax: taxBreakdown.totalVat,
        isVatEnabled: settings.isVatEnabled,
        vatRate: settings.defaultVatRate,
        pricingType: settings.vatPricingType,
        invoiceType: _invoiceType,
        customerTin: _customerTinController.text.trim().isEmpty ? null : _customerTinController.text.trim(),
        customerVatNumber: _customerVatController.text.trim().isEmpty ? null : _customerVatController.text.trim(),
        allowNegativeStockOverride: allowNegativeOverride,
      );

      // Award & deduct Customer Loyalty Points when a customer is attached
      if (widget.customer?.id != null) {
        await LoyaltyPointsService.instance.recordSaleLoyalty(
          customerId: widget.customer!.id!,
          netSaleTotal: _netTotal,
          redeemedPoints: _redeemedPoints,
        );
      }

      // Eject cash drawer upon completing cash sale if enabled and not already opened for this checkout.
      // Awaited so the RAW drawer pulse enters the printer queue BEFORE any auto-print receipt PDF job.
      if (_paymentMethod == 'cash' &&
          (settings.autoOpenCashDrawerOnSaleComplete ||
              settings.autoOpenCashDrawerOnCashStart) &&
          !_drawerOpenedForSale) {
        _drawerOpenedForSale = true;
        await CashDrawerService.instance.openCashDrawer(settings);
      }

      // Clear cart & customer
      _saleCompleted = true;
      SmartIntelligenceService.instance.invalidateBasketCache();
      ref.read(cartProvider.notifier).clear();
      ref.read(selectedCustomerProvider.notifier).state = null;

      if (mounted) {
        Navigator.pop(context); // Close checkout dialog
        _showPostSaleDialog(
          rootNavContext,
          ref,
          createdSale,
          widget.cartItems,
          widget.customer,
          _netTotal,
          _change,
          cashReceived: _paymentMethod == 'cash' ? _cashPaid : null,
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString();
        final isOutOfStockError = msg.contains('Insufficient stock') ||
            msg.contains('Insufficient batch stock');
        if (isOutOfStockError) {
          final liveSettings = ref.read(settingsProvider);
          final currentEmp = ref.read(currentEmployeeProvider).value;
          final canEnable = currentEmp == null || currentEmp.role == EmployeeRole.owner;
          final minusItems = <String>[];
          for (final item in widget.cartItems) {
            final p = item.product;
            if (p != null && p.type == 'product') {
              final avail = p.trackBatches ? p.calculatedStock : p.stock;
              final after = avail - item.baseQuantity;
              if (after < -0.0001) {
                minusItems.add('${p.name}: ${avail.toStringAsFixed(0)} ➔ ${after.toStringAsFixed(0)} ${p.unit}');
              }
            }
          }
          final firstMinusItem = widget.cartItems.where((c) {
            final p = c.product;
            if (p == null || p.type != 'product') return false;
            final avail = p.trackBatches ? p.calculatedStock : p.stock;
            return (avail - c.baseQuantity) < -0.0001;
          }).firstOrNull;
          final firstProd = firstMinusItem?.product ??
              widget.cartItems.map((c) => c.product).whereType<Product>().firstOrNull;
          final action = await OutOfStockPromptDialog.show(
            context,
            productName: firstProd?.name ?? 'Product',
            currentStock: firstProd == null
                ? 0
                : (firstProd.trackBatches ? firstProd.calculatedStock : firstProd.stock),
            requestedQty: firstMinusItem?.baseQuantity ?? 1,
            unit: firstProd?.unit ?? 'pcs',
            isSi: liveSettings.languageCode == 'si',
            canEnableSetting: canEnable,
            isCheckoutContext: true,
            affectedItemsSummary: minusItems.length > 1 ? minusItems : null,
          );
          if (action == OutOfStockPromptAction.enableAndProceed && mounted) {
            await ref.read(settingsProvider.notifier).setAllowNegativeStock(true);
            if (mounted) {
              setState(() => _isProcessing = false);
              await _processSale(allowNegativeOverride: true);
            }
          } else if (action == OutOfStockPromptAction.allowOnce && mounted) {
            setState(() => _isProcessing = false);
            await _processSale(allowNegativeOverride: true);
          }
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error completing sale: $e'), backgroundColor: AppTheme.errorRed),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextColor = isDark ? Colors.white70 : const Color(0xFF475569);
    final inputTextColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final inputHintColor = isDark ? Colors.white38 : const Color(0xFF94A3B8);
    final inputBg = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9);
    final inputBorder = isDark ? BorderSide.none : const BorderSide(color: Color(0xFFCBD5E1));
    final isCredit = _paymentMethod == 'credit';

    void tryCompleteWithEnter() {
      if (_isProcessing) return;
      if (isCredit && widget.customer == null) return;
      if (_paymentMethod == 'cash' && !_isCashSufficient) return;
      _cashDrawerDebounce?.cancel();
      _triggerCashDrawerOnAmountSelected();
      _processSale();
    }

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) {
            tryCompleteWithEnter();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            if (!_isProcessing) Navigator.pop(context);
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: Dialog(
          backgroundColor: dialogBg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: SizedBox(
            width: 520,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    PosL10n.of(ref.watch(settingsProvider).languageCode).checkout,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const Spacer(),
                  if (widget.customer != null)
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.person_rounded, size: 14, color: AppTheme.primaryBlue),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                widget.customer!.name,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryBlue,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),

              // Total display (shows Original Total -> Discount Deducted -> Final Amount Due when discounted)
              Builder(
                builder: (_) {
                  final posL10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
                  final isSi = posL10n.isSi;
                  final itemDisc = _initialCartBreakdown.itemDiscountTotal;
                  final billDisc = _discount.clamp(0.0, double.infinity);
                  final totalDisc = itemDisc + billDisc;
                  final originalTotal = (_netTotal + totalDisc);
                  final hasDiscount = totalDisc > 0.009;
                  final discPercent = originalTotal > 0
                      ? ((totalDisc / originalTotal) * 100)
                      : 0.0;

                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasDiscount) ...[
                          Row(
                            children: [
                              Text(
                                isSi ? 'මුල් මුදල (වට්ටමට පෙර)' : 'Original Total',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 12.5,
                                  color: subTextColor,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                Formatters.currency(originalTotal),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: subTextColor,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              const Icon(Icons.discount_rounded,
                                  size: 14, color: Colors.amber),
                              const SizedBox(width: 5),
                              Text(
                                isSi
                                    ? 'වට්ටම (${discPercent.toStringAsFixed(1)}%)'
                                    : 'Discount (${discPercent.toStringAsFixed(1)}%)',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 12.5,
                                  color: Colors.amber,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '- ${Formatters.currency(totalDisc)}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.amber,
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Divider(
                              height: 1,
                              color: AppTheme.primaryGreen.withValues(alpha: 0.25),
                            ),
                          ),
                        ],
                        Row(
                          children: [
                            Text(
                              hasDiscount
                                  ? (isSi ? 'වට්ටමෙන් පසු මුදල' : 'Amount Due (After Discount)')
                                  : posL10n.amountDue,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 14,
                                color: subTextColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              Formatters.currency(_netTotal),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),

              const SizedBox(height: 16),
              // Customer Loyalty Points Redemption Bar
              if (widget.customer != null && _customerLoyaltyPoints > 0) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: isDark ? 0.14 : 0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.stars_rounded, color: Colors.amber, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          PosL10n.of(ref.watch(settingsProvider).languageCode).isSi
                              ? 'Loyalty ලකුණු: $_customerLoyaltyPoints pts (${Formatters.currency(_customerLoyaltyPoints * LoyaltyPointsService.rupeeValuePerPoint)})'
                              : 'Loyalty Points: $_customerLoyaltyPoints pts (${Formatters.currency(_customerLoyaltyPoints * LoyaltyPointsService.rupeeValuePerPoint)})',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.amberAccent : const Color(0xFFB45309),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (_redeemedPoints > 0) {
                              final remainingDisc = (_discount - (_redeemedPoints * LoyaltyPointsService.rupeeValuePerPoint))
                                  .clamp(0.0, double.infinity);
                              _redeemedPoints = 0;
                              _discountController.text = remainingDisc > 0 ? remainingDisc.toStringAsFixed(0) : '';
                            } else {
                              final maxRedeemable = _initialCartBreakdown.grandTotal.floor();
                              final ptsToUse = _customerLoyaltyPoints.clamp(0, maxRedeemable);
                              if (ptsToUse > 0) {
                                _redeemedPoints = ptsToUse;
                                final newDisc = _discount + (ptsToUse * LoyaltyPointsService.rupeeValuePerPoint);
                                _discountController.text = newDisc.toStringAsFixed(0);
                              }
                            }
                          });
                          _pushCustomerDisplayUpdate();
                        },
                        child: Text(
                          _redeemedPoints > 0
                              ? (PosL10n.of(ref.watch(settingsProvider).languageCode).isSi ? 'ඉවත් කරන්න' : 'Undo')
                              : (PosL10n.of(ref.watch(settingsProvider).languageCode).isSi ? 'අඩු කරන්න' : 'Redeem'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // Discount Input
              TextField(
                controller: _discountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) {
                  setState(() {});
                  _pushCustomerDisplayUpdate();
                },
                onSubmitted: (_) => tryCompleteWithEnter(),
                style: GoogleFonts.inter(color: inputTextColor, fontSize: 15),
                decoration: InputDecoration(
                  labelText: 'Discount Amount (Optional)',
                  labelStyle: GoogleFonts.inter(color: inputHintColor, fontSize: 13),
                  prefixIcon: const Icon(Icons.discount_outlined, color: Colors.amber, size: 20),
                  filled: true,
                  fillColor: inputBg,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10), borderSide: inputBorder),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10), borderSide: inputBorder),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),

              if (ref.watch(settingsProvider).isVatEnabled) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.25)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.receipt_long_rounded, size: 16, color: Color(0xFF6366F1)),
                              const SizedBox(width: 6),
                              Text(
                                ref.watch(settingsProvider).vatPricingType == 'inclusive'
                                    ? 'VAT ${ref.watch(settingsProvider).defaultVatRate.toStringAsFixed(0)}% (Included)'
                                    : 'VAT ${ref.watch(settingsProvider).defaultVatRate.toStringAsFixed(0)}% (Added to total)',
                                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF6366F1)),
                              ),
                            ],
                          ),
                          Text(
                            Formatters.currency(_getTaxBreakdown().totalVat),
                            style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w800, color: const Color(0xFF6366F1)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            'Taxable Base: ${Formatters.currency(_getTaxBreakdown().taxableAmount)}',
                            style: GoogleFonts.inter(fontSize: 11, color: subTextColor),
                          ),
                          if (_getTaxBreakdown().exemptAmount > 0) ...[
                            const SizedBox(width: 8),
                            Text(
                              '• Exempt: ${Formatters.currency(_getTaxBreakdown().exemptAmount)}',
                              style: GoogleFonts.inter(fontSize: 11, color: Colors.amber.shade700),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      'RECEIPT FORMAT:',
                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: subTextColor, letterSpacing: 0.5),
                    ),
                    const Spacer(),
                    ChoiceChip(
                      label: const Text('POS Slip'),
                      selected: _invoiceType == 'normal',
                      onSelected: (_) => setState(() => _invoiceType = 'normal'),
                      selectedColor: const Color(0xFF10B981).withValues(alpha: 0.2),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _invoiceType == 'normal' ? const Color(0xFF10B981) : subTextColor,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: const Text('VAT / Tax Invoice'),
                      selected: _invoiceType == 'tax_invoice',
                      onSelected: (_) => setState(() => _invoiceType = 'tax_invoice'),
                      selectedColor: const Color(0xFF6366F1).withValues(alpha: 0.2),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _invoiceType == 'tax_invoice' ? const Color(0xFF6366F1) : subTextColor,
                      ),
                    ),
                  ],
                ),
                if (_invoiceType == 'tax_invoice') ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customerTinController,
                          style: GoogleFonts.inter(color: inputTextColor, fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'Buyer TIN (Optional)',
                            labelStyle: GoogleFonts.inter(color: inputHintColor, fontSize: 11),
                            isDense: true,
                            filled: true,
                            fillColor: inputBg,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: inputBorder),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: inputBorder),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _customerVatController,
                          style: GoogleFonts.inter(color: inputTextColor, fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'Buyer VAT # (Optional)',
                            labelStyle: GoogleFonts.inter(color: inputHintColor, fontSize: 11),
                            isDense: true,
                            filled: true,
                            fillColor: inputBg,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: inputBorder),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: inputBorder),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],

              const SizedBox(height: 18),
              Text(
                PosL10n.of(ref.watch(settingsProvider).languageCode).paymentMethod,
                style: GoogleFonts.notoSansSinhala(fontSize: 12, fontWeight: FontWeight.w700, color: subTextColor, letterSpacing: 0.5),
              ),
              const SizedBox(height: 8),

              // Payment Method Chips (Cash, Card, Credit, Other)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MethodChip(
                    label: PosL10n.of(ref.watch(settingsProvider).languageCode).cashPayment,
                    isSelected: _paymentMethod == 'cash',
                    onTap: () {
                      final wasNotCash = _paymentMethod != 'cash';
                      setState(() => _paymentMethod = 'cash');
                      _pushCustomerDisplayUpdate();
                      if (wasNotCash) {
                        final settings = ref.read(settingsProvider);
                        if (settings.autoOpenCashDrawerOnCashStart &&
                            !_drawerOpenedForSale) {
                          _drawerOpenedForSale = true;
                          CashDrawerService.instance.openCashDrawer(settings);
                        }
                      }
                    },
                    isDark: isDark,
                  ),
                  _MethodChip(
                    label: PosL10n.of(ref.watch(settingsProvider).languageCode).cardPayment,
                    isSelected: _paymentMethod == 'card',
                    onTap: () {
                      setState(() => _paymentMethod = 'card');
                      _pushCustomerDisplayUpdate();
                    },
                    isDark: isDark,
                  ),
                  _MethodChip(
                    label: PosL10n.of(ref.watch(settingsProvider).languageCode).creditPayment,
                    isSelected: _paymentMethod == 'credit',
                    onTap: () {
                      setState(() => _paymentMethod = 'credit');
                      _pushCustomerDisplayUpdate();
                    },
                    isDark: isDark,
                  ),
                  _MethodChip(
                    label: PosL10n.of(ref.watch(settingsProvider).languageCode).otherPayment,
                    isSelected: _paymentMethod == 'other',
                    onTap: () {
                      setState(() => _paymentMethod = 'other');
                      _pushCustomerDisplayUpdate();
                    },
                    isDark: isDark,
                  ),
                ],
              ),

              // ── CREDIT WARNING / INFO ──
              if (isCredit) ...[
                const SizedBox(height: 14),
                if (widget.customer != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline_rounded, color: AppTheme.primaryBlue, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Debt of ${Formatters.currency(_netTotal)} will be recorded for ${widget.customer!.name}.',
                            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primaryBlue),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.errorRed.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: AppTheme.errorRed, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '⚠️ ${PosL10n.of(ref.watch(settingsProvider).languageCode).customerCreditWarning}',
                            style: GoogleFonts.notoSansSinhala(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.errorRed),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],

              // ── CASH RECEIVED & QUICK AMOUNTS ──
              if (_paymentMethod == 'cash') ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _cashController,
                  focusNode: _cashFocusNode,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  autofocus: true,
                  onChanged: (_) {
                    setState(() {});
                    _pushCustomerDisplayUpdate();
                    _cashDrawerDebounce?.cancel();
                    if (_isCashSufficient && _netTotal > 0 && !_drawerOpenedForSale) {
                      _cashDrawerDebounce = Timer(const Duration(milliseconds: 350), () {
                        if (mounted) _triggerCashDrawerOnAmountSelected();
                      });
                    }
                  },
                  onSubmitted: (_) => tryCompleteWithEnter(),
                  style: GoogleFonts.inter(color: inputTextColor, fontSize: 18, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    labelText: PosL10n.of(ref.watch(settingsProvider).languageCode).cashPaid,
                    labelStyle: GoogleFonts.notoSansSinhala(color: inputHintColor),
                    filled: true,
                    fillColor: inputBg,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10), borderSide: inputBorder),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10), borderSide: inputBorder),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'QUICK AMOUNTS',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: subTextColor,
                        letterSpacing: 0.8,
                      ),
                    ),
                    InkWell(
                      onTap: () async {
                        final s = ref.read(settingsProvider);
                        final res = await CashDrawerService.instance.openCashDrawer(s, isManual: true);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Row(
                                children: [
                                  const Icon(Icons.point_of_sale_rounded, color: Colors.white, size: 16),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      res.success ? PosL10n.of(s.languageCode).drawerEjected : res.message,
                                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              backgroundColor: res.success ? AppTheme.primaryGreen : Colors.orange.shade800,
                              duration: const Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                              width: 300,
                            ),
                          );
                        }
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.point_of_sale_rounded, size: 14, color: AppTheme.primaryGreen),
                            const SizedBox(width: 4),
                            Text(
                              PosL10n.of(ref.watch(settingsProvider).languageCode).openDrawer,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _QuickAmtChip(
                      label: 'Exact',
                      isSelected: (_cashPaid - _netTotal).abs() < 0.01,
                      onTap: () => _setAmount(_netTotal),
                      isDark: isDark,
                    ),
                    for (final amt in [100.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0])
                      _QuickAmtChip(
                        label: Formatters.currencySimple(amt),
                        isSelected: _cashPaid == amt,
                        onTap: () => _setAmount(amt),
                        isDark: isDark,
                      ),
                    for (final inc in [100.0, 500.0, 1000.0, 5000.0])
                      _QuickAmtChip(
                        label: '+${Formatters.currencySimple(inc)}',
                        isSelected: false,
                        onTap: () => _setAmount(_cashPaid + inc),
                        isDark: isDark,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_isCashSufficient && (_cashPaid > 0 || _netTotal <= 0))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '${PosL10n.of(ref.watch(settingsProvider).languageCode).changeToReturn}:',
                          style: GoogleFonts.notoSansSinhala(fontSize: 13, color: AppTheme.primaryGreen, fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          Formatters.currency(_change),
                          style: GoogleFonts.plusJakartaSans(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.primaryGreen),
                        ),
                      ],
                    ),
                  )
                else if (!_isCashSufficient)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.errorRed.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.errorRed.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: AppTheme.errorRed, size: 16),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Insufficient Cash Paid',
                            style: GoogleFonts.inter(fontSize: 12, color: AppTheme.errorRed, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],

              const SizedBox(height: 20),
              Row(
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.arrow_back_rounded, size: 15, color: inputHintColor),
                    label: Text(
                      PosL10n.of(ref.watch(settingsProvider).languageCode).isSi
                          ? 'ආපසු'
                          : 'Back',
                      style: GoogleFonts.notoSansSinhala(
                        color: inputHintColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _isProcessing
                        ? null
                        : () => _showClearCartConfirmationDialog(
                              context,
                              ref,
                              popParentOnConfirm: true,
                            ),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 15, color: Colors.redAccent),
                    label: Text(
                      PosL10n.of(ref.watch(settingsProvider).languageCode).isSi
                          ? 'ඉවත්'
                          : 'Clear',
                      style: GoogleFonts.notoSansSinhala(
                        color: Colors.redAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isProcessing ? null : _processSale,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: _isProcessing
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Text(
                                PosL10n.of(ref.watch(settingsProvider).languageCode).completePayment,
                                style: GoogleFonts.notoSansSinhala(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
                ],
              ),
            ),
          ),
        ),
    );
  }
}

class _MethodChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isDark;

  const _MethodChip({required this.label, required this.isSelected, required this.onTap, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => onTap(),
      selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.25),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(
        color: isSelected ? AppTheme.primaryGreen : (isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
      ),
      labelStyle: GoogleFonts.inter(
        color: isSelected ? AppTheme.primaryGreen : (isDark ? Colors.white70 : const Color(0xFF475569)),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _QuickAmtChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isDark;

  const _QuickAmtChip({required this.label, required this.isSelected, required this.onTap, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bg = isSelected
        ? AppTheme.primaryBlue.withValues(alpha: 0.2)
        : (isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9));
    final fg = isSelected ? AppTheme.primaryBlue : (isDark ? Colors.white70 : const Color(0xFF475569));
    final border = isSelected ? AppTheme.primaryBlue : (isDark ? Colors.transparent : const Color(0xFFCBD5E1));

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: border),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
        ),
      ),
    );
  }
}

// ─── Clear All Cart Items Confirmation Dialog ─────────────────────────────────

Future<bool> _showClearCartConfirmationDialog(
  BuildContext context,
  WidgetRef ref, {
  bool popParentOnConfirm = false,
}) async {
  final cart = ref.read(cartProvider);
  if (cart.isEmpty) return false;

  final settings = ref.read(settingsProvider);
  final l10n = PosL10n.of(settings.languageCode);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
  final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
  final bodyColor = isDark ? Colors.white70 : const Color(0xFF475569);

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              l10n.clearCartConfirmTitle,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: titleColor,
              ),
            ),
          ),
        ],
      ),
      content: Text(
        l10n.clearCartConfirmMessage(cart.length),
        style: GoogleFonts.notoSansSinhala(fontSize: 13.5, color: bodyColor, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(
            l10n.cancel,
            style: GoogleFonts.notoSansSinhala(color: bodyColor, fontWeight: FontWeight.w600),
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.redAccent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.delete_forever_rounded, size: 18),
          label: Text(
            l10n.confirmClearAll,
            style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
          ),
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );

  if (confirmed == true) {
    if (ref.read(settingsProvider).requireOwnerPinForVoid && isCurrentStaffCashier(ref)) {
      if (!context.mounted) return false;
      final authorized = await verifyOwnerPin(
        context,
        ref,
        reasonSi: 'වත්මන් බිල සම්පූර්ණයෙන් ඉවත් කිරීමට Owner PIN අවශ්‍යයි.',
        reasonEn: 'Owner PIN is required to clear or void the current bill.',
      );
      if (!authorized) return false;
    }
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    final staff = ref.read(currentEmployeeProvider).valueOrNull?.name;
    SmartIntelligenceService.instance.recordWatchdogEvent(
      branchId: branchId,
      type: 'cart_clear',
      staffName: staff,
    );
    ref.read(cartProvider.notifier).clear();
    ref.read(selectedCustomerProvider.notifier).state = null;
    if (popParentOnConfirm && context.mounted) {
      Navigator.pop(context);
    }
    return true;
  }
  return false;
}

// ─── Post Sale Success Dialog ──────────────────────────────────────────────────

void _showPostSaleDialog(
  BuildContext context,
  WidgetRef ref,
  Sale sale,
  List<CartItem> cartItems,
  Customer? customer,
  double total,
  double change, {
  double? cashReceived,
}) {
  final settings = ref.read(settingsProvider);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
  final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

  List<SaleItem> buildSaleItems() {
    final taxInputs = cartItems
        .map((c) => TaxInputItem(
              productId: c.itemType == 'product' && !c.isQuickItem ? (c.product?.id ?? 0) : 0,
              name: c.itemName,
              quantity: c.pricingQuantity,
              unitPrice: c.itemPrice,
              itemDiscount: c.discount,
              taxStatus: c.taxStatus,
              customTaxRate: c.customTaxRate,
            ))
        .toList();

    final taxBreakdown = TaxCalculator.calculate(
      items: taxInputs,
      defaultVatRate: sale.vatRate,
      isVatEnabled: sale.isVatEnabled,
      pricingType: sale.pricingType,
      billDiscount: sale.discount,
    );

    return List.generate(cartItems.length, (i) {
      final c = cartItems[i];
      final t = i < taxBreakdown.items.length ? taxBreakdown.items[i] : null;
      return SaleItem(
        saleId: sale.id ?? 0,
        productId: c.itemType == 'product' && !c.isQuickItem ? (c.product?.id ?? 0) : 0,
        itemType: c.itemType,
        serviceId: c.serviceId,
        productName: c.itemName,
        quantity: c.baseQuantity,
        unitPrice: c.itemPrice,
        total: c.total,
        costPrice: (c.itemType == 'product' && !c.isQuickItem) ? (c.product?.costPrice ?? 0.0) : 0.0,
        batchId: c.batchId,
        batchNumber: c.batchNumber,
        discount: c.discount,
        soldUnit: c.itemUnit,
        soldQuantity: c.quantity,
        sellingMode: c.sellingMode,
        packSize: c.packSize,
        taxStatus: t?.taxStatus ?? c.taxStatus,
        taxRate: t?.taxRate ?? 0.0,
        taxAmount: t?.taxAmount ?? 0.0,
        taxableAmount: t?.taxableAmount ?? 0.0,
      );
    });
  }

  final effectiveCashReceived = cashReceived ?? (sale.paymentMethod.toLowerCase() == 'cash' ? (total + change) : null);

  if (settings.autoPrintReceipt) {
    PrintingService.instance.printReceiptUnified(
      sale,
      buildSaleItems(),
      settings,
      cashReceived: effectiveCashReceived,
      change: change,
    );
  }

  // Fast Mode: skip the "Sale Completed!" popup when configured in Settings
  if (settings.skipPostSaleDialog) {
    if (context.mounted) {
      final isSi = settings.languageCode == 'si';
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppTheme.primaryGreen,
          duration: const Duration(seconds: 2),
          content: Text(
            isSi
                ? '✓ බිල #${sale.billNumber} සම්පූර්ණයි (${Formatters.currency(total)})${settings.autoPrintReceipt ? " • Print වෙමින්..." : ""}'
                : '✓ Bill #${sale.billNumber} completed (${Formatters.currency(total)})${settings.autoPrintReceipt ? " • Printing..." : ""}',
            style: GoogleFonts.notoSansSinhala(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }
    return;
  }

  showDialog(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () => Navigator.of(ctx, rootNavigator: true).pop(),
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () => Navigator.of(ctx, rootNavigator: true).pop(),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(ctx, rootNavigator: true).pop(),
      },
      child: Focus(
        autofocus: true,
        child: AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      actionsAlignment: MainAxisAlignment.center,
      title: SizedBox(
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              top: -8,
              right: -8,
              child: IconButton(
                icon: Icon(Icons.close_rounded, color: isDark ? Colors.white54 : Colors.grey),
                onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: const BoxDecoration(
                      color: AppTheme.primaryGreen,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.check_rounded, color: Colors.white, size: 36),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Sale Completed!',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Bill #${sale.billNumber}',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: Colors.amber,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Total: ${Formatters.currency(total)}',
            style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w600, color: textColor),
          ),
          if (change > 0 && sale.paymentMethod == 'cash') ...[
            const SizedBox(height: 6),
            Text(
              'Change: ${Formatters.currency(change)}',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: AppTheme.primaryGreen,
              ),
            ),
          ],
        ],
      ),
      actions: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF25D366),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.chat_rounded, size: 17),
              label: const Text('WhatsApp Bill', style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: () async {
                final s = ref.read(settingsProvider);
                String phone = customer?.phone ?? '';
                if (phone.trim().isEmpty) {
                  final phoneCtrl = TextEditingController();
                  final entered = await showDialog<String>(
                    context: ctx,
                    builder: (dCtx) => AlertDialog(
                      title: const Text('Customer WhatsApp Number'),
                      content: TextField(
                        controller: phoneCtrl,
                        keyboardType: TextInputType.phone,
                        autofocus: true,
                        decoration: const InputDecoration(
                          labelText: 'Phone (Optional — leave blank to pick in WhatsApp)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Cancel')),
                        ElevatedButton(
                          onPressed: () => Navigator.pop(dCtx, phoneCtrl.text.trim()),
                          child: const Text('Send'),
                        ),
                      ],
                    ),
                  );
                  // Defer disposal until after the dialog pop transition completes.
                  Future.delayed(const Duration(milliseconds: 450), () {
                    phoneCtrl.dispose();
                  });
                  if (entered == null) return;
                  phone = entered;
                }
                String digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
                if (digits.startsWith('0') && digits.length == 10) {
                  digits = '94${digits.substring(1)}';
                }
                final sb = StringBuffer()
                  ..writeln('🧾 *${s.shopName}*')
                  ..writeln('Bill #: ${sale.billNumber}')
                  ..writeln('────────────────────');
                for (final it in cartItems) {
                  sb.writeln('• ${it.itemName} (${it.formattedQuantity}) — ${Formatters.currency(it.total)}');
                }
                sb.writeln('────────────────────');
                if (sale.discount > 0) {
                  sb.writeln('Discount: -${Formatters.currency(sale.discount)}');
                }
                sb.writeln('*Total: ${Formatters.currency(total)}*');
                if (cashReceived != null && sale.paymentMethod == 'cash') {
                  sb.writeln('Cash Paid: ${Formatters.currency(cashReceived)}');
                  if (change > 0) sb.writeln('Change: ${Formatters.currency(change)}');
                }
                sb.writeln('\n${s.receiptFooter}');
                sb.writeln('QBPOS.UNIO.LK');
                final encoded = Uri.encodeComponent(sb.toString());
                final uri = digits.isNotEmpty
                    ? Uri.parse('https://wa.me/$digits?text=$encoded')
                    : Uri.parse('https://wa.me/?text=$encoded');
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              },
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.print_rounded, size: 18),
              label: Text(settings.is58mm ? 'Print Receipt (58mm)' : 'Print Receipt (80mm)'),
              onPressed: () async {
                try {
                  await PrintingService.instance.printReceiptUnified(
                    sale,
                    buildSaleItems(),
                    settings,
                    cashReceived: effectiveCashReceived,
                    change: change,
                  );
                } catch (e) {
                  debugPrint('Error printing receipt: $e');
                }
              },
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.preview_rounded, size: 18),
              label: const Text('Preview Receipt'),
              onPressed: () => ReceiptPreviewDialog.show(
                ctx,
                sale: sale,
                items: buildSaleItems(),
                settings: settings,
                cashReceived: effectiveCashReceived,
                change: change,
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
              label: const Text('Print Invoice (A4)'),
              onPressed: () async {
                try {
                  await PdfService.instance.generateProfessionalInvoice(sale, buildSaleItems(), settings: settings);
                } catch (e) {
                  debugPrint('Error printing invoice: $e');
                }
              },
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.green.shade700,
                side: BorderSide(color: Colors.green.shade700),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.chat_rounded, size: 18),
              label: const Text('WhatsApp'),
              onPressed: () => _handleWhatsAppShare(ctx, sale, buildSaleItems(), settings),
            ),
            if (sale.customerPhone != null && sale.customerPhone!.trim().isNotEmpty)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.message_rounded, size: 18),
                label: const Text('SMS'),
                onPressed: () => ShareService.instance.shareViaSMS(sale, buildSaleItems(), settings),
              ),
            if (sale.id != null && cartItems.isNotEmpty)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFF59E0B),
                  side: const BorderSide(color: Color(0xFFF59E0B), width: 1.4),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.undo_rounded, size: 18),
                label: Text(
                  settings.languageCode == 'si'
                      ? 'ආපසු බිලට (වෙනස් කරන්න)'
                      : 'Back to Bill (Edit)',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                ),
                onPressed: () async {
                  try {
                    final container = ProviderScope.containerOf(ctx, listen: false);
                    final reverted = await DatabaseService.instance.revertSaleForEdit(sale.id!);
                    if (!reverted) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('මෙම බිල ආපසු ගත නොහැකි විය.'),
                            backgroundColor: AppTheme.errorRed,
                          ),
                        );
                      }
                      return;
                    }
                    container.read(cartProvider.notifier).restoreItems(cartItems);
                    container.read(selectedCustomerProvider.notifier).state = customer;
                    container.invalidate(salesProvider);
                    container.invalidate(todaySalesProvider);
                    container.invalidate(todayStatsProvider);
                    container.invalidate(productsProvider);
                    container.invalidate(lowStockProductsProvider);
                    container.invalidate(customersProvider);
                    if (ctx.mounted) {
                      Navigator.of(ctx, rootNavigator: true).pop();
                    }
                  } catch (e) {
                    debugPrint('Error reverting sale for edit: $e');
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(
                          content: Text('බිල ආපසු ගැනීමේ දෝෂයක්: $e'),
                          backgroundColor: AppTheme.errorRed,
                        ),
                      );
                    }
                  }
                },
              ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(
                settings.languageCode == 'si'
                    ? 'අලුත් බිලක් (Enter)'
                    : 'New Bill (Enter)',
                style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
        ),
      ),
    ),
  );
}

void _handleWhatsAppShare(BuildContext context, Sale sale, List<SaleItem> items, AppSettings settings) {
  if (sale.customerPhone != null && sale.customerPhone!.trim().isNotEmpty) {
    ShareService.instance.shareViaWhatsApp(sale, items, settings, phone: sale.customerPhone);
  } else {
    final phoneController = TextEditingController();
    showDialog(
      context: context,
      builder: (promptCtx) {
        final isDark = Theme.of(promptCtx).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.chat_rounded, color: Colors.green.shade700, size: 22),
              const SizedBox(width: 8),
              Text(
                'Send via WhatsApp',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter WhatsApp phone number:',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                autofocus: true,
                style: GoogleFonts.inter(color: isDark ? Colors.white : const Color(0xFF0F172A)),
                decoration: InputDecoration(
                  hintText: 'e.g. 0771234567 or +94771234567',
                  hintStyle: GoogleFonts.inter(color: isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                  prefixIcon: const Icon(Icons.phone),
                  filled: true,
                  fillColor: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF1F5F9),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(promptCtx),
              child: Text('Cancel', style: GoogleFonts.inter(color: isDark ? Colors.white54 : Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () {
                final phone = phoneController.text.trim();
                Navigator.pop(promptCtx);
                ShareService.instance.shareViaWhatsApp(sale, items, settings, phone: phone);
              },
              child: Text('Send WhatsApp', style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }
}

class _QuickCustomItemDialog extends StatefulWidget {
  final bool isDark;
  final void Function(String name, double price, double qty) onAdd;

  const _QuickCustomItemDialog({required this.isDark, required this.onAdd});

  @override
  State<_QuickCustomItemDialog> createState() => _QuickCustomItemDialogState();
}

class _QuickCustomItemDialogState extends State<_QuickCustomItemDialog> {
  final _nameController = TextEditingController();
  final _nameSinhalaFormatter = SinhalaInputFormatter(enabled: false);
  final _priceController = TextEditingController();
  final _qtyController = TextEditingController(text: '1');
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _qtyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return Dialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 440,
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.flash_on_rounded, color: AppTheme.primaryBlue, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Quick Custom Item (F4)',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: textColor,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: isDark ? Colors.white54 : Colors.black54),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _nameController,
                inputFormatters: [_nameSinhalaFormatter],
                style: GoogleFonts.notoSansSinhala(color: textColor),
                decoration: InputDecoration(
                  labelText: 'Item Name / Description (Optional)',
                  hintText: 'Custom Item (e.g. Service / Loose Item)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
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
                            margin: const EdgeInsets.only(right: 8),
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
                                    ? (isDark ? Colors.tealAccent : Colors.teal.shade800)
                                    : (isDark ? Colors.white70 : Colors.grey.shade700),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _priceController,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: GoogleFonts.inter(color: textColor),
                      decoration: InputDecoration(
                        labelText: 'Price (LKR)',
                        hintText: '0.00',
                        prefixText: 'Rs. ',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      validator: (v) {
                        final val = double.tryParse(v ?? '');
                        if (val == null || val <= 0) return 'Valid price required';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 1,
                    child: TextFormField(
                      controller: _qtyController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: GoogleFonts.inter(color: textColor),
                      decoration: InputDecoration(
                        labelText: 'Qty',
                        hintText: '1',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      validator: (v) {
                        final val = double.tryParse(v ?? '');
                        if (val == null || val <= 0) return 'Valid qty';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text('Cancel', style: GoogleFonts.inter(color: isDark ? Colors.white60 : Colors.black54)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
                    label: Text('Add to Cart', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
                    onPressed: () {
                      if (_formKey.currentState?.validate() == true) {
                        final rawName = _nameController.text.trim();
                        final name = rawName.isEmpty ? 'Custom Item' : rawName;
                        final price = double.parse(_priceController.text.trim());
                        final qty = double.parse(_qtyController.text.trim());
                        widget.onAdd(name, price, qty);
                        Navigator.pop(context);
                      }
                    },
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

class _QuickStockPriceDialog extends ConsumerStatefulWidget {
  final Product product;
  final bool isDark;

  const _QuickStockPriceDialog({required this.product, required this.isDark});

  @override
  ConsumerState<_QuickStockPriceDialog> createState() => _QuickStockPriceDialogState();
}

class _QuickStockPriceDialogState extends ConsumerState<_QuickStockPriceDialog> {
  late TextEditingController _nameController;
  late TextEditingController _nameSinhalaController;
  late TextEditingController _priceController;
  late TextEditingController _costPriceController;
  late TextEditingController _barcodeController;
  late TextEditingController _stockAddController;
  late TextEditingController _exactStockController;
  bool _isSettingExactStock = false;
  bool _isSaving = false;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.product.name);
    _nameSinhalaController = TextEditingController(text: widget.product.nameSinhala ?? '');
    _priceController = TextEditingController(text: widget.product.price.toStringAsFixed(2));
    _costPriceController = TextEditingController(
      text: widget.product.costPrice != null ? widget.product.costPrice!.toStringAsFixed(2) : '',
    );
    _barcodeController = TextEditingController(text: widget.product.baseBarcode ?? '');
    _stockAddController = TextEditingController(text: '0');
    _exactStockController = TextEditingController(text: widget.product.calculatedStock.toString());
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameSinhalaController.dispose();
    _priceController.dispose();
    _costPriceController.dispose();
    _barcodeController.dispose();
    _stockAddController.dispose();
    _exactStockController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_formKey.currentState?.validate() != true) return;
    setState(() => _isSaving = true);

    try {
      final name = _nameController.text.trim();
      final nameSinhala = _nameSinhalaController.text.trim();
      final price = double.parse(_priceController.text.trim());
      final costPrice = double.tryParse(_costPriceController.text.trim());
      final barcode = _barcodeController.text.trim().isEmpty ? null : _barcodeController.text.trim();

      double newStock = widget.product.stock;
      if (_isSettingExactStock) {
        newStock = double.tryParse(_exactStockController.text.trim()) ?? widget.product.stock;
      } else {
        final addQty = double.tryParse(_stockAddController.text.trim()) ?? 0.0;
        newStock += addQty;
      }

      final oldStock = widget.product.stock;
      final stockDiff = newStock - oldStock;
      String stockHistoryType = 'adjustment';
      if (stockDiff > 0.0001 && mounted) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        final choice = await StockIncreaseReasonDialog.show(
          context,
          titleItem: name,
          oldStock: oldStock,
          newStock: newStock,
          isSi: isSi,
        );
        if (choice == null) {
          if (mounted) setState(() => _isSaving = false);
          return;
        }
        stockHistoryType = choice;
      }

      final updatedProduct = widget.product.copyWith(
        name: name,
        nameSinhala: nameSinhala.isNotEmpty ? nameSinhala : null,
        price: price,
        costPrice: costPrice,
        baseBarcode: barcode,
        stock: stockDiff.abs() > 0.0001 ? oldStock : newStock,
      );

      await ref.read(productActionsProvider).updateProduct(updatedProduct);
      if (stockDiff.abs() > 0.0001 && widget.product.id != null) {
        final diffStr = stockDiff == stockDiff.roundToDouble()
            ? stockDiff.toInt().toString()
            : stockDiff.toStringAsFixed(2);
        await ref.read(productActionsProvider).adjustStock(
          productId: widget.product.id!,
          quantityChange: stockDiff,
          type: stockHistoryType,
          notes: stockHistoryType == 'purchase'
              ? 'Quick Edit: New Stock Added (+$diffStr)'
              : 'Quick Edit: Stock Correction ($oldStock -> $newStock)',
        );
      }

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('✓ Updated ${widget.product.name} successfully!', style: GoogleFonts.inter(color: Colors.white)),
          backgroundColor: AppTheme.primaryGreen,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error updating product: $e', style: GoogleFonts.inter(color: Colors.white)),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final hintColor = isDark ? Colors.white54 : const Color(0xFF64748B);
    final sectionBg = isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC);
    final borderColor = isDark ? Colors.white10 : const Color(0xFFE2E8F0);

    return Dialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 700),
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.bolt_rounded, color: AppTheme.primaryGreen, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Quick Product Update',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: textColor,
                          ),
                        ),
                        Text(
                          widget.product.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 12, color: hintColor),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: hintColor),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 16),

              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Product Name (Sinhala & English)
                      SinglishTextFormField(
                        controller: _nameController,
                        showSuggestionBanner: false,
                        style: GoogleFonts.inter(color: textColor, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'භාණ්ඩයේ නම (සිංහල / English)',
                          hintText: 'උදා: සුදු සීනි / White Sugar',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                        validator: (v) => v?.trim().isEmpty == true ? 'Required' : null,
                      ),
                      const SizedBox(height: 16),

                      // Pricing Row
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _priceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.inter(color: textColor, fontSize: 14, fontWeight: FontWeight.w600),
                              decoration: InputDecoration(
                                labelText: 'Selling Price (LKR)',
                                prefixText: 'Rs. ',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              validator: (v) {
                                final val = double.tryParse(v ?? '');
                                if (val == null || val < 0) return 'Valid price';
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _costPriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.inter(color: textColor, fontSize: 14),
                              decoration: InputDecoration(
                                labelText: 'Cost Price (LKR)',
                                prefixText: 'Rs. ',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Barcode
                      TextFormField(
                        controller: _barcodeController,
                        style: GoogleFonts.inter(color: textColor, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Barcode',
                          hintText: 'Scan or enter barcode',
                          suffixIcon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Stock Management Box
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: sectionBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.inventory_2_outlined, size: 18, color: AppTheme.primaryGreen),
                                    const SizedBox(width: 6),
                                    Text('Current Stock:', style: GoogleFonts.inter(fontSize: 13, color: hintColor)),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${widget.product.calculatedStock.toInt()} ${widget.product.unit}',
                                    style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                ChoiceChip(
                                  label: Text('+/- Adjust Stock', style: GoogleFonts.inter(fontSize: 12)),
                                  selected: !_isSettingExactStock,
                                  onSelected: (val) => setState(() => _isSettingExactStock = !val),
                                ),
                                const SizedBox(width: 8),
                                ChoiceChip(
                                  label: Text('Set Exact Count', style: GoogleFonts.inter(fontSize: 12)),
                                  selected: _isSettingExactStock,
                                  onSelected: (val) => setState(() => _isSettingExactStock = val),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (!_isSettingExactStock) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _stockAddController,
                                      keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                                      style: GoogleFonts.inter(color: textColor, fontSize: 13),
                                      decoration: InputDecoration(
                                        labelText: 'Add / Deduct Quantity',
                                        hintText: 'e.g. 10 or -5',
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                children: [
                                  for (final q in [5, 10, 25, 50, 100])
                                    ActionChip(
                                      label: Text('+$q', style: GoogleFonts.inter(fontSize: 11)),
                                      onPressed: () {
                                        final cur = double.tryParse(_stockAddController.text) ?? 0;
                                        _stockAddController.text = (cur + q).toInt().toString();
                                      },
                                    ),
                                ],
                              ),
                            ] else ...[
                              TextFormField(
                                controller: _exactStockController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: GoogleFonts.inter(color: textColor, fontSize: 13),
                                decoration: InputDecoration(
                                  labelText: 'New Exact Stock Level',
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 16),

              // Footer Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text('Full Edit Form', style: GoogleFonts.inter(fontSize: 13)),
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => AddProductScreen(product: widget.product)),
                      );
                    },
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text('Cancel', style: GoogleFonts.inter(color: hintColor)),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: _isSaving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Icon(Icons.check_rounded, size: 18),
                        label: Text('Save Update', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
                        onPressed: _isSaving ? null : _save,
                      ),
                    ],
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


