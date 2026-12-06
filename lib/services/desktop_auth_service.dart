import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../firebase_options.dart';

enum TerminalAuthState {
  unlinked,
  pairingPending,
  claiming,
  authenticated,
  refreshing,
  offlineCached,
  expired,
  revoked,
  reauthenticationRequired,
}

class TerminalCredentials {
  final String deviceId;
  final String shopUid;
  final int branchId;
  final String refreshToken;

  const TerminalCredentials({
    required this.deviceId,
    required this.shopUid,
    required this.branchId,
    required this.refreshToken,
  });

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'shopUid': shopUid,
        'branchId': branchId,
        'refreshToken': refreshToken,
      };

  factory TerminalCredentials.fromJson(Map<String, dynamic> json) {
    return TerminalCredentials(
      deviceId: json['deviceId'] as String,
      shopUid: json['shopUid'] as String,
      branchId: (json['branchId'] as num?)?.toInt() ?? 1,
      refreshToken: json['refreshToken'] as String,
    );
  }
}

class PairingChallenge {
  final String challengeId;
  final String nonce;
  final int expiresAt;

  const PairingChallenge({
    required this.challengeId,
    required this.nonce,
    required this.expiresAt,
  });

  bool get isExpired => DateTime.now().millisecondsSinceEpoch > expiresAt;
}

class PairingQrPayload {
  final String challengeId;
  final String nonce;
  final String? deviceName;

  const PairingQrPayload({
    required this.challengeId,
    required this.nonce,
    this.deviceName,
  });

  static PairingQrPayload? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw.trim());
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['type'] != 'quickbill_pair') return null;
      final cid = decoded['challengeId'] as String?;
      final nonce = decoded['nonce'] as String?;
      if (cid == null || cid.isEmpty || nonce == null || nonce.isEmpty) {
        return null;
      }
      return PairingQrPayload(
        challengeId: cid,
        nonce: nonce,
        deviceName: decoded['deviceName'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

abstract class TerminalCredentialStore {
  Future<String?> readDeviceId();
  Future<void> writeDeviceId(String deviceId);
  Future<TerminalCredentials?> readCredentials();
  Future<void> writeCredentials(TerminalCredentials creds);
  Future<void> clearCredentials();
}

/// Production OS-backed secure credential store (macOS Keychain, Windows
/// Credential Manager, Linux libsecret, Android Keystore, iOS Keychain).
class OsSecureTerminalCredentialStore implements TerminalCredentialStore {
  static const _kDeviceIdKey = 'quickbill_terminal_device_id';
  static const _kCredsKey = 'quickbill_terminal_credentials';

  final FlutterSecureStorage _storage;

  OsSecureTerminalCredentialStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  @override
  Future<String?> readDeviceId() => _storage.read(key: _kDeviceIdKey);

  @override
  Future<void> writeDeviceId(String deviceId) =>
      _storage.write(key: _kDeviceIdKey, value: deviceId);

  @override
  Future<TerminalCredentials?> readCredentials() async {
    final raw = await _storage.read(key: _kCredsKey);
    if (raw == null || raw.trim().isEmpty) return null;
    return TerminalCredentials.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  @override
  Future<void> writeCredentials(TerminalCredentials creds) =>
      _storage.write(key: _kCredsKey, value: jsonEncode(creds.toJson()));

  @override
  Future<void> clearCredentials() => _storage.delete(key: _kCredsKey);
}

class InMemoryTerminalCredentialStore implements TerminalCredentialStore {
  String? _deviceId;
  TerminalCredentials? _creds;

  @override
  Future<String?> readDeviceId() async => _deviceId;

  @override
  Future<void> writeDeviceId(String deviceId) async => _deviceId = deviceId;

  @override
  Future<TerminalCredentials?> readCredentials() async => _creds;

  @override
  Future<void> writeCredentials(TerminalCredentials creds) async =>
      _creds = creds;

  @override
  Future<void> clearCredentials() async => _creds = null;
}

class DesktopAuthService {
  static final DesktopAuthService instance = DesktopAuthService();

  final Dio _dio;
  final TerminalCredentialStore _store;
  final String _apiKey;
  final String _functionsBaseUrl;

  TerminalAuthState _state = TerminalAuthState.unlinked;
  TerminalCredentials? _credentials;
  String? _idToken;
  DateTime? _idTokenExpiresAt;

  DesktopAuthService({
    Dio? dio,
    TerminalCredentialStore? store,
    String? apiKey,
    String? functionsBaseUrl,
  })  : _dio = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 10))),
        _store = store ?? OsSecureTerminalCredentialStore(),
        _apiKey = apiKey ?? DefaultFirebaseOptions.web.apiKey,
        _functionsBaseUrl = functionsBaseUrl ??
            'https://us-central1-${DefaultFirebaseOptions.web.projectId}.cloudfunctions.net';

  TerminalAuthState get state => _state;
  TerminalCredentials? get credentials => _credentials;
  String? get idToken => _idToken;
  String? get shopUid => _credentials?.shopUid;
  int? get branchId => _credentials?.branchId;
  String? get deviceId => _credentials?.deviceId;

  Future<String> getOrCreateDeviceId() async {
    final existing = await _store.readDeviceId();
    if (existing != null) return existing;
    final generated = 'term_${const Uuid().v4()}';
    await _store.writeDeviceId(generated);
    return generated;
  }

  Future<PairingChallenge> createPairingChallenge({
    required String deviceName,
    String? platform,
  }) async {
    final devId = await getOrCreateDeviceId();
    _state = TerminalAuthState.pairingPending;
    final res = await _dio.post(
      '$_functionsBaseUrl/createPairingChallenge',
      data: {
        'deviceId': devId,
        'deviceName': deviceName,
        'platform': platform ?? Platform.operatingSystem,
      },
    );
    final data = res.data as Map<String, dynamic>;
    return PairingChallenge(
      challengeId: data['challengeId'] as String,
      nonce: data['nonce'] as String,
      expiresAt: (data['expiresAt'] as num).toInt(),
    );
  }

  Future<TerminalCredentials> claimAndAuthenticate({
    required String challengeId,
    required String nonce,
  }) async {
    final devId = await getOrCreateDeviceId();
    final claimRes = await _dio.post(
      '$_functionsBaseUrl/claimPairingToken',
      data: {
        'challengeId': challengeId,
        'nonce': nonce,
        'deviceId': devId,
      },
    );
    final claimData = claimRes.data as Map<String, dynamic>;
    final customToken = claimData['customToken'] as String;
    final shopUid = claimData['shopUid'] as String;
    final branchId = (claimData['branchId'] as num?)?.toInt() ?? 1;

    final exchange = await exchangeCustomToken(customToken);
    final creds = TerminalCredentials(
      deviceId: devId,
      shopUid: shopUid,
      branchId: branchId,
      refreshToken: exchange['refreshToken'] as String,
    );
    await _store.writeCredentials(creds);
    _credentials = creds;
    _idToken = exchange['idToken'] as String;
    final expiresIn = int.tryParse('${exchange['expiresIn']}') ?? 3600;
    _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));
    _state = TerminalAuthState.authenticated;
    return creds;
  }

  Future<Map<String, dynamic>> exchangeCustomToken(String customToken) async {
    final res = await _dio.post(
      'https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=$_apiKey',
      data: {
        'token': customToken,
        'returnSecureToken': true,
      },
    );
    final data = res.data as Map<String, dynamic>;
    if (data['idToken'] == null || data['refreshToken'] == null) {
      throw StateError('Invalid custom token exchange response');
    }
    return data;
  }

  Future<TerminalAuthState> restoreSession() async {
    final creds = await _store.readCredentials();
    if (creds == null) {
      _credentials = null;
      _idToken = null;
      _state = TerminalAuthState.unlinked;
      return _state;
    }
    _credentials = creds;
    return await refreshIdToken();
  }

  Future<TerminalAuthState> refreshIdToken() async {
    final creds = _credentials ?? await _store.readCredentials();
    if (creds == null) {
      _state = TerminalAuthState.unlinked;
      return _state;
    }
    _credentials = creds;
    _state = TerminalAuthState.refreshing;

    try {
      final res = await _dio.post(
        'https://securetoken.googleapis.com/v1/token?key=$_apiKey',
        data: {
          'grant_type': 'refresh_token',
          'refresh_token': creds.refreshToken,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      final data = res.data as Map<String, dynamic>;
      _idToken = data['id_token'] as String;
      final newRefresh = data['refresh_token'] as String? ?? creds.refreshToken;
      final expiresIn = int.tryParse('${data['expires_in']}') ?? 3600;
      _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));

      if (newRefresh != creds.refreshToken) {
        final updated = TerminalCredentials(
          deviceId: creds.deviceId,
          shopUid: creds.shopUid,
          branchId: creds.branchId,
          refreshToken: newRefresh,
        );
        await _store.writeCredentials(updated);
        _credentials = updated;
      }

      _state = TerminalAuthState.authenticated;
      return _state;
    } on DioException catch (e) {
      final errMsg = e.response?.data?.toString() ?? '';
      if (errMsg.contains('TOKEN_EXPIRED') ||
          errMsg.contains('USER_DISABLED') ||
          errMsg.contains('INVALID_REFRESH_TOKEN') ||
          e.response?.statusCode == 400 ||
          e.response?.statusCode == 403) {
        await handleRevokedOrExpired(
          isRevoked: errMsg.contains('USER_DISABLED') || errMsg.contains('TOKEN_EXPIRED'),
        );
        return _state;
      }
      // Network error: allow offline cached operation
      _state = TerminalAuthState.offlineCached;
      return _state;
    } catch (_) {
      _state = TerminalAuthState.offlineCached;
      return _state;
    }
  }

  Future<void> handleRevokedOrExpired({bool isRevoked = true}) async {
    await _store.clearCredentials();
    _credentials = null;
    _idToken = null;
    _idTokenExpiresAt = null;
    _state = isRevoked ? TerminalAuthState.revoked : TerminalAuthState.expired;
  }

  Future<void> signOut() async {
    await _store.clearCredentials();
    _credentials = null;
    _idToken = null;
    _idTokenExpiresAt = null;
    _state = TerminalAuthState.unlinked;
  }

  bool get hasValidIdToken =>
      _idToken != null &&
      _idTokenExpiresAt != null &&
      DateTime.now().isBefore(_idTokenExpiresAt!.subtract(const Duration(minutes: 2)));
}
