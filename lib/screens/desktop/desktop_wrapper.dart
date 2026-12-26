import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/employee.dart';
import '../../providers/customer_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/pinned_products_provider.dart';
import '../../services/database_service.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/desktop_license_service.dart';
import '../../services/sync_service.dart';
import '../../services/startup_logger.dart';
import '../../widgets/desktop_brand_splash.dart';
import '../../widgets/desktop_skeleton_loader.dart';
import '../auth/profile_picker_screen.dart';
import 'desktop_license_lock_screen.dart';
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
  bool _showBrandSplash = true;
  TerminalAuthState _authState = TerminalAuthState.unlinked;
  DesktopLicenseState? _licenseState;

  @override
  void initState() {
    super.initState();
    _loadSavedShopUid();
    // Play the crisp animated logo reveal cleanly (~1.15s) in parallel with startup
    Future.delayed(const Duration(milliseconds: 1150), () {
      if (mounted) setState(() => _showBrandSplash = false);
    });
  }

  Future<DesktopLicenseState?> _activateLicenseWithGoogle() async {
    DesktopLicenseService.instance.lastRemoteError = null;
    DesktopLicenseService.instance.lastRemoteErrorDetail = null;
    try {
      final creds = await DesktopAuthService.instance.signInWithGoogleBrowser();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kShopUidKey, creds.shopUid);
      await prefs.setString('active_shop_uid', creds.shopUid);
      if (mounted) {
        setState(() {
          _shopUid = creds.shopUid;
          _authState = TerminalAuthState.authenticated;
        });
      }
      final updated = await _checkLicense(creds.shopUid, tryOnline: true, forceRefresh: true);
      _syncShopData(creds.shopUid);
      return updated;
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '');
      DesktopLicenseService.instance.lastRemoteError = 'google-signin-failed';
      DesktopLicenseService.instance.lastRemoteErrorDetail = msg;
      debugPrint('DesktopWrapper: Google license activation error: $e');
      return _licenseState;
    }
  }

  Future<DesktopLicenseState?> _checkLicense(String shopUid, {bool tryOnline = true, bool forceRefresh = false}) async {
    try {
      final state = await DesktopLicenseService.instance.checkLicense(
        shopUid: shopUid,
        tryOnline: tryOnline,
        forceRefresh: forceRefresh,
      );
      if (mounted) {
        setState(() => _licenseState = state);
      }
      return state;
    } catch (e) {
      debugPrint('DesktopWrapper: license check error $e');
      if (mounted && _licenseState == null) {
        final now = DateTime.now();
        final fallback = DesktopLicenseState(
          status: DesktopLicenseStatus.activationRequired,
          machineId: 'UNKNOWN-MACHINE',
          shopUid: shopUid,
          expiryDate: now,
          lastVerifiedAt: now,
          isTrial: false,
          message: 'Unable to verify license status. Connect to internet and try again.',
        );
        setState(() => _licenseState = fallback);
        return fallback;
      }
      return _licenseState;
    }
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
      // Verify local license immediately (non-blocking online refresh in background)
      try {
        final localLicense = await DesktopLicenseService.instance.checkLicense(
          shopUid: saved,
          tryOnline: false,
        );
        if (mounted) {
          setState(() => _licenseState = localLicense);
        }
      } catch (e) {
        debugPrint('DesktopWrapper: initial license check error $e');
        if (mounted) {
          final now = DateTime.now();
          setState(() {
            _licenseState = DesktopLicenseState(
              status: DesktopLicenseStatus.activationRequired,
              machineId: 'UNKNOWN-MACHINE',
              shopUid: saved,
              expiryDate: now,
              lastVerifiedAt: now,
              isTrial: false,
              message: 'Unable to verify license status. Connect to internet and try again.',
            );
          });
        }
      }
      // Defer online license refresh + background sync slightly so first frame paints smoothly
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) {
          _checkLicense(saved, tryOnline: true);
          _syncShopData(saved);
        }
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

    // Determine if this session is an authenticated Owner login (Google/Email)
    // or local offline PC setup. In both cases, skip the redundant double-login
    // "Who are you? + PIN" screen and enter straight as Shop Owner!
    final authMode = DesktopAuthService.instance.credentials?.authMode;
    final isOwnerLogin = authMode == 'owner' || shopUid == 'local_pc_shop';
    if (isOwnerLogin) {
      try {
        await DatabaseService.instance.ensureOwnerExists(1);
        final employees = await DatabaseService.instance.getAllEmployees(1);
        final owner = employees.where((e) => e.role == EmployeeRole.owner && e.status == EmployeeStatus.active).firstOrNull;
        if (owner != null) {
          await ref.read(currentEmployeeProvider.notifier).selectEmployee(owner);
        }
      } catch (e) {
        debugPrint('DesktopWrapper: auto-select owner notice: $e');
      }
    }

    // Enter the app immediately instead of blocking on cloud sync
    if (mounted) {
      setState(() => _shopUid = shopUid);
    }

    // Initialize / verify 30-day free trial or active license silently in background
    _checkLicense(shopUid, tryOnline: true);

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
    // Non-destructive return to the shop connection screen!
    // NEVER wipe local SQLite database here (full data wipe is restricted to
    // Settings → Sign Out where the owner explicitly types "SIGN OUT").
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kShopUidKey);
    await prefs.remove('active_shop_uid');
    await prefs.remove('current_employee_id');
    await ref.read(currentEmployeeProvider.notifier).logout();
    try {
      await DesktopAuthService.instance.signOut();
    } catch (e) {
      debugPrint('DesktopWrapper: DesktopAuthService signOut error: $e');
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
    if (_showBrandSplash || _isLoading) {
      child = const DesktopBrandSplash(
        key: ValueKey('brand_splash'),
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
    } else if (_licenseState != null && _licenseState!.isLocked) {
      // License expired, suspended, offline grace exceeded, or clock tampered
      final shopUid = _shopUid!;
      child = DesktopLicenseLockScreen(
        key: const ValueKey('license_lock'),
        licenseState: _licenseState!,
        onRetryOnline: () => _checkLicense(shopUid, tryOnline: true, forceRefresh: true),
        onActivateKey: (key) async {
          final ok = await DesktopLicenseService.instance.activateWithOfflineKey(
            key: key,
            shopUid: shopUid,
          );
          if (ok) {
            await _checkLicense(shopUid, tryOnline: false);
          }
          return ok;
        },
      );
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
          return DesktopShell(
            key: const ValueKey('desktop_shell'),
            licenseState: _licenseState,
            onVerifyLicense: _shopUid != null
                ? () => _checkLicense(_shopUid!, tryOnline: true, forceRefresh: true)
                : null,
            onGoogleActivateLicense: _activateLicenseWithGoogle,
          );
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
