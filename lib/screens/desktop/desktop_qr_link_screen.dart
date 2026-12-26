import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../config/theme.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/staff_login_service.dart';
import '../../widgets/store_logo_widget.dart';

/// Default test shop UID pre-configured with demo products, categories, and cashiers
const String kDefaultTestShopUid = 'iiFadszr3lZYVMX61f7hbIB56492';

/// QR and Code-based shop linking screen for the Windows / Desktop app.
/// Supports multiple join methods:
///   1. Scan QR code from mobile app (Settings → Open on PC).
///   2. Enter the 6-digit PC pairing code in the mobile app.
///   3. Enter Shop Code / UID, Staff Code, or TEST directly on PC.
///   4. One-Click Test Mode for fast desktop testing.
///   5. Sign in directly with Store Owner Email & Password.
class DesktopQrLinkScreen extends StatefulWidget {
  final void Function(String shopUid) onLinked;

  const DesktopQrLinkScreen({super.key, required this.onLinked});

  @override
  State<DesktopQrLinkScreen> createState() => _DesktopQrLinkScreenState();
}

class _DesktopQrLinkScreenState extends State<DesktopQrLinkScreen>
    with SingleTickerProviderStateMixin {
  String? _sessionId;
  String? _pairingCode;
  String? _syncStatus;
  PairingChallenge? _secureChallenge;
  Timer? _securePollTimer;
  bool _isClaiming = false;
  StreamSubscription<DocumentSnapshot>? _sessionSub;
  Timer? _pollTimer;
  Timer? _refreshTimer;
  double _countdown = 90.0;
  Timer? _countdownTimer;
  late AnimationController _pulseController;

  // Code Input State (for manual/test dialog)
  final _codeController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _otpSent = false;
  bool _otpLoading = false;
  String? _otpNormalizedPhone;
  int _otpCooldownSec = 0;
  Timer? _otpCooldownTimer;
  bool _isActionLoading = false;
  String? _actionError;
  bool _showPassword = false;
  bool _isOwnerLoginExpanded = false;
  bool _qrHovered = false;
  bool _isSi = true;
  StateSetter? _dialogSetState;

  void _safeSetState(VoidCallback fn) {
    if (mounted) {
      setState(fn);
    } else {
      fn();
    }
    _dialogSetState?.call(() {});
  }

  void _completeLinking(String shopUid) {
    if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    widget.onLinked(shopUid);
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _createSession();
  }

  void _cleanupSession(String? sessionId) {
    if (sessionId == null) return;
    // 1. Fire-and-forget REST delete (platform independent)
    try {
      final client = HttpClient();
      final uri = Uri.parse(
        'https://firestore.googleapis.com/v1/projects/quickbill-2a76b/databases/(default)/documents/pc_sessions/$sessionId',
      );
      client.deleteUrl(uri).then((req) async {
        final resp = await req.close();
        await resp.drain();
        client.close();
      }).catchError((_) {
        client.close();
        return null;
      });
    } catch (_) {}

    // 2. Native Firestore delete if available
    if (Firebase.apps.isNotEmpty) {
      FirebaseFirestore.instance
          .collection('pc_sessions')
          .doc(sessionId)
          .delete()
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    DesktopAuthService.instance.cancelPendingGoogleSignIn();
    _cleanupSession(_sessionId);
    _pollTimer?.cancel();
    _sessionSub?.cancel();
    _refreshTimer?.cancel();
    _countdownTimer?.cancel();
    _pulseController.dispose();
    _codeController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _otpCooldownTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _createSession() async {
    // Clean up previous timers and session doc if refreshing
    _pollTimer?.cancel();
    _sessionSub?.cancel();
    _refreshTimer?.cancel();
    _countdownTimer?.cancel();

    _cleanupSession(_sessionId);

    // ── STEP 1: Generate session & code synchronously — zero delay, zero timeout ──
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rng = Random.secure();
    final sessionId = 'pc_${List.generate(20, (_) => chars[rng.nextInt(chars.length)]).join()}';
    final pairingCode = (100000 + rng.nextInt(900000)).toString();

    // ── STEP 2: Show QR immediately — user sees it right away ──
    if (!mounted) return;
    setState(() {
      _sessionId = sessionId;
      _pairingCode = pairingCode;
      _countdown = 90.0;
      _syncStatus = null;
    });

    // Start countdown timer immediately
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) { timer.cancel(); return; }
      setState(() {
        _countdown = (_countdown - 1).clamp(0, 90);
      });
    });

    // Auto-refresh after 90 seconds
    _refreshTimer = Timer(const Duration(seconds: 90), () {
      _createSession();
    });

    // ── STEP 3: Create secure Phase A/B pairing challenge & poll ──
    // (Legacy unauthenticated pc_sessions REST write removed — locked in firestore.rules)
    _initSecureChallenge();
  }

  Future<void> _initSecureChallenge() async {
    _securePollTimer?.cancel();
    try {
      final ch = await DesktopAuthService.instance.createPairingChallenge(
        deviceName: Platform.localHostname,
      );
      if (!mounted) return;
      setState(() => _secureChallenge = ch);

      _securePollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
        if (!mounted || _secureChallenge == null || _secureChallenge!.isExpired) {
          timer.cancel();
          return;
        }
        if (_isClaiming) return;
        _isClaiming = true;
        try {
          final creds = await DesktopAuthService.instance.claimAndAuthenticate(
            challengeId: _secureChallenge!.challengeId,
            nonce: _secureChallenge!.nonce,
          );
          timer.cancel();
          if (mounted) _completeLinking(creds.shopUid);
        } catch (_) {
          // 409 NOT_AUTHORIZED while waiting; keep polling until authorized or expired
        } finally {
          _isClaiming = false;
        }
      });
    } catch (_) {
      // Fallback to legacy session if offline or Cloud Function unreachable
    }
  }

  /// Writes the pairing session to Firestore in the background.
  /// Uses direct REST API first so Windows never hangs on native C++ Firebase plugins.
  Future<void> _writeSessionToFirestore(String sessionId, String pairingCode) async {
    bool written = false;

    // 1. Direct REST write to Firestore
    final client = HttpClient();
    try {
      final uri = Uri.parse(
        'https://firestore.googleapis.com/v1/projects/quickbill-2a76b/databases/(default)/documents/pc_sessions/$sessionId',
      );
      final req = await client.patchUrl(uri).timeout(const Duration(seconds: 5));
      req.headers.contentType = ContentType.json;
      final body = jsonEncode({
        'fields': {
          'status': {'stringValue': 'pending'},
          'pairingCode': {'stringValue': pairingCode},
          'expiresAt': {'stringValue': DateTime.now().add(const Duration(minutes: 5)).toIso8601String()},
          'createdAt': {'timestampValue': DateTime.now().toUtc().toIso8601String()},
        }
      });
      req.write(body);
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        written = true;
      }
      await resp.drain();
    } catch (e) {
      debugPrint('DesktopQrLinkScreen REST write session note: $e');
    } finally {
      client.close();
    }

    // 2. Also try native Firestore only if already initialized AND authenticated
    if (!written &&
        Firebase.apps.isNotEmpty &&
        FirebaseAuth.instance.currentUser != null) {
      try {
        await FirebaseFirestore.instance.collection('pc_sessions').doc(sessionId).set({
          'status': 'pending',
          'pairingCode': pairingCode,
          'createdAt': FieldValue.serverTimestamp(),
          'expiresAt': DateTime.now().add(const Duration(minutes: 5)).toIso8601String(),
        }).timeout(const Duration(seconds: 4));
        written = true;
      } catch (e) {
        debugPrint('DesktopQrLinkScreen native Firestore write fallback note: $e');
      }
    }

    if (!written && mounted) {
      // Never wipe or hide QR code! Just display a subtle status indicator
      setState(() {
        _syncStatus = 'Offline mode (Cloud sync pending). Start on this PC or enter a linking code below.';
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _syncStatus = null;
    });

    // ── STEP 4: Poll for mobile authentication via REST every 1.5s ──
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final shopUid = await _checkSessionStatusViaRest(sessionId);
      if (shopUid != null && mounted) {
        timer.cancel();
        _cleanupSession(sessionId);
        _completeLinking(shopUid);
      }
    });

    // ── STEP 5: Also listen via native Firestore stream if available ──
    if (Firebase.apps.isNotEmpty) {
      try {
        _sessionSub = FirebaseFirestore.instance
            .collection('pc_sessions')
            .doc(sessionId)
            .snapshots()
            .listen((snap) {
          if (!snap.exists) return;
          final data = snap.data();
          if (data == null) return;
          if (data['status'] == 'authenticated' && data['shopUid'] != null) {
            _pollTimer?.cancel();
            _sessionSub?.cancel();
            _cleanupSession(sessionId);
            _completeLinking(data['shopUid'] as String);
          }
        }, onError: (err) {
          debugPrint('DesktopQrLinkScreen native stream error: $err');
        });
      } catch (_) {}
    }
  }

  Future<String?> _checkSessionStatusViaRest(String sessionId) async {
    final client = HttpClient();
    try {
      final uri = Uri.parse(
        'https://firestore.googleapis.com/v1/projects/quickbill-2a76b/databases/(default)/documents/pc_sessions/$sessionId',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      final resp = await req.close().timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final body = await resp.transform(utf8.decoder).join();
        final data = jsonDecode(body) as Map<String, dynamic>;
        final fields = data['fields'] as Map<String, dynamic>?;
        if (fields != null) {
          final status = fields['status']?['stringValue'] as String?;
          final shopUid = fields['shopUid']?['stringValue'] as String?;
          if (status == 'authenticated' && shopUid != null && shopUid.isNotEmpty) {
            return shopUid;
          }
        }
      }
    } catch (_) {
      // Ignore transient polling exceptions
    } finally {
      client.close();
    }
    return null;
  }

  Future<void> _linkWithCode(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty) {
      _safeSetState(() => _actionError = 'Please enter a 6-digit pairing/staff code or Shop UID');
      return;
    }

    _safeSetState(() {
      _isActionLoading = true;
      _actionError = null;
    });

    try {
      // 1. Fast path for local offline PC shop (and test/demo mode ONLY in debug builds)
      final upper = code.toUpperCase();
      if (upper == 'LOCAL' || upper == 'OFFLINE') {
        _completeLinking('local_pc_shop');
        return;
      }
      if (kDebugMode &&
          (upper == 'TEST' || upper == 'DEMO' || upper == 'TESTING' || code == '123456' || code == '999999')) {
        _completeLinking(kDefaultTestShopUid);
        return;
      }

      // 2. 6-digit code validation (Staff code or PC pairing code)
      if (RegExp(r'^\d{6}$').hasMatch(code)) {
        // A. Staff handshake code check
        try {
          final credentials = await StaffLoginService.instance.validateLoginCode(code);
          if (credentials != null && credentials['owner_uid'] != null) {
            _completeLinking(credentials['owner_uid'] as String);
            return;
          }
        } catch (e) {
          debugPrint('Staff login code check error: $e');
        }

        // B. PC session pairing code check
        try {
          final snap = await FirebaseFirestore.instance
              .collection('pc_sessions')
              .where('pairingCode', isEqualTo: code)
              .where('status', isEqualTo: 'authenticated')
              .limit(1)
              .get();
          if (snap.docs.isNotEmpty) {
            final data = snap.docs.first.data();
            if (data['shopUid'] != null) {
              _completeLinking(data['shopUid'] as String);
              return;
            }
          }
        } catch (e) {
          debugPrint('PC pairing code check error: $e');
        }
      }

      // 3. Direct Shop UID check
      if (code.length >= 10) {
        try {
          final userDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(code)
              .get();
          if (userDoc.exists) {
            _completeLinking(code);
            return;
          }
        } catch (_) {
          // If offline or permission rules restrict direct doc get,
          // connect with the specified Shop UID directly
          _completeLinking(code);
          return;
        }
      }

      throw Exception('Code "$code" not recognized. Please enter a valid 6-digit pairing/staff code or your Shop UID.');
    } catch (e) {
      _safeSetState(() {
        _actionError = e.toString().replaceAll('Exception: ', '');
        _isActionLoading = false;
      });
    }
  }

  void _startOtpCooldown(int seconds) {
    _otpCooldownTimer?.cancel();
    _safeSetState(() => _otpCooldownSec = seconds);
    _otpCooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_otpCooldownSec <= 1) {
        t.cancel();
        setState(() => _otpCooldownSec = 0);
      } else {
        setState(() => _otpCooldownSec--);
      }
    });
  }

  Future<void> _sendInlineOtp() async {
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      _safeSetState(() => _actionError = _isSi
          ? 'කරුණාකර ඔබේ ජංගම දුරකථන අංකය ඇතුළත් කරන්න.'
          : 'Please enter your mobile number.');
      return;
    }
    _safeSetState(() {
      _otpLoading = true;
      _actionError = null;
    });
    try {
      final res = await DesktopAuthService.instance.sendPhoneOtp(
        phone: phone,
        purpose: 'login',
      );
      if (!mounted) return;
      _safeSetState(() {
        _otpSent = true;
        _otpNormalizedPhone = res.phone;
        _otpLoading = false;
      });
      _startOtpCooldown(res.cooldownSec);
    } catch (e) {
      if (!mounted) return;
      _safeSetState(() {
        _otpLoading = false;
        _actionError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _verifyInlineOtp() async {
    final phone = _otpNormalizedPhone ?? _phoneController.text.trim();
    final otp = _otpController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      _safeSetState(() => _actionError = _isSi
          ? 'ඉලක්කම් 6ක SMS OTP කේතය ඇතුළත් කරන්න.'
          : 'Enter the 6-digit SMS OTP code.');
      return;
    }
    _safeSetState(() {
      _otpLoading = true;
      _actionError = null;
    });
    try {
      final creds = await DesktopAuthService.instance.verifyPhoneOtpAndSignIn(
        phone: phone,
        otp: otp,
      );
      _safeSetState(() => _otpLoading = false);
      _completeLinking(creds.shopUid);
    } catch (e) {
      if (!mounted) return;
      _safeSetState(() {
        _otpLoading = false;
        _actionError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _showQrLinkDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ),
                _buildQrView(showActions: false),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _signInWithGoogle() async {
    _safeSetState(() {
      _isActionLoading = true;
      _actionError = null;
    });

    try {
      final creds = await DesktopAuthService.instance.signInWithGoogleBrowser();
      _safeSetState(() => _isActionLoading = false);
      _completeLinking(creds.shopUid);
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '');
      _safeSetState(() {
        _actionError = msg;
        _isActionLoading = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Google sign-in failed: $msg'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _signInWithEmailPassword() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _safeSetState(() => _actionError = 'Please enter both email and password');
      return;
    }

    _safeSetState(() {
      _isActionLoading = true;
      _actionError = null;
    });

    try {
      final creds = await DesktopAuthService.instance.signInWithEmailPassword(
        email: email,
        password: password,
      );
      _completeLinking(creds.shopUid);
    } catch (e) {
      _safeSetState(() {
        _actionError = 'Login failed: ${e.toString().replaceAll('Exception: ', '')}';
        _isActionLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070B14),
      body: Stack(
        children: [
          // Clean, modern deep midnight slate backdrop (zero muddy brown/orange wash)
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF0B1222),
                      Color(0xFF070B14),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Ultra-subtle cool blue atmospheric glow behind the card
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.32),
                    radius: 0.85,
                    colors: [
                      const Color(0xFF3B82F6).withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Top-right Language Toggle (සිං / EN)
          Positioned(
            top: 20,
            right: 24,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _safeSetState(() => _isSi = !_isSi),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.translate_rounded, size: 15, color: AppTheme.primaryGreen),
                    const SizedBox(width: 6),
                    Text(
                      _isSi ? 'සිංහල • EN' : 'English • සිං',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 24.0, horizontal: 16.0),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, 22 * (1 - t)),
                    child: child,
                  ),
                ),
                child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Logo + Title
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  StoreLogoWidget(
                    size: 48,
                    borderRadius: 12,
                    fallback: Image.asset(
                      'assets/images/logo.png',
                      width: 48,
                      height: 48,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AppTheme.primaryGreen, AppTheme.primaryBlue],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 28),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'QuickBill POS',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  Platform.isMacOS
                      ? 'MACOS DESKTOP EDITION'
                      : Platform.isWindows
                          ? 'WINDOWS DESKTOP EDITION'
                          : 'DESKTOP EDITION',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: Colors.white60,
                    letterSpacing: 2,
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Ultra-simple single centered login card (Phone SMS OTP first)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: const EdgeInsets.all(30),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B).withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.36),
                        blurRadius: 36,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: _buildSimpleLoginCard(),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _isSi
                    ? 'දින 30 නොමිලේ Trial • දත්ත සියල්ල ආරක්ෂිතයි'
                    : '30-day free trial • Your shop data stays safe',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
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

  void _showManualLoginDialog() {
    _actionError = null;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            _dialogSetState = setDialogState;
            return Dialog(
              backgroundColor: const Color(0xFF1E293B),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Colors.white12),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480, maxHeight: 680),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.vpn_key_rounded, color: AppTheme.primaryGreen, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                kDebugMode ? 'Account Login & Debug Test Mode' : 'Connect Shop Account',
                                style: GoogleFonts.outfit(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.white60),
                            onPressed: () {
                              _dialogSetState = null;
                              Navigator.of(dialogCtx).pop();
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Flexible(
                        child: SingleChildScrollView(
                          child: _buildCodeEntryView(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      _dialogSetState = null;
    });
  }

  Widget _buildQrView({bool showActions = true}) {
    return Column(
      children: [
        Text(
          _isSi ? 'Phone QR එකෙන් සම්බන්ධ කරන්න' : 'Link with QuickBill Mobile',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          _isSi
              ? 'Phone App → Settings → Open on PC'
              : 'Open QuickBill on phone → Settings → Open on PC',
          style: GoogleFonts.inter(fontSize: 12, color: Colors.white54),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),

        // QR Code Container - Interactive hover lift & glow
        if (_sessionId != null)
          MouseRegion(
            onEnter: (_) => _safeSetState(() => _qrHovered = true),
            onExit: (_) => _safeSetState(() => _qrHovered = false),
            child: AnimatedScale(
              scale: _qrHovered ? 1.035 : 1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _qrHovered
                        ? AppTheme.primaryGreen.withValues(alpha: 0.85)
                        : Colors.transparent,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: _qrHovered
                          ? AppTheme.primaryGreen.withValues(alpha: 0.30)
                          : Colors.black.withValues(alpha: 0.25),
                      blurRadius: _qrHovered ? 28 : 16,
                      offset: Offset(0, _qrHovered ? 8 : 4),
                    ),
                  ],
                ),
                child: QrImageView(
              data: _secureChallenge != null
                  ? jsonEncode({
                      'type': 'quickbill_pair',
                      'challengeId': _secureChallenge!.challengeId,
                      'nonce': _secureChallenge!.nonce,
                      'deviceName': Platform.localHostname,
                    })
                  : 'quickbill://link?session=$_sessionId',
              version: QrVersions.auto,
              size: 200,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: Color(0xFF0F172A),
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.circle,
                color: Color(0xFF0F172A),
              ),
            ),
              ),
            ),
          )
        else
          SizedBox(
            width: 220,
            height: 220,
            child: Center(
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (_, __) => CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(
                    Color.lerp(AppTheme.primaryGreen, AppTheme.primaryBlue, _pulseController.value)!,
                  ),
                ),
              ),
            ),
          ),

        const SizedBox(height: 16),

        // Pairing Code Box
        if (_pairingCode != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.pin_rounded, color: AppTheme.primaryGreen, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Pairing Code: ',
                  style: GoogleFonts.inter(color: Colors.white60, fontSize: 13),
                ),
                Text(
                  '${_pairingCode!.substring(0, 3)} ${_pairingCode!.substring(3)}',
                  style: GoogleFonts.jetBrainsMono(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(width: 10),
                IconButton(
                  tooltip: 'Copy Code',
                  icon: const Icon(Icons.copy_rounded, size: 16, color: Colors.white70),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _pairingCode!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Pairing code copied to clipboard')),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Reassuring Status Pill (clean customer-facing message)
        if (_syncStatus != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.offline_bolt_rounded, color: AppTheme.primaryGreen, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _isSi
                        ? 'දින 3ක් Offline වැඩ කරයි • 30-day Trial සඳහා එක් වරක් Internet සම්බන්ධ කරන්න'
                        : 'Works offline • Connect online once within 3 days to activate 30-day trial',
                    style: GoogleFonts.inter(fontSize: 12, color: Colors.white.withValues(alpha: 0.9)),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _createSession,
                  child: const Icon(Icons.refresh_rounded, color: AppTheme.primaryGreen, size: 16),
                ),
              ],
            ),
          ),
        ],

        // Countdown Bar
        if (_sessionId != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _countdown / 90,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(
                _countdown > 25 ? AppTheme.primaryGreen : Colors.orange,
              ),
              minHeight: 4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'QR refreshes in ${_countdown.toInt()}s',
            style: GoogleFonts.inter(fontSize: 11, color: Colors.white38),
          ),
        ],

        if (showActions) ...[
          const SizedBox(height: 16),

          if (_actionError != null) ...[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.redAccent.withValues(alpha: 0.45)),
              ),
              child: Text(
                _actionError!,
                style: GoogleFonts.inter(fontSize: 12, color: Colors.red.shade200),
                textAlign: TextAlign.center,
              ),
            ),
          ],

          _buildPrimaryActionButtons(),
        ],
      ],
    );
  }

  Widget _buildSimpleLoginCard() {
    final busy = _otpLoading || _isActionLoading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _isSi ? 'ඔබේ වෙළඳසැලට පිවිසෙන්න' : 'Sign in to QuickBill',
          textAlign: TextAlign.center,
          style: GoogleFonts.notoSansSinhala(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isSi
              ? 'ජංගම දුරකථන අංකය ඇතුළත් කර SMS කේතයෙන් පිවිසෙන්න'
              : 'Enter your mobile number to continue with SMS',
          textAlign: TextAlign.center,
          style: GoogleFonts.notoSansSinhala(
            fontSize: 12.8,
            color: Colors.white60,
          ),
        ),
        const SizedBox(height: 22),

        // Inline Phone Number Input
        TextField(
          controller: _phoneController,
          enabled: !_otpSent && !busy,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d+\s\-]'))],
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: Colors.white,
          ),
          decoration: InputDecoration(
            labelText: _isSi ? 'දුරකථන අංකය' : 'Mobile Number',
            labelStyle: const TextStyle(color: Colors.white60, fontSize: 13),
            hintText: '077 123 4567',
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.25)),
            prefixIcon: const Icon(Icons.phone_android_rounded, color: AppTheme.primaryGreen, size: 20),
            filled: true,
            fillColor: const Color(0xFF0F172A).withValues(alpha: 0.72),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: AppTheme.primaryGreen, width: 1.5),
            ),
          ),
          onSubmitted: (_) => _otpSent ? null : _sendInlineOtp(),
        ),

        // Inline 6-digit OTP input once SMS is sent
        if (_otpSent) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  _isSi
                      ? '${_otpNormalizedPhone ?? _phoneController.text} වෙත කේතය යැව්වා'
                      : 'Code sent to ${_otpNormalizedPhone ?? _phoneController.text}',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12,
                    color: AppTheme.primaryGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          _otpSent = false;
                          _otpController.clear();
                          _actionError = null;
                        }),
                child: Text(
                  _isSi ? 'වෙනස් කරන්න' : 'Change',
                  style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _otpController,
            enabled: !busy,
            autofocus: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: GoogleFonts.inter(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: 10,
              color: Colors.white,
            ),
            decoration: InputDecoration(
              counterText: '',
              hintText: '••••••',
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.2)),
              filled: true,
              fillColor: const Color(0xFF0F172A).withValues(alpha: 0.8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: AppTheme.primaryGreen.withValues(alpha: 0.5)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AppTheme.primaryGreen, width: 1.6),
              ),
            ),
            onSubmitted: (_) => _verifyInlineOtp(),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: (_otpCooldownSec > 0 || busy) ? null : _sendInlineOtp,
              child: Text(
                _otpCooldownSec > 0
                    ? (_isSi ? 'නැවත යවන්න (${_otpCooldownSec}s)' : 'Resend in ${_otpCooldownSec}s')
                    : (_isSi ? 'නැවත යවන්න' : 'Resend OTP'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],

        if (_actionError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.45)),
            ),
            child: Text(
              _actionError!,
              style: GoogleFonts.notoSansSinhala(fontSize: 12, color: Colors.red.shade200),
            ),
          ),
        ],

        const SizedBox(height: 16),

        // ONE clear primary button
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: busy ? null : (_otpSent ? _verifyInlineOtp : _sendInlineOtp),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.black87,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              elevation: 0,
            ),
            icon: _otpLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black87),
                  )
                : Icon(
                    _otpSent ? Icons.verified_user_rounded : Icons.sms_outlined,
                    size: 19,
                    color: Colors.black87,
                  ),
            label: Text(
              _otpSent
                  ? (_isSi ? 'තහවුරු කර පිවිසෙන්න' : 'Verify & Sign In')
                  : (_isSi ? 'SMS කේතය යවන්න' : 'Send SMS Code'),
              style: GoogleFonts.notoSansSinhala(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: Colors.black87,
              ),
            ),
          ),
        ),

        // Subtle divider
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Row(
            children: [
              Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.1))),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  _isSi ? 'හෝ' : 'OR',
                  style: GoogleFonts.inter(fontSize: 11, color: Colors.white38, fontWeight: FontWeight.w600),
                ),
              ),
              Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.1))),
            ],
          ),
        ),

        // Quiet single row of secondary options
        Row(
          children: [
            Expanded(
              child: _secondaryOptionChip(
                onTap: busy ? null : _signInWithGoogle,
                leading: Text(
                  'G',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF60A5FA),
                  ),
                ),
                label: 'Google',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _secondaryOptionChip(
                onTap: busy ? null : _showQrLinkDialog,
                leading: const Icon(Icons.qr_code_2_rounded, size: 16, color: Colors.white70),
                label: 'Phone QR',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _secondaryOptionChip(
                onTap: busy ? null : _showManualLoginDialog,
                leading: const Icon(Icons.email_outlined, size: 16, color: Colors.white70),
                label: 'Email',
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),
        Center(
          child: TextButton.icon(
            onPressed: busy ? null : () => _linkWithCode('LOCAL'),
            icon: const Icon(Icons.computer_rounded, size: 15, color: Colors.white54),
            label: Text(
              _isSi ? 'Internet නැද්ද? Offline පටන් ගන්න' : 'No internet? Start offline',
              style: GoogleFonts.notoSansSinhala(fontSize: 12, color: Colors.white60),
            ),
          ),
        ),
      ],
    );
  }

  Widget _secondaryOptionChip({
    required VoidCallback? onTap,
    required Widget leading,
    required String label,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            leading,
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12.2,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryActionButtons() {
    return _buildSimpleLoginCard();
  }

  Widget _buildCodeEntryView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. One-Click Instant Test Mode (Debug builds ONLY)
        if (kDebugMode) ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF10B981).withValues(alpha: 0.15),
                const Color(0xFF0284C7).withValues(alpha: 0.15),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.bolt_rounded, color: Color(0xFF10B981), size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Instant Test Account',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          'Instant join for Windows test version',
                          style: GoogleFonts.inter(color: Colors.white60, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'RECOMMENDED',
                      style: TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Pre-loaded with sample products, categories, and cashier logins. Zero phone or QR scan needed.',
                style: GoogleFonts.inter(color: Colors.white70, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isActionLoading ? null : () => _linkWithCode('TEST'),
                  icon: _isActionLoading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 20),
                  label: Text(
                    _isActionLoading ? 'Connecting...' : 'Launch Test Account (Instant)',
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // Divider
        Row(
          children: [
            const Expanded(child: Divider(color: Colors.white12)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'OR ENTER ACCOUNT CODE',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Colors.white38,
                  letterSpacing: 1,
                ),
              ),
            ),
            const Expanded(child: Divider(color: Colors.white12)),
          ],
        ),

        const SizedBox(height: 16),
        ],

        // Error message if any
        if (_actionError != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _actionError!,
                    style: GoogleFonts.inter(color: Colors.red.shade200, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Manual Code Input
        Text(
          '6-Digit Pairing / Staff Code or Shop UID',
          style: GoogleFonts.inter(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _codeController,
                style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Enter 6-digit code or Shop UID',
                  hintStyle: GoogleFonts.inter(color: Colors.white24, fontSize: 12),
                  prefixIcon: const Icon(Icons.pin_rounded, color: Colors.white38, size: 18),
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AppTheme.primaryGreen),
                  ),
                ),
                onSubmitted: (val) => _linkWithCode(val),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _isActionLoading ? null : () => _linkWithCode(_codeController.text),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Join'),
            ),
          ],
        ),

        const SizedBox(height: 18),

        // Primary Continue with Google Button
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _isActionLoading ? null : _signInWithGoogle,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF0F172A),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFF1F5F9),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    'G',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFF4285F4),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  _isActionLoading
                      ? 'Waiting for Google Browser Login...'
                      : 'Continue with Google (Google ගිණුමෙන්)',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // Store Owner Account Login (Email & Password)
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A).withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white10),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              initiallyExpanded: _isOwnerLoginExpanded,
              onExpansionChanged: (exp) => setState(() => _isOwnerLoginExpanded = exp),
              leading: const Icon(Icons.store_rounded, color: Colors.white60, size: 20),
              title: Text(
                'Store Owner Login (Email & Password)',
                style: GoogleFonts.inter(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                TextField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Owner Email',
                    hintStyle: GoogleFonts.inter(color: Colors.white24, fontSize: 12),
                    prefixIcon: const Icon(Icons.email_outlined, color: Colors.white38, size: 18),
                    filled: true,
                    fillColor: const Color(0xFF1E293B),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passwordController,
                  obscureText: !_showPassword,
                  style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Password',
                    hintStyle: GoogleFonts.inter(color: Colors.white24, fontSize: 12),
                    prefixIcon: const Icon(Icons.lock_outline_rounded, color: Colors.white38, size: 18),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _showPassword ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                        color: Colors.white38,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                    ),
                    filled: true,
                    fillColor: const Color(0xFF1E293B),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                  ),
                  onSubmitted: (_) => _signInWithEmailPassword(),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isActionLoading ? null : _signInWithEmailPassword,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(
                      _isActionLoading ? 'Signing in...' : 'Sign In as Owner',
                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
