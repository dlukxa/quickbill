import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'desktop_auth_service.dart';

enum DesktopLicenseStatus {
  activationRequired,
  trial,
  active,
  expiringSoon,
  graceWarning,
  expired,
  suspended,
  clockTampered,
}

class DesktopLicenseState {
  final DesktopLicenseStatus status;
  final String machineId;
  final String shopUid;
  final DateTime expiryDate;
  final DateTime lastVerifiedAt;
  final bool isTrial;
  final bool isActivatedOnline;
  final int? graceDaysRemaining;
  final String? message;

  const DesktopLicenseState({
    required this.status,
    required this.machineId,
    required this.shopUid,
    required this.expiryDate,
    required this.lastVerifiedAt,
    required this.isTrial,
    this.isActivatedOnline = true,
    this.graceDaysRemaining,
    this.message,
  });

  bool get isLocked =>
      status == DesktopLicenseStatus.activationRequired ||
      status == DesktopLicenseStatus.expired ||
      status == DesktopLicenseStatus.suspended ||
      status == DesktopLicenseStatus.clockTampered;

  int get daysRemaining {
    final diff = expiryDate.difference(DateTime.now());
    if (diff.isNegative) return 0;
    return (diff.inHours / 24).ceil();
  }
}

/// Manages commercial licensing for QuickBill Desktop:
/// - **30-day Free Trial** starting automatically on first activation
/// - **Machine ID Binding** (unique hardware-derived fingerprint)
/// - **14-day Offline Grace Period** before requiring a quick online check
/// - **Clock Anti-Tamper Protection** (`maxSeenTimestampMs` rollback detection)
/// - **HMAC Integrity Seal** so editing local storage/prefs invalidates the cache
/// - **Remote Cloud Verification** via Firestore REST (safe on Windows without native C++ crashes)
/// - **Offline Activation Key Support** (`QB1-YYYYMMDD-XXXXXX-SIG`)
class DesktopLicenseService {
  DesktopLicenseService._();
  static final DesktopLicenseService instance = DesktopLicenseService._();

  static const int trialDays = 30;
  static const int unregisteredOfflineGraceDays = 3;
  static const int offlineGraceDays = 14;
  static const int expiringWarningDays = 5;
  static const Duration onlineCheckInterval = Duration(hours: 24);
  static const Duration clockRollbackTolerance = Duration(minutes: 10);

  static const String _kStorageKey = 'qb_desktop_license_blob_v1';
  static const String _kMachineIdKey = 'qb_desktop_machine_id_v1';
  static const String _kIntegritySalt = 'QB_LIC_INTEGRITY_2026_v1';

  static const String _kFirestoreBase =
      'https://firestore.googleapis.com/v1/projects/quickbill-2a76b/databases/(default)/documents';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  /// Diagnostic code from the last online license attempt (`null`, `'offline'`,
  /// `'permission-denied'`, `'google-signin-failed'`, or `'http-<code>'`).
  String? lastRemoteError;

  /// Human-readable detail for the last remote failure (for toast/logs).
  String? lastRemoteErrorDetail;

  /// Computes or retrieves a persistent, machine-bound identifier (16 uppercase hex chars).
  Future<String> getOrCreateMachineId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_kMachineIdKey);
      if (existing != null && existing.isNotEmpty) {
        return existing;
      }

      final hostname = _safeHostname();
      final os = Platform.operatingSystem;
      final randomSeed = const Uuid().v4();
      final digest = sha256.convert(utf8.encode('$os|$hostname|$randomSeed|$_kIntegritySalt'));
      final id = digest.toString().substring(0, 16).toUpperCase();

      await prefs.setString(_kMachineIdKey, id);
      return id;
    } catch (_) {
      return 'UNKNOWN-MACHINE';
    }
  }

  String _safeHostname() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'pc';
    }
  }

  /// Evaluates current license state (with automatic 30-day free trial initialization)
  /// and attempts a non-blocking online verification when [tryOnline] is true.
  Future<DesktopLicenseState> checkLicense({
    required String shopUid,
    bool tryOnline = true,
    bool forceRefresh = false,
  }) async {
    final machineId = await getOrCreateMachineId();
    final now = DateTime.now();
    if (tryOnline) {
      lastRemoteError = null;
      lastRemoteErrorDetail = null;
    }

    final blob = await _readLicenseBlob();
    Map<String, dynamic>? stored = blob.data;

    // Tampered / corrupted local license blob: NEVER reset to a fresh trial!
    // Allow online recovery when connected; otherwise lock immediately.
    if (blob.tampered) {
      if (tryOnline && shopUid.isNotEmpty) {
        final existingRemote = await _fetchRemoteLicense(shopUid: shopUid, machineId: machineId);
        if (existingRemote != null) {
          final remoteNow = existingRemote['serverNowMs'] as int? ?? now.millisecondsSinceEpoch;
          stored = {
            'machineId': machineId,
            'shopUid': shopUid,
            'isTrial': existingRemote['isTrial'] as bool,
            'status': existingRemote['status'] as String,
            'trialStartMs': remoteNow,
            'expiryMs': existingRemote['expiryMs'] as int,
            'lastVerifiedMs': remoteNow,
            'maxSeenMs': remoteNow,
            'activatedOnline': true,
          };
          await _writeSignedBlob(stored);
        } else {
          return DesktopLicenseState(
            status: DesktopLicenseStatus.clockTampered,
            machineId: machineId,
            shopUid: shopUid,
            expiryDate: now,
            lastVerifiedAt: now,
            isTrial: false,
            message: 'License data appears corrupted or modified. Connect to internet to verify.',
          );
        }
      } else {
        return DesktopLicenseState(
          status: DesktopLicenseStatus.clockTampered,
          machineId: machineId,
          shopUid: shopUid,
          expiryDate: now,
          lastVerifiedAt: now,
          isTrial: false,
          message: 'License data appears corrupted or modified. Connect to internet to verify.',
        );
      }
    }

    // First-time launch on this PC:
    // - If online registration succeeds: unlock the full 30-day free trial.
    // - If offline: grant only a short 3-day offline grace window (persisted
    //   immediately so restarting offline cannot reset the timer) and prompt
    //   the user to connect once to activate their 30-day trial.
    if (stored == null) {
      final fullTrialExpiry = now.add(const Duration(days: trialDays));
      final shortGraceExpiry = now.add(const Duration(days: unregisteredOfflineGraceDays));
      if (tryOnline && shopUid.isNotEmpty) {
        final existingRemote = await _fetchRemoteLicense(shopUid: shopUid, machineId: machineId);
        if (existingRemote != null) {
          final remoteNow = existingRemote['serverNowMs'] as int? ?? now.millisecondsSinceEpoch;
          stored = {
            'machineId': machineId,
            'shopUid': shopUid,
            'isTrial': existingRemote['isTrial'] as bool,
            'status': existingRemote['status'] as String,
            'trialStartMs': now.millisecondsSinceEpoch,
            'expiryMs': existingRemote['expiryMs'] as int,
            'lastVerifiedMs': remoteNow,
            'maxSeenMs': remoteNow,
            'activatedOnline': true,
          };
          await _writeSignedBlob(stored);
        } else {
          final registered = await _autoRegisterMachineTrial(
            machineId: machineId,
            shopUid: shopUid,
            expiryDate: fullTrialExpiry,
          );
          stored = {
            'machineId': machineId,
            'shopUid': shopUid,
            'isTrial': true,
            'status': 'trial',
            'trialStartMs': now.millisecondsSinceEpoch,
            'expiryMs': registered
                ? fullTrialExpiry.millisecondsSinceEpoch
                : shortGraceExpiry.millisecondsSinceEpoch,
            'lastVerifiedMs': now.millisecondsSinceEpoch,
            'maxSeenMs': now.millisecondsSinceEpoch,
            'activatedOnline': registered,
          };
          await _writeSignedBlob(stored);
        }
      } else {
        // Persist short 3-day unverified grace immediately so offline restarts
        // cannot reset the countdown.
        stored = {
          'machineId': machineId,
          'shopUid': shopUid,
          'isTrial': true,
          'status': 'trial',
          'trialStartMs': now.millisecondsSinceEpoch,
          'expiryMs': shortGraceExpiry.millisecondsSinceEpoch,
          'lastVerifiedMs': now.millisecondsSinceEpoch,
          'maxSeenMs': now.millisecondsSinceEpoch,
          'activatedOnline': false,
        };
        await _writeSignedBlob(stored);
        return evaluateStoredState(
          stored: stored,
          machineId: machineId,
          shopUid: shopUid,
          now: now,
          clockRolledBack: false,
        );
      }
    }

    // Machine-binding check: copied license blob from another PC is rejected
    if (stored['machineId'] != machineId) {
      final expired = now.subtract(const Duration(days: 1));
      return DesktopLicenseState(
        status: DesktopLicenseStatus.expired,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expired,
        lastVerifiedAt: expired,
        isTrial: false,
        message: 'License belongs to a different computer. Please reactivate this PC.',
      );
    }

    int maxSeenMs = (stored['maxSeenMs'] as int?) ?? now.millisecondsSinceEpoch;
    bool clockRolledBack =
        now.millisecondsSinceEpoch < (maxSeenMs - clockRollbackTolerance.inMilliseconds);

    // Throttle remote Firestore reads to once per 24h while license is healthy
    // (saves Firebase read quotas drastically across many commercial shops!).
    final lastVerifiedMs = (stored['lastVerifiedMs'] as int?) ?? 0;
    final rawStatus = (stored['status'] as String?) ?? 'trial';
    final isActivatedOnline = stored['activatedOnline'] != false;
    final isCurrentlyHealthy =
        isActivatedOnline &&
        !clockRolledBack &&
        rawStatus != 'suspended' &&
        rawStatus != 'expired' &&
        (now.millisecondsSinceEpoch < ((stored['expiryMs'] as int?) ?? 0));
    final checkedRecently =
        (now.millisecondsSinceEpoch - lastVerifiedMs) < onlineCheckInterval.inMilliseconds;
    // Unregistered offline installs always check online when possible so they
    // upgrade smoothly to the full 30-day trial the moment Wi-Fi connects.
    final shouldQueryRemote =
        tryOnline && shopUid.isNotEmpty && (forceRefresh || !isCurrentlyHealthy || !checkedRecently);

    // Try remote cloud verification when due (or explicitly forced)
    if (shouldQueryRemote) {
      final remote = await _fetchRemoteLicense(shopUid: shopUid, machineId: machineId);
      if (remote != null) {
        final remoteNow = remote['serverNowMs'] as int? ?? now.millisecondsSinceEpoch;
        stored['shopUid'] = shopUid;
        stored['status'] = remote['status'] as String;
        stored['isTrial'] = remote['isTrial'] as bool;
        stored['expiryMs'] = remote['expiryMs'] as int;
        stored['lastVerifiedMs'] = remoteNow;
        stored['maxSeenMs'] = remoteNow > maxSeenMs ? remoteNow : maxSeenMs;
        stored['activatedOnline'] = true;
        maxSeenMs = stored['maxSeenMs'] as int;
        clockRolledBack = false;
        await _writeSignedBlob(stored);
        // Send lightweight heartbeat so admin sees lastSeenAt in Firebase Console
        _sendMachineHeartbeat(machineId: machineId);
      } else {
        // First time this PC is online: auto-register its 30-day trial in Firestore
        // anchored to the original first-launch date so it gets 30 days total.
        final trialStartMs = (stored['trialStartMs'] as int?) ??
            (stored['lastVerifiedMs'] as int?) ??
            now.millisecondsSinceEpoch;
        final trialStart = DateTime.fromMillisecondsSinceEpoch(trialStartMs);
        final fullTrialExpiry = trialStart.add(const Duration(days: trialDays));
        final registered = await _autoRegisterMachineTrial(
          machineId: machineId,
          shopUid: shopUid,
          expiryDate: fullTrialExpiry,
        );
        if (registered && !isActivatedOnline) {
          stored['activatedOnline'] = true;
          stored['trialStartMs'] = trialStartMs;
          stored['expiryMs'] = fullTrialExpiry.millisecondsSinceEpoch;
          stored['lastVerifiedMs'] = now.millisecondsSinceEpoch;
          stored['maxSeenMs'] = now.millisecondsSinceEpoch > maxSeenMs
              ? now.millisecondsSinceEpoch
              : maxSeenMs;
          maxSeenMs = stored['maxSeenMs'] as int;
          clockRolledBack = false;
          await _writeSignedBlob(stored);
        }
      }
    }

    // Update monotonic maxSeenMs when clock moves forward normally
    if (!clockRolledBack && now.millisecondsSinceEpoch > maxSeenMs) {
      stored['maxSeenMs'] = now.millisecondsSinceEpoch;
      await _writeSignedBlob(stored);
    }

    return evaluateStoredState(
      stored: stored,
      machineId: machineId,
      shopUid: shopUid,
      now: now,
      clockRolledBack: clockRolledBack,
    );
  }

  /// Pure evaluation helper (also directly unit-testable).
  @visibleForTesting
  static DesktopLicenseState evaluateStoredState({
    required Map<String, dynamic> stored,
    required String machineId,
    required String shopUid,
    required DateTime now,
    required bool clockRolledBack,
  }) {
    final expiryMs = (stored['expiryMs'] as int?) ?? 0;
    final lastVerifiedMs = (stored['lastVerifiedMs'] as int?) ?? 0;
    final isTrial = (stored['isTrial'] as bool?) ?? true;
    final rawStatus = (stored['status'] as String?) ?? 'trial';

    final expiry = DateTime.fromMillisecondsSinceEpoch(expiryMs);
    final lastVerified = DateTime.fromMillisecondsSinceEpoch(lastVerifiedMs);

    if (rawStatus == 'suspended' || rawStatus == 'revoked') {
      return DesktopLicenseState(
        status: DesktopLicenseStatus.suspended,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        message: 'This shop license has been suspended. Please contact QuickBill support.',
      );
    }

    if (clockRolledBack) {
      return DesktopLicenseState(
        status: DesktopLicenseStatus.clockTampered,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        message: 'System date/time appears to have been moved backwards. Connect to internet to verify.',
      );
    }

    // Unregistered offline installs only receive a short 3-day grace window
    // before requiring a one-time online activation to unlock the 30-day trial.
    final isActivatedOnline = stored['activatedOnline'] != false;
    if (!isActivatedOnline) {
      final elapsedHours = now.difference(lastVerified).inHours;
      final elapsedDays = elapsedHours < 0 ? 0 : (elapsedHours ~/ 24);
      if (now.isAfter(expiry) || elapsedDays >= unregisteredOfflineGraceDays) {
        return DesktopLicenseState(
          status: DesktopLicenseStatus.activationRequired,
          machineId: machineId,
          shopUid: shopUid,
          expiryDate: expiry,
          lastVerifiedAt: lastVerified,
          isTrial: isTrial,
          isActivatedOnline: false,
          graceDaysRemaining: 0,
          message:
              'දින 3ක offline පරීක්ෂණ කාලය අවසන්. දින 30 trial එක සක්‍රිය කිරීමට Wi-Fi හෝ Hotspot හරහා එක් වරක් Internet සම්බන්ධ කරන්න.\n'
              '3-day offline grace period ended. Connect to the internet once to activate your 30-day free trial.',
        );
      }
      final graceLeft = (unregisteredOfflineGraceDays - elapsedDays).clamp(1, unregisteredOfflineGraceDays);
      return DesktopLicenseState(
        status: DesktopLicenseStatus.graceWarning,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        isActivatedOnline: false,
        graceDaysRemaining: graceLeft,
        message:
            'Connect to the internet within $graceLeft day${graceLeft == 1 ? '' : 's'} to activate your 30-day free trial.',
      );
    }

    if (now.isAfter(expiry)) {
      return DesktopLicenseState(
        status: DesktopLicenseStatus.expired,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        message: isTrial
            ? 'Your 30-day free trial has ended. Please activate your subscription to continue billing.'
            : 'Your subscription has expired. Please renew to continue creating new bills.',
      );
    }

    final daysSinceVerify = now.difference(lastVerified).inDays;
    if (daysSinceVerify >= offlineGraceDays) {
      return DesktopLicenseState(
        status: DesktopLicenseStatus.expired,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        message: 'Offline period exceeded $offlineGraceDays days. Connect to internet to verify license.',
      );
    }

    final daysLeft = (expiry.difference(now).inHours / 24).ceil();
    if (daysLeft <= expiringWarningDays) {
      return DesktopLicenseState(
        status: DesktopLicenseStatus.expiringSoon,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        message: '$daysLeft day${daysLeft == 1 ? '' : 's'} left before renewal.',
      );
    }

    if (daysSinceVerify >= offlineGraceDays - 3) {
      final graceLeft = offlineGraceDays - daysSinceVerify;
      return DesktopLicenseState(
        status: DesktopLicenseStatus.graceWarning,
        machineId: machineId,
        shopUid: shopUid,
        expiryDate: expiry,
        lastVerifiedAt: lastVerified,
        isTrial: isTrial,
        graceDaysRemaining: graceLeft,
        message: 'Offline check due in $graceLeft day${graceLeft == 1 ? '' : 's'}.',
      );
    }

    return DesktopLicenseState(
      status: isTrial ? DesktopLicenseStatus.trial : DesktopLicenseStatus.active,
      machineId: machineId,
      shopUid: shopUid,
      expiryDate: expiry,
      lastVerifiedAt: lastVerified,
      isTrial: isTrial,
    );
  }

  /// Generates an integrity-sealed offline activation code verification helper.
  /// Format: `QB1-YYYYMMDD-XXXXXX-SIG` (SIG = first 8 chars of HMAC-SHA256).
  static String computeActivationSignature({
    required String machineId,
    required String yyyymmdd,
    required String nonce,
    required String secret,
  }) {
    final hmac = Hmac(sha256, utf8.encode(secret));
    final digest = hmac.convert(utf8.encode('QB1|$machineId|$yyyymmdd|$nonce'));
    return digest.toString().substring(0, 8).toUpperCase();
  }

  /// Attempts to activate/renew the local license with an offline key.
  /// Returns `true` if valid and applied.
  Future<bool> activateWithOfflineKey({
    required String key,
    required String shopUid,
  }) async {
    final clean = key.trim().toUpperCase();
    final parts = clean.split('-');
    if (parts.length != 4 || parts[0] != 'QB1') return false;

    final yyyymmdd = parts[1];
    final nonce = parts[2];
    final providedSig = parts[3];
    if (!RegExp(r'^\d{8}$').hasMatch(yyyymmdd) || providedSig.length != 8) {
      return false;
    }

    final machineId = await getOrCreateMachineId();
    final expectedSig = computeActivationSignature(
      machineId: machineId,
      yyyymmdd: yyyymmdd,
      nonce: nonce,
      secret: _kIntegritySalt,
    );

    if (providedSig != expectedSig) return false;

    final year = int.tryParse(yyyymmdd.substring(0, 4));
    final month = int.tryParse(yyyymmdd.substring(4, 6));
    final day = int.tryParse(yyyymmdd.substring(6, 8));
    if (year == null || month == null || day == null) return false;

    final expiry = DateTime(year, month, day, 23, 59, 59);
    if (expiry.isBefore(DateTime.now())) return false;

    final now = DateTime.now();
    await _writeSignedBlob({
      'machineId': machineId,
      'shopUid': shopUid,
      'isTrial': false,
      'status': 'active',
      'activatedOnline': true,
      'expiryMs': expiry.millisecondsSinceEpoch,
      'lastVerifiedMs': now.millisecondsSinceEpoch,
      'maxSeenMs': now.millisecondsSinceEpoch,
    });
    return true;
  }

  Future<String?> _getAuthToken() async {
    try {
      if (!DesktopAuthService.instance.isConnected) return null;
      return await DesktopAuthService.instance.getValidIdToken();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchRemoteLicense({
    required String shopUid,
    required String machineId,
  }) async {
    final idToken = await _getAuthToken();

    // 1. Check dedicated machine-level desktop_licenses/{machineId}
    final byMachine = await _getFirestoreDoc('desktop_licenses/$machineId', idToken: idToken);
    if (byMachine != null) {
      final parsed = _parseLicenseFields(byMachine);
      if (parsed != null) {
        lastRemoteError = null;
        return parsed;
      }
    }

    // 2. Fallback to authenticated shop-level users/{shopUid}.subscription
    if (shopUid != 'local_pc_shop') {
      final byShop = await _getFirestoreDoc('users/$shopUid', idToken: idToken);
      final subFields = byShop?['subscription']?['mapValue']?['fields'] as Map<String, dynamic>?;
      if (subFields != null) {
        final parsed = _parseLicenseFields(subFields);
        if (parsed != null) {
          lastRemoteError = null;
          return parsed;
        }
      }
    }

    return null;
  }

  Future<Map<String, dynamic>?> _getFirestoreDoc(String path, {String? idToken}) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse('$_kFirestoreBase/$path'));
      if (idToken != null && idToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      }
      final res = await req.close().timeout(const Duration(seconds: 4));
      if (res.statusCode == 404) {
        await res.drain();
        return null;
      }
      if (res.statusCode != 200) {
        final errBody = await res.transform(utf8.decoder).join();
        lastRemoteError = res.statusCode == 403
            ? 'permission-denied'
            : 'http-${res.statusCode}';
        lastRemoteErrorDetail = 'GET $path → HTTP ${res.statusCode}';
        debugPrint('DesktopLicenseService GET $path failed: HTTP ${res.statusCode} $errBody');
        return null;
      }
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      return json['fields'] as Map<String, dynamic>?;
    } catch (e) {
      lastRemoteError ??= 'offline';
      debugPrint('DesktopLicenseService GET $path error: $e');
      return null;
    } finally {
      client.close();
    }
  }

  static const String _kFirestoreDocNamePrefix =
      'projects/quickbill-2a76b/databases/(default)/documents';
  static const String _kFirestoreCommitUrl =
      'https://firestore.googleapis.com/v1/projects/quickbill-2a76b/databases/(default)/documents:commit';

  Future<String> _getAppVersion() async {
    try {
      final pkg = await PackageInfo.fromPlatform();
      return pkg.version.isNotEmpty ? pkg.version : '1.1.0';
    } catch (_) {
      return '1.1.0';
    }
  }

  Future<String> _getShopNameForRegistration() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('shop_name') ?? '';
      return name.trim().isNotEmpty ? name.trim() : 'New Shop PC';
    } catch (_) {
      return 'New Shop PC';
    }
  }

  /// Auto-registers a brand-new PC in `desktop_licenses/{machineId}` as a 30-day
  /// trial using Firestore server `REQUEST_TIME` transforms so Firestore Rules
  /// verify `createdAt == request.time`, `lastSeenAt == request.time`, and
  /// `expiryDate <= request.time + 31d`.
  Future<bool> _autoRegisterMachineTrial({
    required String machineId,
    required String shopUid,
    required DateTime expiryDate,
  }) async {
    if (!RegExp(r'^[A-F0-9]{16}$').hasMatch(machineId)) return false;

    final nowUtc = DateTime.now().toUtc();
    final maxAllowedExpiry = nowUtc.add(const Duration(days: trialDays));
    final safeExpiry = expiryDate.toUtc().isAfter(maxAllowedExpiry)
        ? maxAllowedExpiry
        : expiryDate.toUtc();
    if (!safeExpiry.isAfter(nowUtc)) return false;

    final appVersion = await _getAppVersion();
    final shopName = await _getShopNameForRegistration();
    final docName = '$_kFirestoreDocNamePrefix/desktop_licenses/$machineId';

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(Uri.parse(_kFirestoreCommitUrl));
      final idToken = await _getAuthToken();
      if (idToken != null && idToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      }
      req.headers.contentType = ContentType.json;
      final body = jsonEncode({
        'writes': [
          {
            'update': {
              'name': docName,
              'fields': {
                'machineId': {'stringValue': machineId},
                'shopUid': {'stringValue': shopUid.length > 128 ? shopUid.substring(0, 128) : shopUid},
                'shopName': {'stringValue': shopName.length > 160 ? shopName.substring(0, 160) : shopName},
                'status': {'stringValue': 'trial'},
                'isTrial': {'booleanValue': true},
                'expiryDate': {'timestampValue': safeExpiry.toIso8601String()},
                'appVersion': {'stringValue': appVersion.length > 32 ? appVersion.substring(0, 32) : appVersion},
                'platform': {'stringValue': Platform.operatingSystem},
              },
            },
            'updateTransforms': [
              {'fieldPath': 'createdAt', 'setToServerValue': 'REQUEST_TIME'},
              {'fieldPath': 'lastSeenAt', 'setToServerValue': 'REQUEST_TIME'},
            ],
            'currentDocument': {'exists': false},
          }
        ]
      });
      req.write(body);
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        lastRemoteError = null;
        lastRemoteErrorDetail = null;
        await res.drain();
        return true;
      }
      final errBody = await res.transform(utf8.decoder).join();
      lastRemoteError = res.statusCode == 403
          ? 'permission-denied'
          : 'http-${res.statusCode}';
      lastRemoteErrorDetail = 'COMMIT desktop_licenses/$machineId → HTTP ${res.statusCode}';
      debugPrint('DesktopLicenseService auto-register failed: HTTP ${res.statusCode} $errBody');
      // Fallback for signed-in Google/Email owners when desktop_licenses rules
      // haven't been published yet: initialize the one-time 30-day trial on
      // users/{shopUid}.subscription using their verified Firebase ID token.
      if (shopUid != 'local_pc_shop') {
        final ownerToken = await _getAuthToken();
        if (ownerToken != null && ownerToken.isNotEmpty) {
          final ok = await _initOwnerSubscriptionTrial(
            shopUid: shopUid,
            machineId: machineId,
            expiryDate: safeExpiry,
            idToken: ownerToken,
          );
          if (ok) {
            lastRemoteError = null;
            lastRemoteErrorDetail = null;
            return true;
          }
        } else {
          lastRemoteErrorDetail = 'Signed-in Google token missing (re-login required)';
        }
      }
      return false;
    } catch (e) {
      lastRemoteError = 'offline';
      debugPrint('DesktopLicenseService auto-register notice: $e');
      return false;
    } finally {
      client.close();
    }
  }

  /// Initializes a one-time 30-day trial on `users/{shopUid}.subscription`
  /// for an authenticated shop owner (only allowed when no subscription exists).
  Future<bool> _initOwnerSubscriptionTrial({
    required String shopUid,
    required String machineId,
    required DateTime expiryDate,
    required String idToken,
  }) async {
    final existing = await _getFirestoreDoc('users/$shopUid', idToken: idToken);
    if (existing != null &&
        existing['subscription']?['mapValue']?['fields'] != null) {
      return false;
    }

    final url = Uri.parse(
      '$_kFirestoreBase/users/$shopUid?updateMask.fieldPaths=subscription',
    );
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.patchUrl(url);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'fields': {
          'subscription': {
            'mapValue': {
              'fields': {
                'isTrial': {'booleanValue': true},
                'status': {'stringValue': 'trial'},
                'expiryDate': {'timestampValue': expiryDate.toUtc().toIso8601String()},
                'machineId': {'stringValue': machineId},
              },
            },
          },
        },
      }));
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        await res.drain();
        debugPrint('DesktopLicenseService: initialized owner trial via users/$shopUid');
        return true;
      }
      final errBody = await res.transform(utf8.decoder).join();
      lastRemoteError = res.statusCode == 403
          ? 'permission-denied'
          : 'http-${res.statusCode}';
      lastRemoteErrorDetail = 'PATCH users/$shopUid → HTTP ${res.statusCode}';
      debugPrint('DesktopLicenseService owner trial init failed: HTTP ${res.statusCode} $errBody');
      return false;
    } catch (e) {
      debugPrint('DesktopLicenseService owner trial init notice: $e');
      return false;
    } finally {
      client.close();
    }
  }

  /// Sends a lightweight heartbeat updating only `lastSeenAt`, `appVersion`,
  /// and `shopName` on an existing `desktop_licenses/{machineId}` document.
  Future<void> _sendMachineHeartbeat({required String machineId}) async {
    if (!RegExp(r'^[A-F0-9]{16}$').hasMatch(machineId)) return;

    final appVersion = await _getAppVersion();
    final shopName = await _getShopNameForRegistration();
    final docName = '$_kFirestoreDocNamePrefix/desktop_licenses/$machineId';

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.postUrl(Uri.parse(_kFirestoreCommitUrl));
      final idToken = await _getAuthToken();
      if (idToken != null && idToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      }
      req.headers.contentType = ContentType.json;
      final body = jsonEncode({
        'writes': [
          {
            'update': {
              'name': docName,
              'fields': {
                'appVersion': {'stringValue': appVersion.length > 32 ? appVersion.substring(0, 32) : appVersion},
                'shopName': {'stringValue': shopName.length > 160 ? shopName.substring(0, 160) : shopName},
              },
            },
            'updateMask': {
              'fieldPaths': ['appVersion', 'shopName'],
            },
            'updateTransforms': [
              {'fieldPath': 'lastSeenAt', 'setToServerValue': 'REQUEST_TIME'},
            ],
            'currentDocument': {'exists': true},
          }
        ]
      });
      req.write(body);
      final res = await req.close().timeout(const Duration(seconds: 4));
      await res.drain();
    } catch (_) {
      // Non-fatal heartbeat
    } finally {
      client.close();
    }
  }

  Map<String, dynamic>? _parseLicenseFields(Map<String, dynamic> fields) {
    final rawStatus = (fields['status']?['stringValue'] as String?) ?? 'active';
    final isTrial = (fields['isTrial']?['booleanValue'] as bool?) ?? false;
    final expiryStr = (fields['expiryDate']?['stringValue'] as String?) ??
        (fields['expiryDate']?['timestampValue'] as String?) ??
        (fields['expiry_date']?['stringValue'] as String?);
    if (expiryStr == null || expiryStr.isEmpty) return null;
    final expiry = DateTime.tryParse(expiryStr);
    if (expiry == null) return null;

    return {
      'status': rawStatus.toLowerCase(),
      'isTrial': isTrial,
      'expiryMs': expiry.millisecondsSinceEpoch,
      'serverNowMs': DateTime.now().millisecondsSinceEpoch,
    };
  }

  String _signPayload(String jsonPayload) {
    final hmac = Hmac(sha256, utf8.encode(_kIntegritySalt));
    return hmac.convert(utf8.encode(jsonPayload)).toString();
  }

  Future<void> _writeSignedBlob(Map<String, dynamic> data) async {
    final payload = jsonEncode(data);
    final sig = _signPayload(payload);
    final wrapped = jsonEncode({'p': payload, 's': sig});

    try {
      await _secureStorage.write(key: _kStorageKey, value: wrapped);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kStorageKey, wrapped);
    } catch (_) {}
  }

  Future<({Map<String, dynamic>? data, bool tampered})> _readLicenseBlob() async {
    String? raw;
    try {
      raw = await _secureStorage.read(key: _kStorageKey);
    } catch (_) {}
    if (raw == null || raw.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        raw = prefs.getString(_kStorageKey);
      } catch (_) {}
    }
    if (raw == null || raw.isEmpty) return (data: null, tampered: false);

    try {
      final wrapped = jsonDecode(raw) as Map<String, dynamic>;
      final payload = wrapped['p'] as String?;
      final sig = wrapped['s'] as String?;
      if (payload == null || sig == null) return (data: null, tampered: true);
      if (_signPayload(payload) != sig) {
        // Blob was tampered with — caller must lock instead of resetting trial
        return (data: null, tampered: true);
      }
      return (data: jsonDecode(payload) as Map<String, dynamic>, tampered: false);
    } catch (_) {
      return (data: null, tampered: true);
    }
  }
}
