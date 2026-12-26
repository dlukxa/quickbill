import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/purchase.dart';
import '../models/purchase_item.dart';
import '../models/expense.dart';
import '../models/employee.dart';
import '../models/branch.dart';
import '../services/database_service.dart';
import 'auth_service.dart';
import 'stock_alert_service.dart';
import 'local_media_storage_service.dart';
import 'sync_gateway.dart';
import 'desktop_auth_service.dart';
import 'desktop_cloud_sync_service.dart';
import '../providers/product_provider.dart';
import '../providers/sale_provider.dart';
import '../providers/customer_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/report_provider.dart';
import '../providers/supplier_provider.dart';
import '../models/discount.dart';
import '../providers/employee_provider.dart';
import '../providers/preference_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/branch_provider.dart';
import '../providers/discount_provider.dart';
import '../providers/purchase_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final syncServiceProvider = Provider<SyncService>((ref) {
  SyncService.instance.setRef(ref);
  ref.onDispose(() {
    SyncService.instance.stopSync();
    SyncService.instance.markDisposed();
  });
  return SyncService.instance;
});

final settingsSyncProvider = FutureProvider<void>((ref) async {
  final shopUid = ref.watch(activeShopUidProvider);
  if (shopUid == null) return;
  await ref.read(syncServiceProvider).syncEssentialData();
});

/// Lightweight startup check run ONLY when local `isSetupComplete` is false.
/// Uses at most 1–3 Firestore reads (`config/shop_info`, then `limit(1)` on
/// `products`/`sales` if needed) so existing shop owners logging in on a new
/// phone are never trapped on `ShopSetupScreen`.
final remoteShopSetupCheckProvider = FutureProvider<bool>((ref) async {
  final settings = ref.read(settingsProvider);
  if (settings.isSetupComplete) return true;
  final shopUid = ref.watch(activeShopUidProvider);
  if (shopUid == null) return false;
  return ref.read(syncServiceProvider).checkRemoteShopSetup(shopUid);
});

final syncStatusProvider = StateProvider<SyncStatus>((ref) => SyncStatus.idle);
final lastSyncTimeProvider = StateProvider<DateTime?>((ref) => null);
final syncObservabilityProvider = StateProvider<SyncObservabilitySnapshot>(
  (ref) => const SyncObservabilitySnapshot(state: SyncStatusState.synced),
);

enum SyncStatus { idle, syncing, error, restoring }

class SyncService {
  static final SyncService instance = SyncService._init();
  SyncService._init();

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  Timer? _syncTimer;
  Timer? _pullTimer;
  bool _isSyncing = false;
  bool _isEssentialSyncing = false;
  bool get isSyncRunning =>
      (_syncTimer != null && _syncTimer!.isActive) ||
      (_mobileSyncTimer != null && _mobileSyncTimer!.isActive);
  Ref? _ref;

bool _isDisposed = false;

  void setRef(Ref ref) {
    _ref = ref;
    _isDisposed = false;
  }

  void markDisposed() {
    _isDisposed = true;
  }

  T? _safeRead<T>(ProviderListenable<T> provider) {
    if (_ref == null || _isDisposed) return null;
    try {
      return _ref!.read(provider);
    } catch (e) {
      return null;
    }
  }
  void _safeInvalidate(dynamic provider) {
    if (_ref == null || _isDisposed) return;
    try {
      _ref!.invalidate(provider);
    } catch (e) {
      // ignore
    }
  }


  bool _isInitSyncRunning = false;

  /// Phased Desktop Sync feature flag (disabled by default in production).
  /// Enable via `--dart-define=ENABLE_DESKTOP_SYNC=true` or in dev/test.
  static bool desktopSyncEnabled =
      const bool.fromEnvironment('ENABLE_DESKTOP_SYNC', defaultValue: false);

  /// Phased Mobile SyncEngine migration flag (disabled by default until backfill & rollout).
  /// When true, Mobile uses the unified HTTPS SyncEngine instead of legacy Firestore sync.
  static bool mobileSyncEngineEnabled =
      const bool.fromEnvironment('ENABLE_MOBILE_SYNC_ENGINE', defaultValue: false);

  SyncEngine? _desktopSyncEngine;
  Timer? _desktopSyncTimer;
  bool _isDesktopSyncRunning = false;
  DateTime? _lastDesktopSync;

  SyncEngine? _mobileSyncEngine;
  Timer? _mobileSyncTimer;
  bool _isMobileSyncRunning = false;
  DateTime? _lastMobileSync;

  /// Creates a platform-appropriate [SyncEngine] sharing the same
  /// queue-processing, cursor-checkpointing, and reconciliation logic.
  SyncEngine createSyncEngine({String? baseUrl, bool allowInsecureLocalhost = false}) {
    final isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final SyncAuthAdapter authAdapter = isDesktop
        ? DesktopSyncAuthAdapter(DesktopAuthService())
        : MobileSyncAuthAdapter();
    final gateway = SyncGatewayClient(
      authAdapter: authAdapter,
      baseUrl: baseUrl,
      allowInsecureLocalhost: allowInsecureLocalhost,
    );
    return SyncEngine(gateway: gateway, authAdapter: authAdapter);
  }

  Future<bool> _hasInternetAccess() async {
    try {
      final result = await InternetAddress.lookup('firestore.googleapis.com').timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  void startSync() {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (desktopSyncEnabled) {
        startDesktopSync();
      }
      startDesktopRestSync();
      return;
    }
    if (mobileSyncEngineEnabled) {
      startMobileSyncEngine();
      return;
    }
    if (Firebase.apps.isEmpty) return;
    if (_ref == null) return;
    // Prevent repeated AuthWrapper / HomeScreen rebuilds from resetting timers
    // and firing duplicate startup syncs & backups back-to-back.
    if (_syncTimer != null && _syncTimer!.isActive) return;

    // Delay initial sync to let the home screen UI finish its initial database reads.
    // Without this delay, sync transactions block all UI database queries, causing ANR.
    Future.delayed(const Duration(seconds: 5), () {
      _initialSync();
    });

    // Single combined periodic timer (cuts CPU & cellular radio wakeups in half)
    // and respects the user's Auto-Sync preference.
    _pullTimer?.cancel();
    _pullTimer = null;
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(minutes: 5), (timer) {
      final settings = _safeRead(settingsProvider);
      if (settings != null && !settings.autoSync) return;
      pushLocalChanges();
      _pullRemoteChanges();
      uploadScheduledDatabaseBackup();
      if (_ref != null && !_isDisposed) StockAlertService.instance.checkAndNotify(_ref!);
    });
  }

  Future<void> _initialSync() async {
    if (_isInitSyncRunning) return;
    _isInitSyncRunning = true;
    
    try {
      // Sync shop settings first to ensure we know if setup is complete
      await syncSettings();

      // Pull remote changes silently in the background on startup
      await _pullRemoteChanges();
      
      // Also push any pending local changes
      await pushLocalChanges();

      // Upload scheduled database backup to server if needed
      await uploadScheduledDatabaseBackup();
    } finally {
      _isInitSyncRunning = false;
    }
  }

  Future<void> syncSettings() async {
    if (Platform.isWindows || Platform.isLinux || _firestore == null) return;
    if (_ref == null) return;
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("SyncSettings aborted: No internet access.");
      return;
    }

    final settingsNotifier = _safeRead(settingsProvider.notifier);
    final settings = _safeRead(settingsProvider);
    final configRef = _firestore.collection('users').doc(shopUid).collection('config').doc('shop_info');

    try {
      // 1. Pull settings from Firestore
      final doc = await configRef.get().timeout(const Duration(seconds: 10));
      if (doc.exists) {
        final data = doc.data()!;
        await settingsNotifier?.updateFromMap(data);
      } else if (settings != null && settings.isSetupComplete) {
        // 2. Only push local settings if setup has already been completed,
        //    so a fresh device never writes default 'QuickBill Store' over cloud.
        await configRef.set(settings.toMap(), SetOptions(merge: true)).timeout(const Duration(seconds: 10));
      }
    } catch (e) {
      debugPrint("Error syncing settings: $e");
    }
  }

  /// Checks whether [shopUid] is already an existing configured shop in Firestore.
  /// Returns `true` if `config/shop_info` says setup is complete (or has a custom
  /// shop name) OR if the shop already has products/sales in Firestore.
  Future<bool> checkRemoteShopSetup(String shopUid) async {
    if (Platform.isWindows || Platform.isLinux) return false;
    final user = AuthService.instance.currentUser;
    if (user == null) return false;

    final settingsNotifier = _safeRead(settingsProvider.notifier);
    try {
      final configRef = _firestore
          .collection('users')
          .doc(shopUid)
          .collection('config')
          .doc('shop_info');
      final doc = await configRef.get().timeout(const Duration(seconds: 6));
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        await settingsNotifier?.updateFromMap(data);
        final rawComplete = data['is_setup_complete'];
        final isCompleteFlag =
            rawComplete is bool ? rawComplete : (rawComplete == 1 || rawComplete == 'true');
        final shopName = (data['shop_name'] as String?)?.trim() ?? '';
        if (isCompleteFlag || (shopName.isNotEmpty && shopName != 'QuickBill Store')) {
          await settingsNotifier?.markSetupCompleteLocally();
          return true;
        }
      }

      // Fallback for older/desktop-created accounts where shop_info is missing
      // or lacks is_setup_complete: check if the shop already has real records.
      final userRef = _firestore.collection('users').doc(shopUid);
      final prodCheck = await userRef
          .collection('products')
          .limit(1)
          .get()
          .timeout(const Duration(seconds: 5));
      if (prodCheck.docs.isNotEmpty) {
        await settingsNotifier?.markSetupCompleteLocally();
        return true;
      }

      final salesCheck = await userRef
          .collection('sales')
          .limit(1)
          .get()
          .timeout(const Duration(seconds: 5));
      if (salesCheck.docs.isNotEmpty) {
        await settingsNotifier?.markSetupCompleteLocally();
        return true;
      }
    } catch (e) {
      debugPrint('checkRemoteShopSetup notice: $e');
    }
    return false;
  }

  Future<void> pushSettings(AppSettings settings) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (DesktopAuthService.instance.isConnected) {
        try {
          await DesktopCloudSyncService.instance.pushShopSettings(settings.toMap());
        } catch (e) {
          debugPrint('Desktop pushSettings error: $e');
        }
      }
      return;
    }
    if (_firestore == null) return;
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("PushSettings aborted: No internet access.");
      return;
    }

    try {
      final configRef = _firestore.collection('users').doc(shopUid).collection('config').doc('shop_info');
      await configRef.set(settings.toMap(), SetOptions(merge: true)).timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint("Error pushing settings: $e");
    }
  }

  void stopSync() {
    _syncTimer?.cancel();
    _pullTimer?.cancel();
    _desktopRestTimer?.cancel();
    _desktopRestTimer = null;
    stopDesktopSync();
    stopMobileSyncEngine();
  }

  Timer? _desktopRestTimer;

  /// Starts periodic 2-way Firestore REST sync on Windows, macOS, and Linux
  /// whenever [DesktopAuthService.instance.isConnected] is true.
  void startDesktopRestSync() {
    _desktopRestTimer?.cancel();
    if (!DesktopAuthService.instance.isConnected) return;

    _desktopRestTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      final autoSyncEnabled = _safeRead(settingsProvider)?.autoSync ?? true;
      if (autoSyncEnabled) {
        runDesktopRestSync();
      }
    });

    Future.delayed(const Duration(seconds: 4), () {
      if (!_isDisposed && DesktopAuthService.instance.isConnected) {
        runDesktopRestSync();
      }
    });
  }

  /// Runs a 2-way Firestore REST sync on Desktop (pushes pending local queue
  /// first, then pulls remote changes) and refreshes UI providers.
  Future<DesktopSyncResult?> runDesktopRestSync({
    bool forceFullPull = false,
    void Function(String status, double progress)? onProgress,
  }) async {
    if (!DesktopAuthService.instance.isConnected) return null;
    if (!await _hasInternetAccess()) {
      _updateObservability(SyncStatusState.offline);
      return null;
    }

    _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.syncing;
    _updateObservability(SyncStatusState.syncing);

    try {
      final res = await DesktopCloudSyncService.instance.syncTwoWay(
        forceFullPull: forceFullPull,
        onProgress: onProgress,
        onRemoteSettings: (remoteMap) async {
          await _safeRead(settingsProvider.notifier)?.updateFromMap(remoteMap);
        },
      );
      _lastDesktopSync = res.completedAt;
      _safeRead(lastSyncTimeProvider.notifier)?.state = res.completedAt;
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
      _updateObservability(SyncStatusState.synced);

      if (res.downloadedCount > 0) {
        refreshAllDataProviders();
      }
      return res;
    } catch (e) {
      debugPrint('Desktop REST sync error: $e');
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
      _updateObservability(SyncStatusState.failed);
      rethrow;
    }
  }

  /// Uploads 100% of existing local SQLite data to the signed-in Firebase
  /// account without losing or overwriting any local records, then pulls
  /// any cloud-only records and starts automatic 2-way sync.
  Future<DesktopSyncResult> uploadAllLocalToDesktopCloud({
    void Function(String status, double progress)? onProgress,
  }) async {
    _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.syncing;
    _updateObservability(SyncStatusState.syncing);

    try {
      final settingsMap = _safeRead(settingsProvider)?.toMap();
      final res = await DesktopCloudSyncService.instance.uploadAllLocalDataAndConnect(
        localSettingsMap: settingsMap,
        onProgress: onProgress,
      );
      _lastDesktopSync = res.completedAt;
      _safeRead(lastSyncTimeProvider.notifier)?.state = res.completedAt;
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
      _updateObservability(SyncStatusState.synced);

      refreshAllDataProviders();
      startDesktopRestSync();
      return res;
    } catch (e) {
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
      _updateObservability(SyncStatusState.failed);
      rethrow;
    }
  }

  /// Invalidates all local SQLite Riverpod providers after a cloud pull.
  void refreshAllDataProviders() {
    _safeInvalidate(productsProvider);
    _safeInvalidate(customersProvider);
    _safeInvalidate(employeeListProvider);
    _safeInvalidate(salesProvider);
    _safeInvalidate(suppliersProvider);
    _safeInvalidate(purchasesProvider);
    _safeInvalidate(expenseListProvider);
    _safeInvalidate(discountsProvider);
    _safeRead(branchProvider.notifier)?.refreshBranches();
  }

  void startMobileSyncEngine() {
    if (!mobileSyncEngineEnabled) return;
    if (AuthService.instance.currentUser == null) return;
    _mobileSyncEngine ??= createSyncEngine();
    _mobileSyncTimer?.cancel();
    _mobileSyncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      runMobileSyncCycle();
    });
    Future.delayed(const Duration(seconds: 3), () {
      runMobileSyncCycle();
    });
  }

  void stopMobileSyncEngine() {
    _mobileSyncTimer?.cancel();
    _mobileSyncTimer = null;
  }

  Future<void> runMobileSyncCycle() async {
    if (!mobileSyncEngineEnabled || _isMobileSyncRunning) return;
    if (AuthService.instance.currentUser == null) {
      stopMobileSyncEngine();
      _updateObservability(SyncStatusState.authenticationRequired);
      return;
    }

    _isMobileSyncRunning = true;
    _updateObservability(SyncStatusState.syncing);
    final engine = _mobileSyncEngine ??= createSyncEngine();

    try {
      final db = await DatabaseService.instance.database;
      await engine.pushPendingQueue(
        db: db,
        loadRecord: (table, recordId) async {
          final rows = await db.query(table, where: 'id = ?', whereArgs: [recordId], limit: 1);
          return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first);
        },
      );

      for (final table in kSyncTableOrder) {
        await engine.pullTable(
          db: db,
          table: table,
          applyDoc: (txn, tbl, doc) async {
            await DatabaseService.instance.restoreRecord(tbl, doc, executor: txn);
          },
        );
      }

      _lastMobileSync = DateTime.now();
      final snap = await engine.getObservabilitySnapshot(
        db,
        lastSuccessfulSync: _lastMobileSync,
      );
      _setObservabilitySnapshot(snap);
    } on SyncAuthRequiredException {
      _updateObservability(SyncStatusState.authenticationRequired);
    } on SyncNetworkException {
      _updateObservability(SyncStatusState.offline);
    } catch (_) {
      _updateObservability(SyncStatusState.failed);
    } finally {
      _isMobileSyncRunning = false;
    }
  }

  /// Starts authenticated HTTPS SyncEngine on Desktop only when:
  /// 1. [desktopSyncEnabled] is true,
  /// 2. [DesktopAuthService.instance] is authenticated with valid credentials.
  void startDesktopSync() {
    if (!desktopSyncEnabled) return;
    final auth = DesktopAuthService.instance;
    if (auth.state != TerminalAuthState.authenticated || auth.credentials == null) {
      return;
    }
    _desktopSyncEngine ??= createSyncEngine();
    _desktopSyncTimer?.cancel();
    _desktopSyncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      runDesktopSyncCycle();
    });
    // Run initial cycle asynchronously
    Future.delayed(const Duration(seconds: 3), () {
      runDesktopSyncCycle();
    });
  }

  void stopDesktopSync() {
    _desktopSyncTimer?.cancel();
    _desktopSyncTimer = null;
  }

  Future<void> runDesktopSyncCycle() async {
    if (!desktopSyncEnabled || _isDesktopSyncRunning) return;
    final auth = DesktopAuthService.instance;
    if (auth.state == TerminalAuthState.revoked) {
      stopDesktopSync();
      _updateObservability(SyncStatusState.deviceRevoked);
      return;
    }
    if (auth.state != TerminalAuthState.authenticated || auth.credentials == null) {
      _updateObservability(SyncStatusState.authenticationRequired);
      return;
    }

    _isDesktopSyncRunning = true;
    _updateObservability(SyncStatusState.syncing);
    final engine = _desktopSyncEngine ??= createSyncEngine();

    try {
      final db = await DatabaseService.instance.database;
      await engine.pushPendingQueue(
        db: db,
        loadRecord: (table, recordId) async {
          final rows = await db.query(table, where: 'id = ?', whereArgs: [recordId], limit: 1);
          return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first);
        },
      );

      for (final table in kSyncTableOrder) {
        await engine.pullTable(
          db: db,
          table: table,
          applyDoc: (txn, tbl, doc) async {
            await DatabaseService.instance.restoreRecord(tbl, doc, executor: txn);
          },
        );
      }

      _lastDesktopSync = DateTime.now();
      final snap = await engine.getObservabilitySnapshot(
        db,
        lastSuccessfulSync: _lastDesktopSync,
      );
      _setObservabilitySnapshot(snap);
    } on TerminalRevokedException {
      stopDesktopSync();
      _updateObservability(SyncStatusState.deviceRevoked);
    } on SyncAuthRequiredException {
      _updateObservability(SyncStatusState.authenticationRequired);
    } on SyncNetworkException {
      _updateObservability(SyncStatusState.offline);
    } catch (_) {
      _updateObservability(SyncStatusState.failed);
    } finally {
      _isDesktopSyncRunning = false;
    }
  }

  void _updateObservability(SyncStatusState state) {
    if (_ref == null || _isDisposed) return;
    try {
      final current = _ref!.read(syncObservabilityProvider);
      _ref!.read(syncObservabilityProvider.notifier).state = SyncObservabilitySnapshot(
        state: state,
        lastSuccessfulSync: _lastDesktopSync ?? current.lastSuccessfulSync,
        pendingCount: current.pendingCount,
        failedCount: current.failedCount,
        conflictCount: current.conflictCount,
        reconciliationCount: current.reconciliationCount,
      );
    } catch (_) {}
  }

  void _setObservabilitySnapshot(SyncObservabilitySnapshot snapshot) {
    if (_ref == null || _isDisposed) return;
    try {
      _ref!.read(syncObservabilityProvider.notifier).state = snapshot;
    } catch (_) {}
  }

  // Helper method for periodic pulls (doesn't set restoring status)
  Future<void> _pullRemoteChanges() async {
    if (Platform.isWindows || Platform.isLinux || _firestore == null) return;
    if (_isSyncing || _ref == null) return;

    final user = AuthService.instance.currentUser;
    if (user == null) return;
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("Background pull remote changes aborted: No internet access.");
      return;
    }

    final autoSyncEnabled = _safeRead(settingsProvider)?.autoSync ?? false;
    if (!autoSyncEnabled) return;

    _isSyncing = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final lastPullStr = prefs.getString('last_pull_timestamp');
      
      // If this is a fresh install (never pulled before) OR the database is completely empty,
      // do NOT run silent background pulls. We want to keep the local database empty 
      // so the "Restore Data" banner stays visible, allowing the user to explicitly choose.
      final isDbEmpty = await DatabaseService.instance.isDatabaseEmpty();
      if (lastPullStr == null || isDbEmpty) {
        _isSyncing = false;
        return;
      }
      
      final lastPull = DateTime.parse(lastPullStr);

      final collections = [
        'branches',
        'employees',
        'services',
        'staff_availability',
        'customers',
        'suppliers',
        'products',
        'product_batches',
        'stock_history',
        'batch_stock_history',
        'customer_payments',
        'employee_shifts',
        'purchases',
        'expenses',
        'sales_returns',
        'appointments',
        'custom_orders',
        'sales',
        'discounts',
      ];

      final db = await DatabaseService.instance.database;
      for (var collection in collections) {
        // Pull changes from the last pull time (with a 5-min overlap for safety)
        final querySnapshot = await _firestore
            .collection('users')
            .doc(shopUid)
            .collection(collection)
            .where('updated_at', isGreaterThan: lastPull.subtract(const Duration(minutes: 5)).toIso8601String())
            .get()
            .timeout(const Duration(seconds: 15));

        if (querySnapshot.docs.isEmpty) continue;

        // Process in chunks to prevent locking the database for too long on massive pulls
        const int chunkSize = 10;
        for (var i = 0; i < querySnapshot.docs.length; i += chunkSize) {
          final int end = (i + chunkSize < querySnapshot.docs.length) ? i + chunkSize : querySnapshot.docs.length;
          final chunk = querySnapshot.docs.sublist(i, end);

          await db.transaction((txn) async {
            for (var doc in chunk) {
              final data = doc.data();
              await DatabaseService.instance.restoreRecord(collection, data, executor: txn);
            }
          });
          
          // Yield for 200ms between chunks to let the UI thread process frames and prevent ANR.
          // 10ms was too short — sqflite re-acquires the lock almost instantly, starving UI queries.
          await Future.delayed(const Duration(milliseconds: 200));
        }

        // Yield between collections to allow other DB read operations and refresh UI
        await Future.delayed(const Duration(milliseconds: 100));
      }

      await prefs.setString('last_pull_timestamp', DateTime.now().toIso8601String());

      // Invalidate relevant providers to refresh UI
      _safeInvalidate(productsProvider);
      _safeInvalidate(lowStockProductsProvider);
      _safeInvalidate(salesProvider);
      _safeInvalidate(todaySalesProvider);
      _safeInvalidate(todayStatsProvider);
      _safeInvalidate(customersProvider);
      _safeInvalidate(suppliersProvider);
      _safeInvalidate(inventoryAuditProvider);
      _safeInvalidate(inventoryAlertsProvider);
      _safeInvalidate(employeeListProvider);
      _safeInvalidate(expenseListProvider);
      _safeInvalidate(purchasesProvider);
      _safeInvalidate(discountsProvider);
      _safeInvalidate(trialDaysRemainingProvider);
      _safeRead(branchProvider.notifier)?.refreshBranches();

      // Only auto-prefetch the entire image catalog on desktop; mobile phones
      // load & cache thumbnails on-demand (or manually in Settings → Data & Backups)
      // to save battery, mobile data, RAM, and storage on budget devices.
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        unawaited(() async {
          try {
            final allProducts = await DatabaseService.instance.getAllProducts(1);
            await LocalMediaStorageService.instance.prefetchAllProductImages(allProducts);
          } catch (_) {}
        }());
      }
    } catch (e) {
      debugPrint("Background pull sync failed: $e");
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> syncNow({Function(String status, double progress)? onProgress}) async {
    if (_isSyncing) return;
    onProgress?.call('Pushing local changes...', 0.1);
    await pushLocalChanges(isManual: true, onProgress: onProgress);
    await pullRemoteChanges(isManual: true, onProgress: onProgress);
  }

  Future<void> pushLocalChanges({bool isManual = false, Function(String status, double progress)? onProgress}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (DesktopAuthService.instance.isConnected) {
        if (!isManual && !(_safeRead(settingsProvider)?.autoSync ?? true)) {
          return;
        }
        try {
          await runDesktopRestSync(onProgress: onProgress);
        } catch (e) {
          debugPrint('Desktop pushLocalChanges error: $e');
        }
      }
      return;
    }
    if (_firestore == null) return;
    if (_isSyncing || _ref == null) return;
    
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("Push local changes aborted: No internet access.");
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
      return;
    }

    if (!isManual) {
      final autoSyncEnabled = (_safeRead(settingsProvider)?.autoSync ?? false);
      if (!autoSyncEnabled) return;
    }

    _isSyncing = true;
    _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.syncing;

    try {
      final operations = await DatabaseService.instance.getUnsyncedOperations();
      if (operations.isEmpty) {
        _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
        _safeRead(lastSyncTimeProvider.notifier)?.state = DateTime.now();
        _isSyncing = false;
        return;
      }

      int i = 0;
      for (var op in operations) {
        final id = op['id'] as int;
        final tableName = op['table_name'] as String;
        final recordId = op['record_id'] as int;
        final operation = op['operation'] as String;

        i++;
        onProgress?.call('Uploading $tableName ($i/${operations.length})...', 0.1 + (0.1 * (i / operations.length)));

        bool success = await _syncRecord(shopUid, tableName, recordId, operation);
        if (success) {
          await DatabaseService.instance.markOperationSynced(id);
        } else {
          // Abort the entire push sync if a record fails (likely due to network timeout)
          // This prevents hammering the network and causing ANRs when offline
          debugPrint("Push sync aborted due to failure syncing $tableName record $recordId.");
          _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
          _isSyncing = false;
          return;
        }
      }

      // Purge old synced operations from sync_queue to prevent it from growing forever
      try {
        await DatabaseService.instance.purgeSyncedOperations();
      } catch (e) {
        debugPrint("Error purging synced operations during sync: $e");
      }

      // Reset state to idle after processing all operations
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
      _safeRead(lastSyncTimeProvider.notifier)?.state = DateTime.now();

      // Trigger daily database backup check sequentially after successful sync processing
      await uploadScheduledDatabaseBackup(isFromSync: true);
    } catch (e) {
      debugPrint("Push sync failed: $e");
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
    } finally {
      _isSyncing = false;
    }
  }

  /// Lazy load older historical data for a specific collection
  Future<void> pullHistoricalData(String collection) async {
    if (Platform.isWindows || Platform.isLinux || _firestore == null) return;
    if (_ref == null) return;
    
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("Pull historical data for $collection aborted: No internet access.");
      return;
    }

    try {
      final db = await DatabaseService.instance.database;
      
      // Fetch everything older than 7 days that hasn't been pulled yet
      // We rely on Firestore returning the data. If the local DB already has it, restoreRecord handles ConflictAlgorithm.replace
      final querySnapshot = await _firestore
          .collection('users')
          .doc(shopUid)
          .collection(collection)
          .get()
          .timeout(const Duration(seconds: 20));

      if (querySnapshot.docs.isEmpty) return;

      const int chunkSize = 100;
      for (var i = 0; i < querySnapshot.docs.length; i += chunkSize) {
        final int end = (i + chunkSize < querySnapshot.docs.length) ? i + chunkSize : querySnapshot.docs.length;
        final chunk = querySnapshot.docs.sublist(i, end);

        await db.transaction((txn) async {
          for (var doc in chunk) {
            final data = doc.data();
            await DatabaseService.instance.restoreRecord(collection, data, executor: txn);
          }
        });
        
        await Future.delayed(const Duration(milliseconds: 200));
      }
      
      // Invalidate the relevant provider depending on the collection
      if (collection == 'sales') _safeInvalidate(salesProvider);
      if (collection == 'purchases') _safeInvalidate(purchasesProvider);
      if (collection == 'expenses') _safeInvalidate(expenseListProvider);
      if (collection == 'stock_history' || collection == 'batch_stock_history') {
        _safeInvalidate(inventoryAuditProvider);
        _safeInvalidate(inventoryAlertsProvider);
      }
      if (collection == 'sales_returns') {
        // Assume sales provider handles returns or create a specific one
        _safeInvalidate(salesProvider);
        _safeInvalidate(refundsProvider);
      }

    } catch (e) {
      debugPrint("Failed to pull historical data for $collection: $e");
    }
  }

  Future<void> syncEssentialData() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (DesktopAuthService.instance.isConnected) {
        try {
          await runDesktopRestSync();
        } catch (e) {
          debugPrint('Desktop syncEssentialData error: $e');
        }
      }
      return;
    }
    if (_firestore == null) return;
    if (_ref == null) return;
    if (_isEssentialSyncing) return;

    // Must have an active Firebase Auth session before reading shop-scoped
    // Firestore collections (otherwise Firestore rejects with permission-denied).
    final user = AuthService.instance.currentUser;
    if (user == null) return;

    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) return;

    final connectivityResult = await Connectivity().checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) return;

    if (!await _hasInternetAccess()) {
      debugPrint("Sync essential data aborted: No internet access.");
      return;
    }

    _isEssentialSyncing = true;
    _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.syncing;
    try {
      // Sync settings
      await syncSettings();

      // Pull branches and employees (critical for Profile Picker). Branches MUST come first due to foreign key constraints on employees.
      final db = await DatabaseService.instance.database;
      final baseRef = _firestore.collection('users').doc(shopUid);

      for (var collection in ['branches', 'employees', 'customers']) {
        // Firestore read economy: skip full re-pull when local records already exist
        // (incremental pullRemoteChanges handles edits/new records).
        if (collection == 'customers') {
          final existingCount =
              await DatabaseService.instance.getTableRecordCount(collection);
          if (existingCount > 0) continue;
        }

        final querySnapshot = await baseRef
            .collection(collection)
            .get()
            .timeout(const Duration(seconds: 20));

        if (querySnapshot.docs.isEmpty) continue;

        const int chunkSize = 150;
        final docs = querySnapshot.docs;
        for (var i = 0; i < docs.length; i += chunkSize) {
          final end = (i + chunkSize < docs.length) ? i + chunkSize : docs.length;
          final chunk = docs.sublist(i, end);

          await db.transaction((txn) async {
            for (var doc in chunk) {
              await DatabaseService.instance
                  .restoreRecord(collection, doc.data(), executor: txn);
            }
          });
          if (end < docs.length) {
            await Future.delayed(const Duration(milliseconds: 20));
          }
        }

        if (collection == 'branches') {
          await _safeRead(branchProvider.notifier)?.refreshBranches();
        } else if (collection == 'employees') {
          _safeInvalidate(employeeListProvider);
        } else if (collection == 'customers') {
          _safeInvalidate(customersProvider);
        }
      }

      // Automatic paginated lazy-load for products (zero images downloaded!).
      // Only runs full paginated fetch when local SQLite has 0 products.
      final localProductCount =
          await DatabaseService.instance.getTableRecordCount('products');
      if (localProductCount == 0) {
        DocumentSnapshot<Map<String, dynamic>>? lastDoc;
        int pageIndex = 0;
        bool hasMore = true;

        while (hasMore && !_isDisposed) {
          final pageLimit = pageIndex == 0 ? 200 : 300;
          Query<Map<String, dynamic>> query = baseRef
              .collection('products')
              .orderBy(FieldPath.documentId)
              .limit(pageLimit);
          if (lastDoc != null) {
            query = query.startAfterDocument(lastDoc);
          }

          final pageSnap =
              await query.get().timeout(const Duration(seconds: 20));
          if (pageSnap.docs.isEmpty) break;

          await db.transaction((txn) async {
            for (var doc in pageSnap.docs) {
              await DatabaseService.instance
                  .restoreRecord('products', doc.data(), executor: txn);
            }
          });

          lastDoc = pageSnap.docs.last;
          hasMore = pageSnap.docs.length == pageLimit;
          pageIndex++;

          // Show first 200 products IMMEDIATELY, then refresh smoothly every 2 pages
          // and on final completion.
          if (pageIndex == 1 || pageIndex % 2 == 0 || !hasMore) {
            _safeInvalidate(productsProvider);
          }

          if (hasMore) {
            await Future.delayed(const Duration(milliseconds: 25));
          }
        }

        _safeInvalidate(productsProvider);
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
              'last_pull_timestamp', DateTime.now().toIso8601String());
        } catch (_) {}
      }

      // Only auto-prefetch the entire image catalog on desktop; mobile caches
      // images on-demand (or via manual Download All Images in Settings).
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        unawaited(() async {
          try {
            final allProducts = await DatabaseService.instance.getAllProducts(1);
            await LocalMediaStorageService.instance.prefetchAllProductImages(allProducts);
          } catch (_) {}
        }());
      }
    } catch (e) {
      debugPrint("Essential data sync failed: $e");
    } finally {
      _isEssentialSyncing = false;
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
    }
  }

  Future<bool> _syncRecord(String uid, String tableName, int recordId, String operation) async {
    try {
      final db = DatabaseService.instance;
      final docRef = _firestore.collection('users').doc(uid).collection(tableName).doc(recordId.toString());

      if (operation == 'DELETE') {
        final deletePayload = <String, dynamic>{
          'id': recordId,
          'deleted': 1,
          'synced': 1,
          'updated_at': DateTime.now().toIso8601String(),
          'server_timestamp': FieldValue.serverTimestamp(),
        };
        if (tableName == 'employees') {
          deletePayload['status'] = 'inactive';
        }
        await docRef
            .set(deletePayload, SetOptions(merge: true))
            .timeout(const Duration(seconds: 10));
        return true;
      }

      Map<String, dynamic>? data;
      dynamic quantityChange;
      String? parentCollection;
      String? parentId;

      switch (tableName) {
        case 'products':
          final p = await db.getProductById(recordId);
          data = p?.toMap();
          data?.remove('stock');
          break;
        case 'sales':
          final s = await db.getSaleById(recordId);
          data = s?.toJson();
          break;
        case 'customers':
          final c = await db.getCustomerById(recordId);
          data = c?.toMap();
          break;
        case 'suppliers':
          final maps = await (await db.database).query('suppliers', where: 'id = ?', whereArgs: [recordId]);
          if (maps.isNotEmpty) data = Map<String, dynamic>.from(maps.first);
          break;
        case 'product_batches':
          final batchMaps = await (await db.database).query('product_batches', where: 'id = ?', whereArgs: [recordId]);
          if (batchMaps.isNotEmpty) {
            data = Map<String, dynamic>.from(batchMaps.first);
            data.remove('stock');
          }
          break;
        case 'customer_payments':
          final paymentMaps = await (await db.database).query('customer_payments', where: 'id = ?', whereArgs: [recordId]);
          if (paymentMaps.isNotEmpty) data = Map<String, dynamic>.from(paymentMaps.first);
          break;
        case 'stock_history':
          final historyMaps = await (await db.database).query('stock_history', where: 'id = ?', whereArgs: [recordId]);
          if (historyMaps.isNotEmpty) {
            final rec = historyMaps.first;
            data = Map<String, dynamic>.from(rec);
            quantityChange = rec['quantity_change'];
            parentCollection = 'products';
            parentId = rec['product_id'].toString();
          }
          break;
        case 'batch_stock_history':
          final batchHistoryMaps = await (await db.database).query('batch_stock_history', where: 'id = ?', whereArgs: [recordId]);
          if (batchHistoryMaps.isNotEmpty) {
            final rec = batchHistoryMaps.first;
            data = Map<String, dynamic>.from(rec);
            quantityChange = rec['quantity_change'];
            parentCollection = 'product_batches';
            parentId = rec['batch_id'].toString();
          }
          break;
        case 'purchases':
          final purchaseMaps = await (await db.database).query('purchases', where: 'id = ?', whereArgs: [recordId]);
          if (purchaseMaps.isNotEmpty) {
            final items = await (await db.database).query('purchase_items', where: 'purchase_id = ?', whereArgs: [recordId]);
            final purchase = Purchase.fromMap(purchaseMaps.first, items: items.map((m) => PurchaseItem.fromMap(m)).toList());
            data = purchase.toJson();
          }
          break;
        case 'expenses':
          final maps = await (await db.database).query('expenses', where: 'id = ?', whereArgs: [recordId]);
          if (maps.isNotEmpty) data = Expense.fromMap(maps.first).toMap();
          break;
        case 'employees':
          final maps = await (await db.database).query('employees', where: 'id = ?', whereArgs: [recordId]);
          if (maps.isNotEmpty) data = Employee.fromMap(maps.first).toMap();
          break;
        case 'employee_shifts':
          final shifts = await (await db.database).query('employee_shifts', where: 'id = ?', whereArgs: [recordId]);
          if (shifts.isNotEmpty) data = Map<String, dynamic>.from(shifts.first);
          break;
        case 'sales_returns':
          final returns = await (await db.database).query('sales_returns', where: 'id = ?', whereArgs: [recordId]);
          if (returns.isNotEmpty) {
            final returnMap = Map<String, dynamic>.from(returns.first);
            final items = await (await db.database).query('sales_return_items', where: 'return_id = ?', whereArgs: [recordId]);
            returnMap['items'] = items;
            data = returnMap;
          }
          break;
        case 'branches':
          final maps = await (await db.database).query('branches', where: 'id = ?', whereArgs: [recordId]);
          if (maps.isNotEmpty) data = Branch.fromMap(maps.first).toMap();
          break;
        case 'discounts':
          final maps = await (await db.database).query('discounts', where: 'id = ?', whereArgs: [recordId]);
          if (maps.isNotEmpty) data = Discount.fromMap(maps.first).toMap();
          break;
      }

      if (data != null) {
        data['synced'] = 1;
        data['server_timestamp'] = FieldValue.serverTimestamp();
        await docRef.set(data, SetOptions(merge: true)).timeout(const Duration(seconds: 10));
        
        // Apply the delta atomically to parent product/batch if this is a stock history record.
        // Using set+merge so it works even if the parent doc doesn't exist in Firestore yet.
        if (parentCollection != null && parentId != null && quantityChange != null) {
          final parentRef = _firestore
              .collection('users')
              .doc(uid)
              .collection(parentCollection)
              .doc(parentId);
          await parentRef.set(
            {
              'stock': FieldValue.increment(quantityChange),
              'updated_at': DateTime.now().toIso8601String(),
            },
            SetOptions(merge: true),
          ).timeout(const Duration(seconds: 10));
        }
        return true;
      }
      
      debugPrint("Warning: Record $recordId in table $tableName not found locally. Skipping sync.");
      return true;
    } catch (e) {
      debugPrint("Error syncing $tableName record $recordId: $e");
      return false;
    }
  }
  Future<void> pullRemoteChanges({bool isManual = false, bool forceFullRestore = false, Function(String status, double progress)? onProgress}) async {
    debugPrint('=== [SyncService] pullRemoteChanges starting (isManual: $isManual, forceFullRestore: $forceFullRestore) ===');
    if (_isSyncing || _ref == null) {
      debugPrint('=== [SyncService] pullRemoteChanges aborted: _isSyncing=$_isSyncing, _ref=${_ref != null} ===');
      return;
    }

    final user = AuthService.instance.currentUser;
    if (user == null) {
      debugPrint('=== [SyncService] pullRemoteChanges aborted: user is null ===');
      return;
    }
    
    final shopUid = await AuthService.instance.getShopUid();
    if (shopUid == null) {
      debugPrint('=== [SyncService] pullRemoteChanges aborted: shopUid is null ===');
      return;
    }
    debugPrint('=== [SyncService] pullRemoteChanges: shopUid = $shopUid ===');

    final connectivityResult = await Connectivity().checkConnectivity();
    debugPrint('=== [SyncService] pullRemoteChanges: connectivity = $connectivityResult ===');
    if (connectivityResult == ConnectivityResult.none) {
      debugPrint('=== [SyncService] pullRemoteChanges aborted: no connectivity ===');
      return;
    }

    if (!await _hasInternetAccess()) {
      debugPrint('=== [SyncService] pullRemoteChanges aborted: no internet access ===');
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
      return;
    }

    if (!isManual) {
      final autoSyncEnabled = (_safeRead(settingsProvider)?.autoSync ?? false);
      debugPrint('=== [SyncService] pullRemoteChanges: autoSyncEnabled = $autoSyncEnabled ===');
      if (!autoSyncEnabled) return;
    }

    _isSyncing = true;
    _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.restoring;
    debugPrint('=== [SyncService] pullRemoteChanges: syncStatus set to restoring ===');

    onProgress?.call('Preparing to sync...', 0.2);

    try {
      // Split collections to optimize initial startup speed
      final coreCollections = [
        'branches',
        'employees',
        'services',
        'staff_availability',
        'products',
        'product_batches',
        'discounts',
        'customers',
        'suppliers',
      ];
      
      final historicalCollections = [
        'stock_history',
        'batch_stock_history',
        'customer_payments',
        'employee_shifts',
        'purchases',
        'expenses',
        'appointments',
        'custom_orders',
        'sales',
        'sales_returns',
      ];
      
      final collections = [...coreCollections, ...historicalCollections];

      final prefs = await SharedPreferences.getInstance();
      
      // If forceFullRestore, wipe the lastPull timestamp so ALL records are fetched from Firestore
      if (forceFullRestore) {
        await prefs.remove('last_pull_timestamp');
        debugPrint('=== [SyncService] pullRemoteChanges: forceFullRestore=true, cleared last_pull_timestamp ===');
      }
      
      final lastPullStr = prefs.getString('last_pull_timestamp');
      final lastPull = lastPullStr != null ? DateTime.parse(lastPullStr) : DateTime.now().subtract(const Duration(days: 30));
      debugPrint('=== [SyncService] pullRemoteChanges: lastPull = $lastPull ===');

      debugPrint('=== [SyncService] pullRemoteChanges: opening database... ===');
      final db = await DatabaseService.instance.database;
      debugPrint('=== [SyncService] pullRemoteChanges: database opened ===');
      int processedCount = 0;
      
      for (var collection in collections) {
        debugPrint('=== [SyncService] pullRemoteChanges: processing $collection ($processedCount/${collections.length}) ===');
        onProgress?.call('Syncing $collection...', 0.2 + (0.7 * (processedCount / collections.length)));
        
        Query<Map<String, dynamic>> query = _firestore
            .collection('users')
            .doc(shopUid)
            .collection(collection);

        if (lastPullStr != null) {
          query = query.where('updated_at', isGreaterThan: lastPull.subtract(const Duration(minutes: 5)).toIso8601String());
        } else if (historicalCollections.contains(collection)) {
          // LAZY LOADING: On a fresh install, only download the last 7 days of historical data to keep startup lightning fast.
          // Older data will be fetched on-demand when the user visits those specific screens.
          final sevenDaysAgo = DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
          query = query.where('updated_at', isGreaterThan: sevenDaysAgo);
        }

        debugPrint('=== [SyncService] pullRemoteChanges: querying firestore for $collection... ===');
        final querySnapshot = await query.get().timeout(const Duration(seconds: 15));
        debugPrint('=== [SyncService] pullRemoteChanges: firestore returned ${querySnapshot.docs.length} docs for $collection ===');

        processedCount++;
        if (querySnapshot.docs.isEmpty) continue;

        // Process in very small chunks to prevent locking the database for too long on massive pulls,
        // which causes ANRs and sqflite 10-second lock warnings on slower devices.
        const int chunkSize = 15;
        for (var i = 0; i < querySnapshot.docs.length; i += chunkSize) {
          final int end = (i + chunkSize < querySnapshot.docs.length) ? i + chunkSize : querySnapshot.docs.length;
          final chunk = querySnapshot.docs.sublist(i, end);

          debugPrint('=== [SyncService] pullRemoteChanges: writing chunk ${i ~/ chunkSize + 1} (${chunk.length} docs) to db for $collection ===');
          for (var doc in chunk) {
            final data = doc.data();
            await DatabaseService.instance.restoreRecord(collection, data);
          }
          
          // Yield for 200ms between chunks to let the UI thread process frames and prevent ANR
          await Future.delayed(const Duration(milliseconds: 200));
        }

        // Yield between collections to allow other DB read operations and refresh UI
        await Future.delayed(const Duration(milliseconds: 100));
      }

      debugPrint('=== [SyncService] pullRemoteChanges: invalidating providers... ===');
      // Invalidate all providers to refresh UI
      _safeInvalidate(productsProvider);
      _safeInvalidate(lowStockProductsProvider);
      _safeInvalidate(salesProvider);
      _safeInvalidate(todaySalesProvider);
      _safeInvalidate(todayStatsProvider);
      _safeInvalidate(customersProvider);
      _safeInvalidate(suppliersProvider);
      _safeInvalidate(inventoryAuditProvider);
      _safeInvalidate(inventoryAlertsProvider);
      _safeInvalidate(employeeListProvider);
      _safeInvalidate(expenseListProvider);
      _safeInvalidate(purchasesProvider);
      _safeInvalidate(discountsProvider);
      _safeInvalidate(trialDaysRemainingProvider);
      _safeRead(branchProvider.notifier)?.refreshBranches();

      await prefs.setString('last_pull_timestamp', DateTime.now().toIso8601String());

      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.idle;
      _safeRead(lastSyncTimeProvider.notifier)?.state = DateTime.now();
      debugPrint('=== [SyncService] pullRemoteChanges: completed successfully ===');
    } catch (e, stack) {
      debugPrint("=== [SyncService] Pull sync failed: $e ===");
      debugPrint(stack.toString());
      _safeRead(syncStatusProvider.notifier)?.state = SyncStatus.error;
    } finally {
      _isSyncing = false;
      debugPrint('=== [SyncService] pullRemoteChanges finished ===');
    }
  }

  /// Uploads the local SQLite database file to Firebase Storage based on the configured frequency.
  Future<void> uploadScheduledDatabaseBackup({bool isFromSync = false}) async {
    try {
      final user = AuthService.instance.currentUser;
      if (user == null) return;
      
      final shopUid = await AuthService.instance.getShopUid();
      if (shopUid == null) return;

      final connectivityResult = await Connectivity().checkConnectivity();
      if (connectivityResult == ConnectivityResult.none) return;

      if (!await _hasInternetAccess()) {
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final frequency = prefs.getString('cloud_backup_frequency') ?? 'Daily';
      final lastBackupTimestampStr = prefs.getString('last_db_backup_upload_timestamp');
      final now = DateTime.now();
      
      if (lastBackupTimestampStr != null) {
        final lastBackup = DateTime.tryParse(lastBackupTimestampStr);
        if (lastBackup != null) {
          final difference = now.difference(lastBackup);
          bool shouldBackup = false;
          
          switch (frequency) {
            case '3h':
              shouldBackup = difference.inHours >= 3;
              break;
            case '6h':
              shouldBackup = difference.inHours >= 6;
              break;
            case '12h':
              shouldBackup = difference.inHours >= 12;
              break;
            case 'Daily':
              shouldBackup = difference.inHours >= 24 || now.day != lastBackup.day;
              break;
            case 'Weekly':
              shouldBackup = difference.inDays >= 7;
              break;
            case 'Monthly':
              shouldBackup = difference.inDays >= 30;
              break;
            default:
              shouldBackup = difference.inHours >= 24;
          }
          
          if (!shouldBackup) {
            return; // Not time for a backup yet
          }
        }
      }

      // If active synchronization is already running and this is called externally, abort to prevent resource contention
      if (!isFromSync && _isSyncing) {
        debugPrint('Skipping database backup because synchronization is currently active.');
        return;
      }

      bool setSyncing = false;
      if (!_isSyncing) {
        _isSyncing = true;
        setSyncing = true;
      }

      try {
        final dbFolder = await getDatabasesPath();
        final dbPath = join(dbFolder, 'quickbill.db');
        final dbFile = File(dbPath);

        if (!await dbFile.exists()) {
          debugPrint('Warning: local SQLite database file not found at $dbPath');
          return;
        }

        final tempDir = await getTemporaryDirectory();
        final tempDbFile = File(join(tempDir.path, 'quickbill_backup_temp.db'));
        if (await tempDbFile.exists()) {
          await tempDbFile.delete();
        }

        // Use SQLite's online safe backup command VACUUM INTO instead of File.copy
        final db = await DatabaseService.instance.database;
        await db.execute("VACUUM INTO '${tempDbFile.path}'");

        final timestampStr = DateFormat('yyyy-MM-dd_HH-mm-ss').format(now);
        debugPrint('Uploading scheduled database backup to Firebase Storage ($timestampStr) for shop: $shopUid...');
        final backupsRef = FirebaseStorage.instance
            .ref()
            .child('users')
            .child(shopUid)
            .child('backups');
            
        final storageRef = backupsRef.child('quickbill_backup_$timestampStr.db');

        final uploadTask = storageRef.putFile(tempDbFile);
        await uploadTask;
        
        // Clean up the temporary copy
        if (await tempDbFile.exists()) {
          await tempDbFile.delete();
        }

        await prefs.setString('last_db_backup_upload_timestamp', now.toIso8601String());
        debugPrint('Scheduled database backup uploaded successfully.');
        
        // Auto-cleanup backups older than 30 days
        await _cleanupOldBackups(backupsRef);
        
      } finally {
        if (setSyncing) {
          _isSyncing = false;
        }
      }
    } catch (e) {
      debugPrint('Error uploading scheduled database backup: $e');
    }
  }

  Future<void> _cleanupOldBackups(Reference backupsRef) async {
    try {
      final listResult = await backupsRef.listAll();
      final now = DateTime.now();
      
      for (var item in listResult.items) {
        final metadata = await item.getMetadata();
        final created = metadata.timeCreated;
        if (created != null) {
          if (now.difference(created).inDays > 30) {
            await item.delete();
            debugPrint('Deleted old backup: ${item.name}');
          }
        }
      }
    } catch (e) {
      debugPrint('Error cleaning up old backups: $e');
    }
  }
}
