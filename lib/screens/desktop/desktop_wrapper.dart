import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/customer_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/pinned_products_provider.dart';
import '../../services/auth_service.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/sync_service.dart';
import '../../services/startup_logger.dart';
import '../../widgets/desktop_skeleton_loader.dart';
import '../auth/profile_picker_screen.dart';
import 'desktop_qr_link_screen.dart';
import 'desktop_shell.dart';

const _kShopUidKey = 'desktop_shop_uid';

/// Root wrapper for the Windows desktop app.
/// Handles three states:
///   1. Not linked → show QR code to link shop
///   2. Linked but no cashier selected → show profile picker (PIN screen)
///   3. Fully ready → show the full POS screen
class DesktopWrapper extends ConsumerStatefulWidget {
  const DesktopWrapper({super.key});

  @override
  ConsumerState<DesktopWrapper> createState() => _DesktopWrapperState();
}

class _DesktopWrapperState extends ConsumerState<DesktopWrapper> {
  String? _shopUid;
  bool _isLoading = true;
  TerminalAuthState _authState = TerminalAuthState.unlinked;

  @override
  void initState() {
    super.initState();
    _loadSavedShopUid();
  }

  Future<void> _loadSavedShopUid() async {
    StartupLogger.log('DesktopWrapper: _loadSavedShopUid() restoring DesktopAuthService session');
    final authState = await DesktopAuthService.instance.restoreSession();
    final prefs = await SharedPreferences.getInstance();

    if (authState == TerminalAuthState.revoked || authState == TerminalAuthState.expired) {
      await prefs.remove(_kShopUidKey);
      await prefs.remove('active_shop_uid');
      setState(() {
        _authState = authState;
        _shopUid = null;
        _isLoading = false;
      });
      return;
    }

    final saved = DesktopAuthService.instance.shopUid ?? prefs.getString(_kShopUidKey);
    StartupLogger.log('DesktopWrapper: loaded shopUid = $saved (authState: $authState)');
    if (saved != null) {
      await prefs.setString('active_shop_uid', saved);
      // Defer background sync slightly so the first UI frame paints smoothly without boot stalls.
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) _syncShopData(saved);
      });
    }
    if (!mounted) return;
    setState(() {
      _authState = authState;
      _shopUid = saved;
      _isLoading = false;
    });
    StartupLogger.log('DesktopWrapper: _isLoading set to false');
  }

  Future<void> _onLinked(String shopUid) async {
    // Persist the shopUid so we don't need to re-scan on next launch
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kShopUidKey, shopUid);
    await prefs.setString('active_shop_uid', shopUid);

    // Enter the app immediately instead of blocking on cloud sync
    if (mounted) {
      setState(() => _shopUid = shopUid);
    }

    // Download employees and products from Firestore in the background
    if (shopUid != 'local_pc_shop') {
      _syncShopData(shopUid);
      ref.read(pinnedProductsProvider.notifier).refreshFromCloud();
    }
  }

  Future<void> _syncShopData(String shopUid) async {
    // Trigger a lightweight sync of employees, products, and customers from Firestore
    try {
      final syncService = ref.read(syncServiceProvider);
      await syncService.syncEssentialData();
      syncService.startSync();
      ref.invalidate(employeeListProvider);
      ref.invalidate(customersProvider);
      debugPrint('DesktopWrapper: synced shop data for $shopUid');
    } catch (e) {
      debugPrint('DesktopWrapper: sync error $e');
    }
  }

  Future<void> _unlink() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kShopUidKey);
    await prefs.remove('active_shop_uid');
    await prefs.remove('current_employee_id');
    await ref.read(currentEmployeeProvider.notifier).logout();
    await DesktopAuthService.instance.signOut();
    try {
      await AuthService.instance.signOut();
    } catch (e) {
      debugPrint('DesktopWrapper: signOut error: $e');
    }
    if (mounted) {
      setState(() {
        _shopUid = null;
        _authState = TerminalAuthState.unlinked;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (_isLoading) {
      child = const DesktopSkeletonLoader(
        key: ValueKey('loading_session'),
        statusText: 'QuickBill POS ආරම්භ කරමින්…',
      );
    } else if (_authState == TerminalAuthState.revoked) {
      // Revoked / Expired → show clear re-pairing screen
      child = Scaffold(
        key: const ValueKey('revoked'),
        backgroundColor: const Color(0xFF0F172A),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.gpp_bad_rounded, color: Colors.redAccent, size: 64),
              const SizedBox(height: 16),
              const Text(
                'Terminal Access Revoked',
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'This POS terminal was revoked by the shop owner. Please pair again.',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => setState(() => _authState = TerminalAuthState.unlinked),
                child: const Text('Pair Terminal Again'),
              ),
            ],
          ),
        ),
      );
    } else if (_shopUid == null) {
      // Not linked → show QR
      StartupLogger.log('DesktopWrapper: shopUid is null -> mounting DesktopQrLinkScreen');
      child = DesktopQrLinkScreen(key: const ValueKey('qr_link'), onLinked: _onLinked);
    } else {
      // Linked — check if a cashier profile has been selected
      final currentEmployeeAsync = ref.watch(currentEmployeeProvider);
      child = currentEmployeeAsync.when(
        data: (employee) {
          if (employee == null) {
            StartupLogger.log('DesktopWrapper: shopUid is $_shopUid, employee is null -> mounting ProfilePickerScreen');
            return ProfilePickerScreen(key: const ValueKey('profile_picker'), onSignOut: _unlink);
          }
          StartupLogger.log('DesktopWrapper: cashier selected (${employee.name}) -> mounting DesktopShell');
          return const DesktopShell(key: ValueKey('desktop_shell'));
        },
        loading: () {
          StartupLogger.log('DesktopWrapper: loading employee session...');
          return const DesktopSkeletonLoader(
            key: ValueKey('loading_employee'),
            statusText: 'වැඩබිම සූදානම් කරමින්…',
          );
        },
        error: (e, st) {
          StartupLogger.logError('DesktopWrapper: currentEmployeeProvider error', e, st);
          return DesktopQrLinkScreen(key: const ValueKey('qr_error'), onLinked: _onLinked);
        },
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }
}
