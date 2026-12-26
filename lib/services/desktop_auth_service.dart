import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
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
  final String? email;
  final String authMode; // 'terminal' | 'owner'

  const TerminalCredentials({
    required this.deviceId,
    required this.shopUid,
    required this.branchId,
    required this.refreshToken,
    this.email,
    this.authMode = 'terminal',
  });

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'shopUid': shopUid,
        'branchId': branchId,
        'refreshToken': refreshToken,
        if (email != null) 'email': email,
        'authMode': authMode,
      };

  factory TerminalCredentials.fromJson(Map<String, dynamic> json) {
    return TerminalCredentials(
      deviceId: json['deviceId'] as String,
      shopUid: json['shopUid'] as String,
      branchId: (json['branchId'] as num?)?.toInt() ?? 1,
      refreshToken: json['refreshToken'] as String,
      email: json['email'] as String?,
      authMode: (json['authMode'] as String?) ?? 'terminal',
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
  Future<String?> readDeviceId() async {
    try {
      final val = await _storage.read(key: _kDeviceIdKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDeviceIdKey);
  }

  @override
  Future<void> writeDeviceId(String deviceId) async {
    try {
      await _storage.write(key: _kDeviceIdKey, value: deviceId);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDeviceIdKey, deviceId);
  }

  @override
  Future<TerminalCredentials?> readCredentials() async {
    String? raw;
    try {
      raw = await _storage.read(key: _kCredsKey);
    } catch (_) {}
    if (raw == null || raw.trim().isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(_kCredsKey);
    }
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return TerminalCredentials.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeCredentials(TerminalCredentials creds) async {
    final encoded = jsonEncode(creds.toJson());
    try {
      await _storage.write(key: _kCredsKey, value: encoded);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCredsKey, encoded);
  }

  @override
  Future<void> clearCredentials() async {
    try {
      await _storage.delete(key: _kCredsKey);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCredsKey);
  }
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
  Future<void> Function()? _activeGoogleAuthCancel;
  final ValueNotifier<TerminalAuthState> authStateNotifier =
      ValueNotifier<TerminalAuthState>(TerminalAuthState.unlinked);

  void _setState(TerminalAuthState next) {
    _state = next;
    authStateNotifier.value = next;
  }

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
  String? get email => _credentials?.email;
  String? get authMode => _credentials?.authMode;
  int? get branchId => _credentials?.branchId;
  String? get deviceId => _credentials?.deviceId;
  bool get isConnected =>
      (_state == TerminalAuthState.authenticated ||
          _state == TerminalAuthState.offlineCached) &&
      _credentials != null;

  /// Returns a valid Firebase ID token, automatically refreshing if expired.
  Future<String?> getValidIdToken({bool forceRefresh = false}) async {
    if (!forceRefresh && hasValidIdToken) {
      return _idToken;
    }
    final nextState = await refreshIdToken();
    if (nextState == TerminalAuthState.authenticated) {
      return _idToken;
    }
    return null;
  }

  /// Cancels an in-progress browser Google Sign-In listener, if any.
  Future<void> cancelPendingGoogleSignIn() async {
    final cancel = _activeGoogleAuthCancel;
    _activeGoogleAuthCancel = null;
    if (cancel != null) {
      await cancel();
    }
  }

  /// Signs in with Google via the system browser using a loopback `localhost`
  /// bridge powered by Firebase Auth Web (`quickbill-2a76b.firebaseapp.com`).
  ///
  /// Works identically on Windows, macOS, and Linux without requiring native
  /// C++ Firebase plugins, custom URL schemes, or wiping local SQLite data.
  Future<TerminalCredentials> signInWithGoogleBrowser({
    int branchId = 1,
    void Function(String loginUrl)? onBrowserUrlReady,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    await cancelPendingGoogleSignIn();

    final devId = await getOrCreateDeviceId();
    final stateNonce = const Uuid().v4();
    final completer = Completer<TerminalCredentials>();

    final ipv4Server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = ipv4Server.port;
    HttpServer? ipv6Server;
    try {
      ipv6Server = await HttpServer.bind(InternetAddress.loopbackIPv6, port);
    } catch (_) {
      // IPv6 loopback optional on systems with IPv6 disabled
    }

    Timer? timeoutTimer;

    Future<void> closeServers() async {
      timeoutTimer?.cancel();
      try {
        await ipv4Server.close(force: true);
      } catch (_) {}
      try {
        await ipv6Server?.close(force: true);
      } catch (_) {}
    }

    _activeGoogleAuthCancel = () async {
      await closeServers();
      if (!completer.isCompleted) {
        completer.completeError(
          Exception('Google Login අවලංගු කරන ලදී (Cancelled).'),
        );
      }
    };

    timeoutTimer = Timer(timeout, () async {
      _activeGoogleAuthCancel = null;
      await closeServers();
      if (!completer.isCompleted) {
        completer.completeError(
          Exception('Google Login කාලය අවසන් විය. කරුණාකර නැවත උත්සාහ කරන්න.'),
        );
      }
    });

    final htmlPage = _buildGoogleLoginBridgeHtml(stateNonce: stateNonce);

    Future<void> handleRequest(HttpRequest req) async {
      // Allow popup postMessage communication with firebaseapp.com
      req.response.headers.set('Cross-Origin-Opener-Policy', 'unsafe-none');
      req.response.headers.set('Cache-Control', 'no-store');

      final path = req.uri.path;
      if (req.method == 'GET' && (path == '/login' || path == '/')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.html;
        req.response.write(htmlPage);
        await req.response.close();
        return;
      }

      if (req.method == 'POST' && path == '/callback') {
        try {
          final rawBody = await utf8.decoder.bind(req).join();
          final payload = jsonDecode(rawBody) as Map<String, dynamic>;
          if (payload['state'] != stateNonce) {
            req.response.statusCode = HttpStatus.forbidden;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'ok': false, 'error': 'INVALID_STATE'}));
            await req.response.close();
            return;
          }

          final creds = await _completeGoogleBridgePayload(
            payload: payload,
            deviceId: devId,
            branchId: branchId,
          );

          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true, 'email': creds.email}));
          await req.response.close();

          _activeGoogleAuthCancel = null;
          await closeServers();
          if (!completer.isCompleted) {
            completer.complete(creds);
          }
        } catch (e) {
          req.response.statusCode = HttpStatus.badRequest;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': false, 'error': e.toString()}));
          await req.response.close();
        }
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    }

    ipv4Server.listen(handleRequest, onError: (_) {});
    ipv6Server?.listen(handleRequest, onError: (_) {});

    // IMPORTANT: Must use `localhost` (not 127.0.0.1) so it matches Firebase
    // Auth's default `localhost` authorized domain.
    final loginUrl = 'http://localhost:$port/login?state=$stateNonce';
    onBrowserUrlReady?.call(loginUrl);

    final launched = await launchUrl(
      Uri.parse(loginUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      // Fallback on Windows/macOS via OS shell open if url_launcher returns false
      try {
        if (Platform.isWindows) {
          await Process.run('cmd', ['/c', 'start', '', loginUrl]);
        } else if (Platform.isMacOS) {
          await Process.run('open', [loginUrl]);
        } else if (Platform.isLinux) {
          await Process.run('xdg-open', [loginUrl]);
        }
      } catch (_) {}
    }

    return completer.future;
  }

  Future<TerminalCredentials> _completeGoogleBridgePayload({
    required Map<String, dynamic> payload,
    required String deviceId,
    required int branchId,
  }) async {
    final googleIdToken = payload['googleIdToken'] as String?;
    final googleAccessToken = payload['googleAccessToken'] as String?;
    String? uid = payload['uid'] as String?;
    String? email = payload['email'] as String?;
    String? idTok = payload['firebaseIdToken'] as String?;
    String? refreshTok = payload['firebaseRefreshToken'] as String?;
    int expiresIn = 3600;

    // Mint a dedicated Desktop Firebase session via REST signInWithIdp when
    // Google OAuth ID/Access token is provided by the bridge.
    if ((googleIdToken != null && googleIdToken.isNotEmpty) ||
        (googleAccessToken != null && googleAccessToken.isNotEmpty)) {
      try {
        final parts = <String>[
          if (googleIdToken != null && googleIdToken.isNotEmpty)
            'id_token=${Uri.encodeQueryComponent(googleIdToken)}',
          if (googleAccessToken != null && googleAccessToken.isNotEmpty)
            'access_token=${Uri.encodeQueryComponent(googleAccessToken)}',
          'providerId=google.com',
        ];
        final res = await _dio.post(
          'https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=$_apiKey',
          data: {
            'postBody': parts.join('&'),
            'requestUri': 'http://localhost',
            'returnIdpCredential': true,
            'returnSecureToken': true,
          },
        );
        final data = res.data as Map<String, dynamic>;
        uid = (data['localId'] as String?) ?? uid;
        email = (data['email'] as String?) ?? email;
        idTok = (data['idToken'] as String?) ?? idTok;
        refreshTok = (data['refreshToken'] as String?) ?? refreshTok;
        expiresIn = int.tryParse('${data['expiresIn']}') ?? 3600;
      } catch (_) {
        // Fallback to the verified Firebase JS SDK tokens already in payload
      }
    }

    if (uid == null || uid.isEmpty || idTok == null || refreshTok == null) {
      throw Exception('Google ගිණුමේ Token ලබාගැනීමට නොහැකි විය.');
    }

    final creds = TerminalCredentials(
      deviceId: deviceId,
      shopUid: uid,
      branchId: branchId,
      refreshToken: refreshTok,
      email: email,
      authMode: 'owner',
    );
    await _store.writeCredentials(creds);
    _credentials = creds;
    _idToken = idTok;
    _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));
    _setState(TerminalAuthState.authenticated);

    // Persist active shop UID without clearing or touching local SQLite data!
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('desktop_shop_uid', uid);
      await prefs.setString('active_shop_uid', uid);
    } catch (_) {}

    // Mirror Google credential onto native FirebaseAuth on macOS when available
    if (!Platform.isWindows &&
        !Platform.isLinux &&
        Firebase.apps.isNotEmpty &&
        (googleIdToken != null || googleAccessToken != null)) {
      try {
        await FirebaseAuth.instance.signInWithCredential(
          GoogleAuthProvider.credential(
            idToken: googleIdToken,
            accessToken: googleAccessToken,
          ),
        );
      } catch (_) {}
    }

    return creds;
  }

  String _buildGoogleLoginBridgeHtml({required String stateNonce}) {
    final opts = DefaultFirebaseOptions.web;
    final firebaseConfigJson = jsonEncode({
      'apiKey': opts.apiKey,
      'authDomain': opts.authDomain,
      'projectId': opts.projectId,
      'appId': opts.appId,
    });
    final stateJson = jsonEncode(stateNonce);

    return '''<!DOCTYPE html>
<html lang="si">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>QuickBill POS — Sign in with Google</title>
  <style>
    * { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body {
      margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center;
      background: radial-gradient(circle at top, #1e293b 0%, #0f172a 70%); color: #f8fafc; padding: 20px;
    }
    .card {
      width: 100%; max-width: 440px; background: #1e293b; border: 1px solid rgba(255,255,255,0.12);
      border-radius: 22px; padding: 32px 28px; text-align: center;
      box-shadow: 0 24px 60px rgba(0,0,0,0.45);
    }
    .badge {
      display: inline-block; padding: 4px 12px; border-radius: 999px; font-size: 11px;
      font-weight: 700; letter-spacing: 1.2px; background: rgba(16,185,129,0.15); color: #34d399;
      margin-bottom: 14px;
    }
    h1 { margin: 0 0 8px; font-size: 22px; font-weight: 800; }
    p { margin: 0 0 22px; font-size: 14px; line-height: 1.55; color: #94a3b8; }
    .google-btn {
      width: 100%; display: flex; align-items: center; justify-content: center; gap: 12px;
      background: #ffffff; color: #0f172a; border: none; border-radius: 12px;
      padding: 14px 18px; font-size: 15px; font-weight: 700; cursor: pointer;
      box-shadow: 0 4px 14px rgba(0,0,0,0.2); transition: transform 0.12s, background 0.15s;
    }
    .google-btn:hover { background: #f1f5f9; transform: translateY(-1px); }
    .google-btn:disabled { opacity: 0.65; cursor: wait; transform: none; }
    .alt-link {
      display: inline-block; margin-top: 14px; font-size: 12.5px; color: #38bdf8;
      cursor: pointer; text-decoration: underline; background: none; border: none;
    }
    .status {
      margin-top: 18px; padding: 12px 14px; border-radius: 12px; font-size: 13.5px;
      display: none; line-height: 1.45;
    }
    .status.info { display: block; background: rgba(56,189,248,0.12); color: #7dd3fc; border: 1px solid rgba(56,189,248,0.3); }
    .status.ok { display: block; background: rgba(16,185,129,0.16); color: #6ee7b7; border: 1px solid rgba(16,185,129,0.4); }
    .status.err { display: block; background: rgba(239,68,68,0.15); color: #fca5a5; border: 1px solid rgba(239,68,68,0.35); }
    .safe-note {
      margin-top: 20px; padding-top: 16px; border-top: 1px solid rgba(255,255,255,0.08);
      font-size: 12px; color: #64748b;
    }
  </style>
</head>
<body>
  <div class="card">
    <div class="badge">QUICKBILL DESKTOP CLOUD</div>
    <h1>Google ගිණුමෙන් Login වන්න</h1>
    <p>ඔබ QuickBill Sign Up වුණු Google ගිණුම තෝරන්න. ඔබේ පරිගණකයේ දැනට ඇති කිසිම දත්තයක් මැකෙන්නේ නැත.</p>

    <button id="googleBtn" class="google-btn">
      <svg width="20" height="20" viewBox="0 0 48 48">
        <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>
        <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>
        <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>
        <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>
      </svg>
      <span>Continue with Google</span>
    </button>

    <button id="redirectBtn" class="alt-link">Popup විවෘත නොවුණා නම් මෙතන ඔබන්න (Direct Redirect)</button>

    <div id="statusBox" class="status"></div>
    <div class="safe-note">🔒 ආරක්ෂිත Localhost සම්බන්ධතාවය • QBPOS.UNIO.LK</div>
  </div>

  <script type="module">
    import { initializeApp } from "https://www.gstatic.com/firebasejs/10.13.2/firebase-app.js";
    import {
      getAuth,
      GoogleAuthProvider,
      signInWithPopup,
      signInWithRedirect,
      getRedirectResult
    } from "https://www.gstatic.com/firebasejs/10.13.2/firebase-auth.js";

    const firebaseConfig = $firebaseConfigJson;
    const STATE_NONCE = $stateJson;

    const app = initializeApp(firebaseConfig);
    const auth = getAuth(app);
    const provider = new GoogleAuthProvider();
    provider.setCustomParameters({ prompt: "select_account" });

    const btn = document.getElementById("googleBtn");
    const redirectBtn = document.getElementById("redirectBtn");
    const statusBox = document.getElementById("statusBox");

    function showStatus(kind, msg) {
      statusBox.className = "status " + kind;
      statusBox.textContent = msg;
    }

    async function sendResultToDesktop(result) {
      showStatus("info", "QuickBill POS වෙත ගිණුම සම්බන්ධ කරමින් පවතී...");
      btn.disabled = true;
      redirectBtn.style.display = "none";

      const oauthCred = GoogleAuthProvider.credentialFromResult(result);
      const firebaseIdToken = await result.user.getIdToken(true);
      const payload = {
        state: STATE_NONCE,
        uid: result.user.uid,
        email: result.user.email || "",
        displayName: result.user.displayName || "",
        firebaseIdToken: firebaseIdToken,
        firebaseRefreshToken: result.user.refreshToken,
        googleIdToken: oauthCred ? (oauthCred.idToken || null) : null,
        googleAccessToken: oauthCred ? (oauthCred.accessToken || null) : null
      };

      const resp = await fetch("/callback", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload)
      });
      const data = await resp.json();
      if (!resp.ok || !data.ok) {
        throw new Error(data.error || "Failed to link desktop session");
      }

      showStatus("ok", "✅ සාර්ථකව Login වුණා! (" + (result.user.email || "") + ") දැන් QuickBill POS App එක වෙත ආපසු යන්න. මෙම Tab එක වසා දැමිය හැක.");
      setTimeout(() => { try { window.close(); } catch (_) {} }, 1500);
    }

    function formatAuthError(err) {
      const code = (err && err.code) ? err.code : "";
      if (code === "auth/internal-error") {
        return "Chrome හි Third-Party Cookies අවහිර කර ඇත (auth/internal-error). " +
          "විසඳුම: (1) Chrome address bar එකේ ඇති Eye/Cookie icon එක ඔබා Third-party cookies Allow කර නැවත උත්සාහ කරන්න, " +
          "හෝ (2) QuickBill App එකේ Email & Password වලින් Login වන්න.";
      }
      return "Google Login අසාර්ථක විය: " + ((err && err.message) ? err.message : err);
    }

    // Handle redirect fallback result if returning from Google redirect
    getRedirectResult(auth).then(async (res) => {
      if (res && res.user) {
        sessionStorage.removeItem("qb_redirect_tried");
        await sendResultToDesktop(res);
      }
    }).catch((err) => {
      showStatus("err", formatAuthError(err));
      btn.disabled = false;
    });

    btn.addEventListener("click", async () => {
      btn.disabled = true;
      showStatus("info", "Google ගිණුම තෝරන කවුළුව විවෘත වෙමින් පවතී...");
      try {
        const result = await signInWithPopup(auth, provider);
        sessionStorage.removeItem("qb_redirect_tried");
        await sendResultToDesktop(result);
      } catch (err) {
        const code = (err && err.code) ? err.code : "";
        if (code === "auth/popup-blocked" ||
            (code === "auth/internal-error" && !sessionStorage.getItem("qb_redirect_tried"))) {
          sessionStorage.setItem("qb_redirect_tried", "1");
          showStatus("info", "Direct Google Login වෙත ස්වයංක්‍රීයව යොමු වෙමින්...");
          try {
            await signInWithRedirect(auth, provider);
            return;
          } catch (redirErr) {
            btn.disabled = false;
            showStatus("err", formatAuthError(redirErr));
            return;
          }
        }
        btn.disabled = false;
        showStatus("err", formatAuthError(err));
      }
    });

    redirectBtn.addEventListener("click", async () => {
      btn.disabled = true;
      showStatus("info", "Google ගිණුම් පිටුව වෙත යොමු වෙමින්...");
      await signInWithRedirect(auth, provider);
    });
  </script>
</body>
</html>''';
  }

  /// Signs in directly with a signed-up QuickBill Shop Owner Email & Password
  /// via Firebase Auth REST API (works on Windows, macOS, and Linux without
  /// requiring native C++ Firebase SDK or wiping local SQLite data).
  Future<TerminalCredentials> signInWithEmailPassword({
    required String email,
    required String password,
    int branchId = 1,
  }) async {
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty || password.isEmpty) {
      throw Exception('Email සහ Password දෙකම ඇතුළත් කරන්න.');
    }

    final devId = await getOrCreateDeviceId();
    try {
      final res = await _dio.post(
        'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$_apiKey',
        data: {
          'email': trimmedEmail,
          'password': password,
          'returnSecureToken': true,
        },
      );
      final data = res.data as Map<String, dynamic>;
      final uid = data['localId'] as String?;
      final idTok = data['idToken'] as String?;
      final refreshTok = data['refreshToken'] as String?;
      if (uid == null || idTok == null || refreshTok == null) {
        throw Exception('Firebase login response invalid.');
      }

      final creds = TerminalCredentials(
        deviceId: devId,
        shopUid: uid,
        branchId: branchId,
        refreshToken: refreshTok,
        email: (data['email'] as String?) ?? trimmedEmail,
        authMode: 'owner',
      );
      await _store.writeCredentials(creds);
      _credentials = creds;
      _idToken = idTok;
      final expiresIn = int.tryParse('${data['expiresIn']}') ?? 3600;
      _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));
      _setState(TerminalAuthState.authenticated);

      // Persist active shop UID without clearing or touching local SQLite data!
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('desktop_shop_uid', uid);
        await prefs.setString('active_shop_uid', uid);
      } catch (_) {}

      // On macOS (where native Firebase SDK is initialized), mirror sign-in
      // silently so native FirebaseAuth.instance.currentUser also matches.
      if (!Platform.isWindows && !Platform.isLinux && Firebase.apps.isNotEmpty) {
        try {
          await FirebaseAuth.instance.signInWithEmailAndPassword(
            email: trimmedEmail,
            password: password,
          );
        } catch (_) {}
      }

      return creds;
    } on DioException catch (e) {
      final rawErr = e.response?.data;
      String code = '';
      if (rawErr is Map && rawErr['error'] is Map) {
        code = (rawErr['error']['message'] ?? '').toString();
      } else {
        code = e.message ?? 'NETWORK_ERROR';
      }
      if (code.contains('INVALID_LOGIN_CREDENTIALS') ||
          code.contains('INVALID_PASSWORD') ||
          code.contains('EMAIL_NOT_FOUND')) {
        throw Exception('Email හෝ Password වැරදියි. කරුණාකර නැවත පරීක්ෂා කරන්න.');
      }
      if (code.contains('INVALID_EMAIL')) {
        throw Exception('වලංගු Email ලිපිනයක් ඇතුළත් කරන්න.');
      }
      if (code.contains('USER_DISABLED')) {
        throw Exception('මෙම ගිණුම තාවකාලිකව අත්හිටුවා ඇත (Account Disabled).');
      }
      if (code.contains('TOO_MANY_ATTEMPTS')) {
        throw Exception('වැරදි උත්සාහයන් වැඩියි. මිනිත්තු කිහිපයකින් නැවත උත්සාහ කරන්න.');
      }
      throw Exception('Firebase සම්බන්ධතා දෝෂයක්: $code');
    }
  }

  /// Sends a Firebase password reset email via pure REST API (works on Windows & macOS).
  Future<void> sendPasswordResetEmail(String email) async {
    final trimmed = email.trim();
    if (trimmed.isEmpty) {
      throw Exception('Password reset කිරීමට ඔබේ Email ලිපිනය ඇතුළත් කරන්න.');
    }
    await _dio.post(
      'https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=$_apiKey',
      data: {
        'requestType': 'PASSWORD_RESET',
        'email': trimmed,
      },
    );
  }

  /// Sends a 6-digit SMS OTP via the `sendPhoneOtp` Cloud Function (SMSAPI.lk).
  /// `purpose`: `'login'` for sign-in, `'link'` for attaching a phone to an
  /// existing Email/Google account without losing any shop data.
  Future<({String phone, int cooldownSec, int expiresInSec})> sendPhoneOtp({
    required String phone,
    String purpose = 'login',
  }) async {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) {
      throw Exception('කරුණාකර ඔබේ ජංගම දුරකථන අංකය ඇතුළත් කරන්න (උදා: 077 123 4567).');
    }
    try {
      final res = await _dio.post(
        '$_functionsBaseUrl/sendPhoneOtp',
        data: {
          'phone': trimmed,
          'purpose': purpose,
        },
      );
      final data = (res.data as Map<String, dynamic>?) ?? const {};
      return (
        phone: (data['phone'] as String?) ?? trimmed,
        cooldownSec: (data['cooldownSec'] as num?)?.toInt() ?? 60,
        expiresInSec: (data['expiresInSec'] as num?)?.toInt() ?? 300,
      );
    } on DioException catch (e) {
      final body = e.response?.data;
      final msg = body is Map ? (body['message']?.toString() ?? '') : '';
      throw Exception(
        msg.isNotEmpty ? msg : 'SMS OTP යැවීමට නොහැකි විය. අන්තර්ජාල සම්බන්ධතාව පරීක්ෂා කරන්න.',
      );
    }
  }

  /// Verifies a 6-digit SMS OTP, exchanges the minted Firebase Custom Token,
  /// and signs the owner into their shop (preserving all local SQLite data).
  Future<TerminalCredentials> verifyPhoneOtpAndSignIn({
    required String phone,
    required String otp,
    int branchId = 1,
  }) async {
    final cleanOtp = otp.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(cleanOtp)) {
      throw Exception('කරුණාකර ඉලක්කම් 6ක OTP කේතය ඇතුළත් කරන්න.');
    }

    try {
      final res = await _dio.post(
        '$_functionsBaseUrl/verifyPhoneOtp',
        data: {
          'phone': phone.trim(),
          'otp': cleanOtp,
        },
      );
      final data = res.data as Map<String, dynamic>;
      final customToken = data['customToken'] as String;
      final uid = data['uid'] as String;
      final email = data['email'] as String?;

      final exchange = await exchangeCustomToken(customToken);
      final deviceId = await getOrCreateDeviceId();
      final creds = TerminalCredentials(
        deviceId: deviceId,
        shopUid: uid,
        branchId: branchId,
        refreshToken: exchange['refreshToken'] as String,
        email: email ?? (data['phone'] as String?),
        authMode: 'owner',
      );
      await _store.writeCredentials(creds);
      _credentials = creds;
      _idToken = exchange['idToken'] as String;
      final expiresIn = int.tryParse('${exchange['expiresIn']}') ?? 3600;
      _idTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresIn));
      _setState(TerminalAuthState.authenticated);

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('desktop_shop_uid', uid);
        await prefs.setString('active_shop_uid', uid);
      } catch (_) {}

      // Mirror sign-in onto native FirebaseAuth on macOS when available
      if (!Platform.isWindows && !Platform.isLinux && Firebase.apps.isNotEmpty) {
        try {
          await FirebaseAuth.instance.signInWithCustomToken(customToken);
        } catch (_) {}
      }

      return creds;
    } on DioException catch (e) {
      final body = e.response?.data;
      final msg = body is Map ? (body['message']?.toString() ?? '') : '';
      throw Exception(
        msg.isNotEmpty ? msg : 'OTP තහවුරු කිරීමට නොහැකි විය. නැවත උත්සාහ කරන්න.',
      );
    }
  }

  /// Links a verified Sri Lankan mobile number to the currently signed-in
  /// Email/Google owner account (same UID, zero data loss).
  Future<String> linkPhoneWithOtp({
    required String phone,
    required String otp,
  }) async {
    final token = await getValidIdToken();
    if (token == null || token.isEmpty) {
      throw Exception('කරුණාකර මුලින්ම Google හෝ Email ගිණුමෙන් log වන්න.');
    }
    try {
      final res = await _dio.post(
        '$_functionsBaseUrl/linkPhoneOtp',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
        data: {
          'phone': phone.trim(),
          'otp': otp.trim(),
        },
      );
      final data = (res.data as Map<String, dynamic>?) ?? const {};
      return (data['phone'] as String?) ?? phone.trim();
    } on DioException catch (e) {
      final body = e.response?.data;
      final msg = body is Map ? (body['message']?.toString() ?? '') : '';
      throw Exception(
        msg.isNotEmpty ? msg : 'දුරකථන අංකය සම්බන්ධ කිරීමට නොහැකි විය.',
      );
    }
  }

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
    _setState(TerminalAuthState.pairingPending);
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
    _setState(TerminalAuthState.authenticated);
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
      _setState(TerminalAuthState.unlinked);
      return _state;
    }
    _credentials = creds;
    return await refreshIdToken();
  }

  Future<TerminalAuthState> refreshIdToken() async {
    final creds = _credentials ?? await _store.readCredentials();
    if (creds == null) {
      _setState(TerminalAuthState.unlinked);
      return _state;
    }
    _credentials = creds;
    _setState(TerminalAuthState.refreshing);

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
          email: creds.email,
          authMode: creds.authMode,
        );
        await _store.writeCredentials(updated);
        _credentials = updated;
      }

      _setState(TerminalAuthState.authenticated);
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
      _setState(TerminalAuthState.offlineCached);
      return _state;
    } catch (_) {
      _setState(TerminalAuthState.offlineCached);
      return _state;
    }
  }

  Future<void> handleRevokedOrExpired({bool isRevoked = true}) async {
    await _store.clearCredentials();
    _credentials = null;
    _idToken = null;
    _idTokenExpiresAt = null;
    _setState(isRevoked ? TerminalAuthState.revoked : TerminalAuthState.expired);
  }

  /// Signs out of the Firebase Cloud token ONLY, keeping 100% of local SQLite data intact.
  Future<void> signOut() async {
    await _store.clearCredentials();
    _credentials = null;
    _idToken = null;
    _idTokenExpiresAt = null;
    _setState(TerminalAuthState.unlinked);
    if (!Platform.isWindows && !Platform.isLinux && Firebase.apps.isNotEmpty) {
      try {
        await FirebaseAuth.instance.signOut();
      } catch (_) {}
    }
  }

  bool get hasValidIdToken =>
      _idToken != null &&
      _idTokenExpiresAt != null &&
      DateTime.now().isBefore(_idTokenExpiresAt!.subtract(const Duration(minutes: 2)));
}
