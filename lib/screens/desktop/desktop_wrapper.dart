import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/customer_provider.dart';
import '../../providers/employee_provider.dart';
import '../../services/auth_service.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/sync_service.dart';
import '../../services/startup_logger.dart';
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
      _syncShopData(saved);
    }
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

    // Download employees and products from Firestore into local state
    await _syncShopData(shopUid);

    if (mounted) {
      setState(() => _shopUid = shopUid);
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
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F172A),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    // Revoked / Expired → show clear re-pairing screen
    if (_authState == TerminalAuthState.revoked) {
      return Scaffold(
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
    }

    // Not linked → show QR
    if (_shopUid == null) {
      StartupLogger.log('DesktopWrapper: shopUid is null -> mounting DesktopQrLinkScreen');
      return DesktopQrLinkScreen(onLinked: _onLinked);
    }

    // Linked — check if a cashier profile has been selected
    final currentEmployeeAsync = ref.watch(currentEmployeeProvider);
    return currentEmployeeAsync.when(
      data: (employee) {
        if (employee == null) {
          // No cashier selected → show profile/PIN picker
          StartupLogger.log('DesktopWrapper: shopUid is $_shopUid, employee is null -> mounting ProfilePickerScreen');
          return ProfilePickerScreen(onSignOut: _unlink);
        }
        // Cashier selected → full Desktop Shell with POS, Inventory, Sales, Customers, Settings
        StartupLogger.log('DesktopWrapper: cashier selected (${employee.name}) -> mounting DesktopShell');
        return const DesktopShell();
      },
      loading: () {
        StartupLogger.log('DesktopWrapper: loading employee session...');
        return const Scaffold(
          backgroundColor: Color(0xFF0F172A),
          body: Center(child: CircularProgressIndicator()),
        );
      },
      error: (e, st) {
        StartupLogger.logError('DesktopWrapper: currentEmployeeProvider error', e, st);
        return DesktopQrLinkScreen(onLinked: _onLinked);
      },
    );
  }
}
