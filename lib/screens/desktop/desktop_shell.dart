import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';
import 'dart:io';
import '../../config/theme.dart';
import '../../models/employee.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/minimized_product_draft_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/auto_backup_service.dart';
import '../../services/cash_drawer_service.dart';
import '../../services/desktop_license_service.dart';
import '../../services/seasonal_theme_service.dart';
import '../../services/sync_service.dart';
import '../../services/startup_logger.dart';
import '../../services/windows_update_service.dart';
import '../../widgets/desktop_license_banner.dart';
import '../../widgets/seasonal_ambient_overlay.dart';
import '../../widgets/update_dialog.dart';
import '../../utils/pos_l10n.dart';
import 'desktop_ask_view.dart';
import 'desktop_customers_view.dart';
import 'desktop_batch_management_view.dart';
import 'desktop_dashboard_view.dart';
import 'desktop_expenses_view.dart';
import 'desktop_inventory_view.dart';
import 'desktop_pos_screen.dart';
import 'desktop_sales_view.dart';
import 'desktop_settings_view.dart';
import 'desktop_staff_access_view.dart';
import '../stock/add_product_screen.dart';
import 'desktop_suppliers_view.dart';
import 'desktop_switch_account_screen.dart';
import 'desktop_timeline_view.dart';
import '../../widgets/store_logo_widget.dart';
import '../../widgets/hover_highlight.dart';

import '../../providers/desktop_nav_provider.dart';
export '../../providers/desktop_nav_provider.dart';

/// Master Desktop Shell for QuickBill Desktop POS
/// Provides:
/// - Persistent, resizable sidebar navigation across all features
/// - Sized-up (expanded) mode and icon-only (collapsed) rail mode
/// - Interactive drag handle to resize the sidebar dynamically
/// - Cart state preservation using [IndexedStack]
/// - Hardware keyboard function key handlers (F1-F11)
/// - Background cloud sync management
/// - Lock screen & Cash Drawer ejectors
class DesktopShell extends ConsumerStatefulWidget {
  final DesktopLicenseState? licenseState;
  final Future<DesktopLicenseState?> Function()? onVerifyLicense;
  final Future<DesktopLicenseState?> Function()? onGoogleActivateLicense;

  const DesktopShell({
    super.key,
    this.licenseState,
    this.onVerifyLicense,
    this.onGoogleActivateLicense,
  });

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell> {
  final FocusNode _keyboardFocusNode = FocusNode();
  bool _isDragging = false;
  Timer? _backupDelayTimer;
  Timer? _updateDelayTimer;
  Timer? _idleTimer;
  bool _isPosIdle = false;
  static const Duration _kIdleActivationDelay = Duration(seconds: 6);

  static const double _kCollapsedWidth = 68.0;
  static const double _kMinExpandedWidth = 180.0;
  static const double _kMaxExpandedWidth = 360.0;
  static const double _kDefaultExpandedWidth = 240.0;

  @override
  void initState() {
    super.initState();
    StartupLogger.log('DesktopShell: Dashboard initialization started');
    _loadSidebarPreferences();

    // Ensure cloud sync is running on desktop
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        ref.read(syncServiceProvider).startSync();
        StartupLogger.log('DesktopShell: SyncService background sync triggered');
      } catch (e) {
        debugPrint('Desktop background sync startup: $e');
        StartupLogger.log('DesktopShell: SyncService startup notice: $e');
      }
      StartupLogger.log('DesktopShell: Dashboard navigation ready (initial view: POS)');
    });

    // Run silent once-per-day offline SQLite backup in background
    _backupDelayTimer = Timer(const Duration(seconds: 6), () {
      AutoBackupService.instance.runDailyBackupIfDue();
    });

    // Start idle timer so seasonal ambient effects gently appear only when idle
    _resetIdleTimer();

    // Check for Windows desktop updates in background
    if (Platform.isWindows) {
      _updateDelayTimer = Timer(const Duration(seconds: 4), () async {
        if (!mounted) return;
        try {
          final updateInfo = await WindowsUpdateService.instance.checkForUpdate();
          if (updateInfo.hasUpdate && mounted) {
            UpdateDialog.show(context, updateInfo);
          }
        } catch (e) {
          debugPrint('Auto-update background check notice: $e');
        }
      });
    }
  }

  Future<void> _loadSidebarPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedCollapsed = prefs.getBool('desktop_sidebar_collapsed') ?? false;
      final savedWidth = prefs.getDouble('desktop_sidebar_width') ?? _kDefaultExpandedWidth;

      if (mounted) {
        ref.read(desktopSidebarCollapsedProvider.notifier).state = savedCollapsed;
        ref.read(desktopSidebarWidthProvider.notifier).state = savedWidth.clamp(_kMinExpandedWidth, _kMaxExpandedWidth);
      }
    } catch (_) {}
  }

  Future<void> _persistSidebarCollapsed(bool collapsed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('desktop_sidebar_collapsed', collapsed);
    } catch (_) {}
  }

  Future<void> _persistSidebarWidth(double width) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('desktop_sidebar_width', width);
    } catch (_) {}
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    if (_isPosIdle && mounted) {
      setState(() => _isPosIdle = false);
    }
    _idleTimer = Timer(_kIdleActivationDelay, () {
      if (mounted && !_isPosIdle) {
        setState(() => _isPosIdle = true);
      }
    });
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _backupDelayTimer?.cancel();
    _updateDelayTimer?.cancel();
    try {
      ref.read(syncServiceProvider).stopSync();
    } catch (_) {}
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  bool _canAccessTab(Employee? emp, int index) {
    if (emp == null) return false;
    switch (index) {
      case 0: // POS Terminal
      case 3: // Invoices & Sales
      case 4: // Customers
        return true;
      case 1: // Dashboard
      case 6: // Expenses
      case 9: // Timeline
      case 10: // Ask QuickBill
        return emp.canViewReports;
      case 2: // Inventory
      case 5: // Suppliers & Purchases
      case 8: // Batches
        return emp.canManageInventory;
      case 7: // Settings
        return emp.canManageEmployees || emp.isAdmin;
      case 11: // Staff & Access (Owner Only)
        return emp.isAdmin;
      default:
        return false;
    }
  }

  void _navigateTo(int index) {
    final currentEmp = ref.read(currentEmployeeProvider).value;
    if (!_canAccessTab(currentEmp, index)) {
      if (mounted) {
        final isSi = ref.read(settingsProvider).languageCode == 'si';
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? 'මෙම පිටුවට පිවිසීමට ඔබට අවසර නැත (Owner අවසරය අවශ්‍යයි).'
                  : 'Access denied: your account does not have permission for this section.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    if (ref.read(desktopNavIndexProvider) == index) return;
    ref.read(desktopNavIndexProvider.notifier).state = index;
  }

  void _toggleSidebar() {
    final current = ref.read(desktopSidebarCollapsedProvider);
    final next = !current;
    ref.read(desktopSidebarCollapsedProvider.notifier).state = next;
    _persistSidebarCollapsed(next);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    _resetIdleTimer();

    final key = event.logicalKey;

    // Switch to Ask QuickBill tab: Ctrl+K / Cmd+K
    if (key == LogicalKeyboardKey.keyK &&
        (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) {
      _navigateTo(10);
      return KeyEventResult.handled;
    }

    // Toggle sidebar collapse: F11 or Ctrl+[ / Cmd+[ or Ctrl+B / Cmd+B
    if (key == LogicalKeyboardKey.f11 ||
        ((key == LogicalKeyboardKey.bracketLeft || key == LogicalKeyboardKey.keyB) &&
            (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed))) {
      _toggleSidebar();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.f1) {
      _navigateTo(0); // POS Terminal
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f2) {
      _navigateTo(1); // Dashboard
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f3) {
      _navigateTo(2); // Inventory
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f4) {
      _navigateTo(3); // Sales
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f5) {
      _navigateTo(4); // Customers
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f6) {
      _navigateTo(5); // Suppliers & Purchases
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f7) {
      _navigateTo(6); // Operating Expenses
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f8) {
      _lockTerminal();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f9) {
      _ejectCashDrawer();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f10) {
      _navigateTo(7); // Settings
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.f12) {
      _navigateTo(9); // Timeline
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _ejectCashDrawer() async {
    final currentEmp = ref.read(currentEmployeeProvider).value;
    final settings = ref.read(settingsProvider);
    if (currentEmp != null && !currentEmp.canManageCashDrawer) {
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
    final posL10n = PosL10n.of(settings.languageCode);
    final res = await CashDrawerService.instance.openCashDrawer(settings, isManual: true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.success ? posL10n.drawerEjected : 'Cash Drawer: ${res.message}'),
          backgroundColor: res.success ? AppTheme.primaryGreen : Colors.orange.shade800,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _lockTerminal() {
    ref.read(currentEmployeeProvider.notifier).logout();
  }

  void _openSwitchAccount() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const DesktopSwitchAccountScreen(),
      ),
    );
  }

  Widget _buildSecondaryTab(int index) {
    switch (index) {
      case 1:
        return DesktopDashboardView(onNavigateTo: _navigateTo);
      case 2:
        return const DesktopInventoryView();
      case 3:
        return const DesktopSalesView();
      case 4:
        return const DesktopCustomersView();
      case 5:
        return const DesktopSuppliersView();
      case 6:
        return const DesktopExpensesView();
      case 7:
        return const DesktopSettingsView();
      case 8:
        return const DesktopBatchManagementView();
      case 9:
        return const DesktopTimelineView();
      case 10:
        return DesktopAskView(onNavigateTo: _navigateTo);
      case 11:
        return const DesktopStaffAccessView();
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final currentEmp = ref.watch(currentEmployeeProvider).value;
    final selectedBranch = ref.watch(branchProvider).selectedBranch;

    final isCollapsed = ref.watch(desktopSidebarCollapsedProvider);
    final sidebarWidth = ref.watch(desktopSidebarWidthProvider);
    final rawSelectedIndex = ref.watch(desktopNavIndexProvider);
    final selectedIndex = _canAccessTab(currentEmp, rawSelectedIndex) ? rawSelectedIndex : 0;
    final seasonOverride = ref.watch(seasonalThemeOverrideProvider);
    final seasonalTheme = SeasonalThemeService.resolve(override: seasonOverride);
    final activeAccent = seasonalTheme.isActive ? seasonalTheme.primaryAccent : AppTheme.primaryGreen;

    final effectiveWidth = isCollapsed ? _kCollapsedWidth : sidebarWidth;
    final sidebarBg = isDark ? const Color(0xFF161B26) : const Color(0xFFF8FAFC);
    final sidebarBorder = isDark ? const Color(0xFF242B3D) : const Color(0xFFE2E8F0);

    return Focus(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _resetIdleTimer(),
        onPointerMove: (_) => _resetIdleTimer(),
        onPointerHover: (_) => _resetIdleTimer(),
        onPointerSignal: (_) => _resetIdleTimer(),
        child: Scaffold(
          body: Stack(
          children: [
            Row(
          children: [
            // Collapsible / Resizable Navigation Sidebar
            AnimatedContainer(
              duration: _isDragging ? Duration.zero : const Duration(milliseconds: 200),
              curve: Curves.easeInOutCubic,
              width: effectiveWidth,
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                color: sidebarBg,
                border: Border(right: BorderSide(color: sidebarBorder)),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final showCollapsed = constraints.maxWidth < 140;
                  return Column(
                    children: [
                      // Top Branding / Header with Collapse/Expand Toggle
                      if (showCollapsed)
                        _buildCollapsedHeader(settings, posL10n)
                      else
                        _buildExpandedHeader(settings, selectedBranch?.name ?? 'Main Branch', posL10n),

                      const Divider(height: 1, color: Color(0xFF334155)),

                      // Nav items list
                      Expanded(
                        child: ListView(
                          padding: EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: showCollapsed ? 6 : 8,
                          ),
                          children: [
                            _buildNavItem(0, posL10n.posTerminal, Icons.point_of_sale_rounded, 'F1', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canViewReports)
                              _buildNavItem(1, posL10n.dashboardNav, Icons.analytics_rounded, 'F2', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canManageInventory)
                              _buildNavItem(2, posL10n.inventoryNav, Icons.inventory_2_rounded, 'F3', showCollapsed, selectedIndex),
                            _buildNavItem(3, posL10n.invoicesAndSalesNav, Icons.receipt_long_rounded, 'F4', showCollapsed, selectedIndex),
                            _buildNavItem(4, posL10n.customersNav, Icons.people_alt_rounded, 'F5', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canManageInventory)
                              _buildNavItem(5, posL10n.suppliersGrnNav, Icons.local_shipping_rounded, 'F6', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canViewReports)
                              _buildNavItem(6, posL10n.expensesNav, Icons.payments_rounded, 'F7', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canManageInventory)
                              _buildNavItem(8, 'Batches', Icons.layers_rounded, 'F8', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canViewReports)
                              _buildNavItem(9, posL10n.timelineNavLabel, Icons.timeline_rounded, 'F12', showCollapsed, selectedIndex),
                            if (currentEmp != null && currentEmp.canViewReports)
                              _buildNavItem(10, settings.languageCode == 'si' ? 'අහන්න (Ask)' : 'Ask QuickBill', Icons.auto_awesome_rounded, 'Ctrl+K', showCollapsed, selectedIndex),
                            if (currentEmp != null && (currentEmp.canManageEmployees || currentEmp.isAdmin)) ...[
                              const SizedBox(height: 8),
                              const Divider(height: 1, color: Color(0xFF334155)),
                              const SizedBox(height: 8),
                              if (currentEmp.isAdmin)
                                _buildNavItem(11, 'Staff & Access', Icons.admin_panel_settings_rounded, 'F9', showCollapsed, selectedIndex),
                              _buildNavItem(7, posL10n.settingsNav, Icons.settings_rounded, 'F10', showCollapsed, selectedIndex),
                            ],
                          ],
                        ),
                      ),

                      // Bottom Utilities & Profile
                      if (showCollapsed)
                        _buildCollapsedFooter(currentEmp, posL10n)
                      else
                        _buildExpandedFooter(currentEmp, posL10n),
                    ],
                  );
                },
              ),
            ),

            // Interactive Drag Handle on the right edge of sidebar
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) => setState(() => _isDragging = true),
                onHorizontalDragEnd: (_) {
                  setState(() => _isDragging = false);
                  _persistSidebarWidth(ref.read(desktopSidebarWidthProvider));
                },
                onHorizontalDragCancel: () => setState(() => _isDragging = false),
                onHorizontalDragUpdate: (details) {
                  final curWidth = ref.read(desktopSidebarWidthProvider);
                  final collapsed = ref.read(desktopSidebarCollapsedProvider);
                  final targetWidth = (collapsed ? _kCollapsedWidth : curWidth) + details.delta.dx;

                  if (targetWidth < 120.0) {
                    if (!collapsed) {
                      ref.read(desktopSidebarCollapsedProvider.notifier).state = true;
                      _persistSidebarCollapsed(true);
                    }
                  } else {
                    final clamped = targetWidth.clamp(_kMinExpandedWidth, _kMaxExpandedWidth);
                    if (collapsed) {
                      ref.read(desktopSidebarCollapsedProvider.notifier).state = false;
                      _persistSidebarCollapsed(false);
                    }
                    ref.read(desktopSidebarWidthProvider.notifier).state = clamped;
                  }
                },
                onDoubleTap: _toggleSidebar,
                child: Container(
                  width: 6,
                  color: Colors.transparent,
                  child: Center(
                    child: Container(
                      width: 1.5,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _isDragging ? AppTheme.primaryGreen : Colors.white12,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Main Content Area with IndexedStack to PRESERVE cart state
            Expanded(
              child: Column(
                children: [
                  if (DesktopLicenseBanner.shouldShow(widget.licenseState))
                    DesktopLicenseBanner(
                      licenseState: widget.licenseState!,
                      onVerifyPressed: widget.onVerifyLicense,
                      onGoogleSignInPressed: widget.onGoogleActivateLicense,
                      isSi: posL10n.isSi,
                    ),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Keep ONLY the POS tab mounted permanently for instant checkout;
                        // pause its tickers/animations while another tab is active.
                        Offstage(
                          offstage: selectedIndex != 0,
                          child: TickerMode(
                            enabled: selectedIndex == 0,
                            child: const DesktopPosScreen(),
                          ),
                        ),
                        // Mount secondary tabs on demand & dispose them when switching away
                        // so 11 heavy screens (charts, tables, controllers) never sit idle in RAM.
                        if (selectedIndex != 0)
                          Positioned.fill(
                            child: _buildSecondaryTab(selectedIndex),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        // Full-screen non-blocking seasonal ambient effects (ONLY active while idle & animations ON!)
        if (seasonalTheme.isActive && settings.enableAnimations)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _isPosIdle ? 1.0 : 0.0,
                duration: Duration(milliseconds: _isPosIdle ? 900 : 350),
                curve: Curves.easeInOut,
                child: SeasonalAmbientOverlay(
                  theme: seasonalTheme,
                  isDark: isDark,
                  active: _isPosIdle,
                ),
              ),
            ),
          ),
        // Minimized Add/Edit Product floating pill (1-click resume from any desktop tab)
        Consumer(
          builder: (context, ref, _) {
            final draft = ref.watch(minimizedProductDraftProvider);
            if (draft == null) return const SizedBox.shrink();
            final isSi = posL10n.isSi;
            return Positioned(
              left: effectiveWidth + 16,
              bottom: kDebugMode ? 56 : 16,
              child: Material(
                elevation: 8,
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.75),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: () {
                          final savedDraft = draft;
                          ref.read(minimizedProductDraftProvider.notifier).state = null;
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AddProductScreen(
                                product: savedDraft.editingProduct,
                                restoreDraft: savedDraft,
                              ),
                            ),
                          );
                        },
                        borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(13)),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.inventory_2_rounded,
                                  size: 16,
                                  color: Color(0xFFF59E0B),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      isSi
                                          ? 'තැබූ භාණ්ඩය (විවෘත කරන්න)'
                                          : 'Minimized Product (Resume)',
                                      style: GoogleFonts.notoSansSinhala(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFFF59E0B),
                                      ),
                                    ),
                                    Text(
                                      draft.displayLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.notoSansSinhala(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 28,
                        color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                      ),
                      Tooltip(
                        message: isSi ? 'ඉවත් කරන්න' : 'Discard draft',
                        child: InkWell(
                          onTap: () => ref
                              .read(minimizedProductDraftProvider.notifier)
                              .state = null,
                          borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(13)),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 10, vertical: 12),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: Colors.redAccent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        // Developer-only live season preview switcher (positioned clear of POS Checkout button; hidden in release builds)
        if (kDebugMode)
          Positioned(
            left: effectiveWidth + 16,
            bottom: 14,
            child: PopupMenuButton<String>(
              tooltip: 'DEV ONLY: Preview Seasonal Ambient Effect',
              onSelected: (val) {
                if (val == 'auto') {
                  ref.read(seasonalThemeOverrideProvider.notifier).state = null;
                } else {
                  final id = RetailSeasonId.values.firstWhere((e) => e.name == val);
                  ref.read(seasonalThemeOverrideProvider.notifier).state = id;
                }
                // Show preview immediately in debug mode without waiting 6s idle
                _idleTimer?.cancel();
                setState(() => _isPosIdle = true);
              },
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'auto',
                  child: Row(
                    children: [
                      Icon(Icons.auto_mode_rounded, size: 16, color: seasonOverride == null ? activeAccent : Colors.grey),
                      const SizedBox(width: 8),
                      const Text('Auto (Today)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                ...SeasonalThemeService.allSeasons.map(
                  (s) => PopupMenuItem(
                    value: s.id.name,
                    child: Row(
                      children: [
                        Text(s.emoji, style: const TextStyle(fontSize: 15)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            posL10n.isSi ? s.titleSi : s.titleEn,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: seasonOverride == s.id ? FontWeight.w800 : FontWeight.w500,
                              color: seasonOverride == s.id ? s.primaryAccent : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: RetailSeasonId.none.name,
                  child: Row(
                    children: [
                      Icon(Icons.visibility_off_outlined, size: 16, color: seasonOverride == RetailSeasonId.none ? Colors.redAccent : Colors.grey),
                      const SizedBox(width: 8),
                      const Text('Off (Normal)', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
              ],
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(20),
                color: isDark ? const Color(0xFF1E293B).withValues(alpha: 0.9) : Colors.white.withValues(alpha: 0.92),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: activeAccent.withValues(alpha: 0.6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(seasonalTheme.isActive ? seasonalTheme.emoji : '🎨', style: const TextStyle(fontSize: 13)),
                      const SizedBox(width: 5),
                      Text(
                        'DEV Season',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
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
      ),
    );
  }

  // ─── Header: Collapsed (Icon-only) ─────────────────────────────────────────

  Widget _buildCollapsedHeader(AppSettings settings, PosL10n posL10n) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Tooltip(
            message: '${posL10n.expandSidebar} (Ctrl+[)',
            child: InkWell(
              onTap: _toggleSidebar,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: StoreLogoWidget(
                  logoUrl: settings.shopLogoUrl,
                  size: 32,
                  borderRadius: 8,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: '${posL10n.expandSidebar} (Ctrl+[)',
            child: IconButton(
              icon: const Icon(Icons.menu_rounded, color: Color(0xFF94A3B8), size: 20),
              onPressed: _toggleSidebar,
              splashRadius: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Header: Expanded (Sized-up) ───────────────────────────────────────────

  Widget _buildExpandedHeader(AppSettings settings, String branchName, PosL10n posL10n) {
    final title = settings.shopName.trim().isNotEmpty
        ? settings.shopName.trim()
        : 'QuickBill POS';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Row(
        children: [
          StoreLogoWidget(
            logoUrl: settings.shopLogoUrl,
            size: 34,
            borderRadius: 8,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white
                        : const Color(0xFF0F172A),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  branchName,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: const Color(0xFF94A3B8),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Tooltip(
            message: '${posL10n.collapseSidebar} (Ctrl+[)',
            child: IconButton(
              icon: const Icon(Icons.menu_open_rounded, color: Color(0xFF94A3B8), size: 20),
              onPressed: _toggleSidebar,
              splashRadius: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Navigation Items ───────────────────────────────────────────────────────

  Widget _buildNavItem(
    int index,
    String label,
    IconData icon,
    String shortcut,
    bool isCollapsed,
    int selectedIndex,
  ) {
    final isSelected = selectedIndex == index;

    if (isCollapsed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Tooltip(
          message: '$label ($shortcut)',
          preferBelow: false,
          verticalOffset: 20,
          waitDuration: const Duration(milliseconds: 250),
          child: HoverHighlight(
            hoverScale: 1.04,
            builder: (context, isHovered) {
              final bg = isSelected
                  ? AppTheme.primaryGreen
                  : (isHovered
                      ? AppTheme.primaryGreen.withValues(alpha: 0.14)
                      : Colors.transparent);
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => _navigateTo(index),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 48,
                    height: 44,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(10),
                      border: isHovered && !isSelected
                          ? Border.all(
                              color: AppTheme.primaryGreen.withValues(alpha: 0.4))
                          : null,
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: AppTheme.primaryGreen.withValues(alpha: 0.35),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null,
                    ),
                    child: Center(
                      child: Icon(
                        icon,
                        color: isSelected
                            ? Colors.white
                            : (isHovered
                                ? AppTheme.primaryGreen
                                : const Color(0xFF94A3B8)),
                        size: 21,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    return HoverHighlight(
      builder: (context, isHovered) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final bg = isSelected
            ? AppTheme.primaryGreen
            : (isHovered
                ? (isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : AppTheme.primaryGreen.withValues(alpha: 0.08))
                : Colors.transparent);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: isHovered && !isSelected
                ? Border.all(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.32))
                : null,
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _navigateTo(index),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      color: isSelected
                          ? Colors.white
                          : (isHovered
                              ? AppTheme.primaryGreen
                              : const Color(0xFF94A3B8)),
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: isSelected || isHovered
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isSelected
                              ? Colors.white
                              : (isHovered
                                  ? (isDark ? Colors.white : const Color(0xFF0F172A))
                                  : (isDark
                                      ? const Color(0xFFCBD5E1)
                                      : const Color(0xFF334155))),
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white.withValues(alpha: 0.25)
                        : (Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFE2E8F0)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    shortcut,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: isSelected
                          ? Colors.white
                          : (Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF475569)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
      },
    );
  }

  // ─── Footer: Collapsed (Icon-only) ─────────────────────────────────────────

  Widget _buildCollapsedFooter(Employee? currentEmp, PosL10n posL10n) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF0B132B),
        border: Border(top: BorderSide(color: Color(0xFF334155))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: posL10n.openCashDrawerTooltip,
            child: IconButton(
              icon: const Icon(Icons.point_of_sale_rounded, size: 18, color: AppTheme.primaryGreen),
              onPressed: _ejectCashDrawer,
              splashRadius: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
          ),
          Tooltip(
            message: posL10n.expandSidebar,
            child: IconButton(
              icon: const Icon(Icons.chevron_right_rounded, size: 20, color: Color(0xFF94A3B8)),
              onPressed: _toggleSidebar,
              splashRadius: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
          ),
          if (currentEmp != null) ...[
            const SizedBox(height: 4),
            Tooltip(
              message: '${currentEmp.name} (${currentEmp.role.name.toUpperCase()}) • Switch Account',
              child: InkWell(
                onTap: _openSwitchAccount,
                customBorder: const CircleBorder(),
                child: CircleAvatar(
                  radius: 14,
                  backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                  child: Text(
                    currentEmp.name.isNotEmpty ? currentEmp.name[0].toUpperCase() : 'U',
                    style: const TextStyle(color: AppTheme.primaryGreen, fontWeight: FontWeight.bold, fontSize: 11),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  // ─── Footer: Expanded (Sized-up) ───────────────────────────────────────────

  Widget _buildExpandedFooter(Employee? currentEmp, PosL10n posL10n) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: Color(0xFF0B132B),
        border: Border(top: BorderSide(color: Color(0xFF334155))),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.point_of_sale_rounded, size: 18, color: AppTheme.primaryGreen),
                  tooltip: posL10n.openCashDrawerTooltip,
                  onPressed: _ejectCashDrawer,
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, size: 20, color: Color(0xFF94A3B8)),
                  tooltip: posL10n.collapseSidebar,
                  onPressed: _toggleSidebar,
                ),
              ],
            ),
          ),
          if (currentEmp != null) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: _openSwitchAccount,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                      child: Text(
                        currentEmp.name.isNotEmpty ? currentEmp.name[0].toUpperCase() : 'U',
                        style: const TextStyle(color: AppTheme.primaryGreen, fontWeight: FontWeight.bold, fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            currentEmp.name,
                            style: GoogleFonts.plusJakartaSans(
                              color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white
                          : const Color(0xFF0F172A),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            currentEmp.role.name.toUpperCase(),
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFF94A3B8),
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
