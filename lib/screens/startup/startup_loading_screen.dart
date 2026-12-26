import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/notification_service.dart';
import '../../providers/preference_provider.dart';
import '../../providers/employee_provider.dart';
import '../../firebase_options.dart';
import '../../config/theme.dart';
import '../../services/backup_service.dart';
import 'package:intl/intl.dart';
import '../../services/update_service.dart';
import 'update_required_screen.dart';
import '../../services/subscription_service.dart';
import '../../services/remote_config_service.dart';
import '../../services/startup_logger.dart';
import '../subscription/subscription_paywall_screen.dart';
import '../../services/pdf_service.dart';
class StartupLoadingScreen extends ConsumerStatefulWidget {
  final VoidCallback onInitializationComplete;

  const StartupLoadingScreen({
    super.key,
    required this.onInitializationComplete,
  });

  @override
  ConsumerState<StartupLoadingScreen> createState() => _StartupLoadingScreenState();
}

class _StartupLoadingScreenState extends ConsumerState<StartupLoadingScreen> with SingleTickerProviderStateMixin {
  double _progress = 0.0;
  String _statusMessage = 'Waking up engine...';
  String? _errorMessage;
  bool _showErrorDetails = false;
  late AnimationController _pulseController;
  
  bool _updateRequired = false;
  String _updateUrl = '';
  String _latestVersion = '';
  
  bool _subscriptionRequired = false;
  bool _isFinished = false;

  void _logStartupMilestone(String milestone) {
    StartupLogger.log(milestone);
  }

  void _completeStartup([String reason = 'normal']) {
    if (_isFinished) return;
    _isFinished = true;
    StartupLogger.log('Startup completed ($reason) -> Invoking widget.onInitializationComplete()');
    debugPrint('🚀 QuickBill Startup Complete ($reason)');
    widget.onInitializationComplete();
  }

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    
    // Hard watchdog: Under NO circumstances should the app be stuck on splash screen for > 3 seconds
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && !_isFinished && !_updateRequired && !_subscriptionRequired) {
        _completeStartup('Watchdog 3s timer expired');
      }
    });

    // Start the asynchronous initialization process
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runInitialization();
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _runInitialization() async {
    // ─── Fast-path for Desktop POS (Windows / Linux / macOS) ─────────────────
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      _logStartupMilestone('Desktop fast-path initiated');
      if (!mounted) return;
      setState(() {
        _progress = 0.20;
        _statusMessage = 'Starting QuickBill POS Engine...';
      });

      // Quick local settings & preferences initialization
      try {
        await ref.read(settingsProvider.notifier).init().timeout(
          const Duration(milliseconds: 600),
          onTimeout: () => null,
        );
        _logStartupMilestone('Local settings and preferences initialized');
      } catch (e) {
        _logStartupMilestone('Desktop settings notice: $e');
        debugPrint('Desktop settings notice: $e');
      }

      if (!mounted) return;
      setState(() {
        _progress = 0.60;
        _statusMessage = 'Preparing printing & receipt engine...';
      });

      try {
        await PdfService.instance.preWarmFonts().timeout(
          const Duration(milliseconds: 600),
          onTimeout: () => null,
        );
        _logStartupMilestone('Receipt and printing fonts pre-warmed');
      } catch (e) {
        _logStartupMilestone('Desktop fonts notice: $e');
        debugPrint('Desktop fonts notice: $e');
      }

      // QuickBill Desktop is 100% offline-first and runs purely on local SQLite.
      // We explicitly bypass calling native Firebase.initializeApp() on Windows desktop
      // because the precompiled Firebase C++ SDK (BoringSSL/Abseil) contains AVX2 instructions
      // which trigger STATUS_ILLEGAL_INSTRUCTION (0xC000001D) crashes on Intel Core i5-2400 (Sandy Bridge).
      // On macOS desktop, native Firebase CocoaPods does not have this crash and can be safely initialized
      // in the background without blocking the desktop fast-path.
      if (Platform.isMacOS) {
        unawaited(() async {
          try {
            if (Firebase.apps.isEmpty) {
              await Firebase.initializeApp(
                options: DefaultFirebaseOptions.currentPlatform,
              );
              _logStartupMilestone('macOS Firebase background initialization complete');
            }
          } catch (e) {
            _logStartupMilestone('macOS Firebase background initialization notice: $e');
            debugPrint('macOS Firebase background initialization notice: $e');
          }
        }());
      }

      if (!mounted) return;
      setState(() {
        _progress = 1.0;
        _statusMessage = 'System Ready';
      });
      StartupLogger.log('Desktop fast-path: Progress reached 100% (System Ready)');

      await Future.delayed(const Duration(milliseconds: 200));
      if (mounted) {
        StartupLogger.log('Desktop fast-path: Calling _completeStartup("Desktop fast-path")');
        _completeStartup('Desktop fast-path');
      }
      return;
    }

    // ─── Mobile / Default Initialization Path ──────────────────────────────
    setState(() {
      _progress = 0.0;
      _statusMessage = 'Connecting to Google Cloud Services...';
      _errorMessage = null;
    });

    try {
      // 1. Initialize Firebase
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        ).timeout(const Duration(seconds: 2), onTimeout: () => Firebase.app());
      } catch (e) {
        debugPrint('⚠️ Firebase.initializeApp notice: $e');
      }

      // Activate Firebase App Check (mobile platforms only).
      if (!kIsWeb && !Platform.isWindows && !Platform.isLinux) {
        try {
          await FirebaseAppCheck.instance.activate(
            androidProvider: kDebugMode
                ? AndroidProvider.debug
                : AndroidProvider.playIntegrity,
            appleProvider: kDebugMode
                ? AppleProvider.debug
                : AppleProvider.appAttest,
          );
        } catch (e) {
          debugPrint('AppCheck desktop notice: $e');
        }
      }
      
      // Initialize Remote Config for dynamic cloud keys and flags (mobile/macOS only)
      if (!kIsWeb && !Platform.isWindows && !Platform.isLinux) {
        try {
          await RemoteConfigService.instance.initialize().timeout(
            const Duration(seconds: 2),
            onTimeout: () => null,
          );
        } catch (e) {
          debugPrint('RemoteConfig notice: $e');
        }
      }
      
      // Initialize Crashlytics for crash and ANR tracking (mobile/macOS only)
      if (!kIsWeb && !Platform.isWindows && !Platform.isLinux) {
        try {
          FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
          PlatformDispatcher.instance.onError = (error, stack) {
            FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
            return true;
          };
        } catch (e) {
          debugPrint('Crashlytics notice: $e');
        }
      }

      if (!mounted) return;
      setState(() {
        _progress = 0.05;
        _statusMessage = 'Checking for updates...';
      });

      // Check for forced app updates
      try {
        await UpdateService.instance.checkUpdateRequired().timeout(
          const Duration(seconds: 2),
          onTimeout: () => null,
        );
      } on UpdateRequiredException {
        rethrow;
      } catch (e) {
        debugPrint('Update check notice: $e');
      }
      
      // Auto-login workaround for Android Emulator Keystore bug
      try {
        if (FirebaseAuth.instance.currentUser == null) {
          final prefs = await SharedPreferences.getInstance();
          final devEmail = prefs.getString('dev_email_cache');
          final devPass = prefs.getString('dev_password_cache');
          if (devEmail != null && devPass != null) {
            try {
              await FirebaseAuth.instance.signInWithEmailAndPassword(
                email: devEmail,
                password: devPass,
              ).timeout(const Duration(seconds: 2));
              debugPrint('🛡️ Dev Auto-login succeeded');
            } catch (e) {
              debugPrint('🛡️ Dev Auto-login failed: $e');
            }
          }
        }
      } catch (e) {
        debugPrint('FirebaseAuth check notice: $e');
      }
      
      if (!mounted) return;
      setState(() {
        _progress = 0.15;
        _statusMessage = 'Establishing notification dispatcher...';
      });

      // 2. Initialize Notifications (mobile/macOS only)
      if (!Platform.isWindows && !Platform.isLinux) {
        try {
          await NotificationService.instance.init().timeout(
            const Duration(seconds: 2),
            onTimeout: () => null,
          );
        } catch (e) {
          debugPrint('NotificationService notice: $e');
        }
      }

      if (!mounted) return;
      setState(() {
        _progress = 0.50;
        _statusMessage = 'Warming up services...';
      });

      // 3. Pre-load PDF fonts
      await PdfService.instance.preWarmFonts().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );

      if (!mounted) return;
      setState(() {
        _progress = 0.60;
        _statusMessage = 'Synchronizing user settings...';
      });

      // 4. Initialize Local Preferences/Settings
      await ref.read(settingsProvider.notifier).init().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );

      if (!mounted) return;
      setState(() {
        _progress = 0.70;
        _statusMessage = 'Validating POS terminal profile...';
      });

      // 5. Initialize Staff device configurations
      await ref.read(isStaffDeviceProvider.notifier).init().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );

      if (!mounted) return;
      setState(() {
        _progress = 0.85;
        _statusMessage = 'Verifying active subscription...';
      });

      // 6. Verify Subscription Status (Only if logged in)
      if (FirebaseAuth.instance.currentUser != null) {
        await SubscriptionService.instance.checkSubscriptionAccess().timeout(
          const Duration(seconds: 2),
          onTimeout: () => null,
        );
      }

      if (!mounted) return;
      setState(() {
        _progress = 1.0;
        _statusMessage = 'System Ready';
      });

      // Brief delay to show 100% progress state
      await Future.delayed(const Duration(milliseconds: 300));
      
      if (mounted) {
        _completeStartup('Normal completion');
      }
    } on UpdateRequiredException catch (e) {
      if (mounted) {
        setState(() {
          _updateRequired = true;
          _updateUrl = e.updateUrl;
          _latestVersion = e.latestVersion;
        });
      }
    } on SubscriptionExpiredException catch (e) {
      if (mounted) {
        setState(() {
          _subscriptionRequired = true;
        });
      }
    } catch (e) {
      debugPrint('QuickBill Startup Exception (falling back offline): $e');
      if (mounted) {
        _completeStartup('Exception fallback');
      }
    }
  }

  Future<dynamic> _showRestoreOptionsDialog(List<Map<String, dynamic>> backups) async {
    final result = await showDialog<dynamic>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
        final subTextColor = isDark ? Colors.white60 : const Color(0xFF475569);
        final cardColor = isDark ? const Color(0xFF151D30) : Colors.white;
        final borderColor = isDark ? const Color(0xFF263554) : const Color(0xFFE2E8F0);

        return AlertDialog(
          backgroundColor: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: borderColor),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.settings_backup_restore_rounded,
                  color: AppTheme.primaryGreen,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Restore Business Data?',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.bold,
                    color: textColor,
                    fontSize: 18,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'We detected a fresh installation. You can restore your data from a cloud backup, sync live data, or start fresh.',
                  style: GoogleFonts.plusJakartaSans(
                    color: subTextColor,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                if (backups.isNotEmpty) ...[
                  Text(
                    'Available Cloud Backups (Select to Download):',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.bold,
                      color: textColor,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 180),
                      decoration: BoxDecoration(
                        border: Border.all(color: borderColor),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: backups.length,
                        itemBuilder: (context, index) {
                          final backup = backups[index];
                          final date = backup['created'] as DateTime;
                          final dateStr = DateFormat('dd MMM yyyy, HH:mm').format(date);
                          final sizeStr = BackupService.instance.formatSize(backup['size'] as int);

                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            leading: const Icon(Icons.cloud_download_rounded, color: AppTheme.primaryBlue),
                            title: Text(
                              dateStr,
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.bold,
                                color: textColor,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              'Size: $sizeStr',
                              style: GoogleFonts.plusJakartaSans(
                                color: subTextColor,
                                fontSize: 11,
                              ),
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                            onTap: () => Navigator.pop(context, backup),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.08),
                      border: Border.all(color: Colors.amber.withOpacity(0.2)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'No cloud backups found for your account.',
                            style: GoogleFonts.plusJakartaSans(
                              color: isDark ? Colors.amber[200] : Colors.amber[800],
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                Text(
                  'Alternatives:',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.bold,
                    color: textColor,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsOverflowButtonSpacing: 8,
          actions: [
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () => Navigator.pop(context, 'sync'),
              icon: const Icon(Icons.cloud_download_rounded, size: 18),
              label: const Text('Sync Latest Data'),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
                side: BorderSide(color: subTextColor.withOpacity(0.3)),
                foregroundColor: textColor,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () => Navigator.pop(context, 'fresh'),
              child: const Text('Start Fresh (Empty DB)'),
            ),
          ],
        );
      },
    );
    return result ?? 'fresh';
  }

  @override
  Widget build(BuildContext context) {
    if (_updateRequired) {
      return UpdateRequiredScreen(
        updateUrl: _updateUrl,
        latestVersion: _latestVersion,
      );
    }
    
    if (_subscriptionRequired) {
      return const SubscriptionPaywallScreen(isDismissible: false);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    // Cyber-dark styling palette matching Concept C logo background
    final bgColor = isDark ? const Color(0xFF0A1121) : const Color(0xFFF1F5F9);
    final cardColor = isDark ? const Color(0xFF151D30) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextColor = isDark ? Colors.white60 : const Color(0xFF475569);
    final borderColor = isDark ? const Color(0xFF263554) : const Color(0xFFE2E8F0);

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          // Subtle gradient mesh in the background (static on desktop to protect low-VRAM GPUs)
          Positioned.fill(
            child: Platform.isWindows
                ? Container(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.3),
                        radius: 1.2,
                        colors: [
                          AppTheme.primaryGreen.withOpacity(isDark ? 0.08 : 0.04),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  )
                : AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      return Container(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, -0.3),
                            radius: 1.2 + (_pulseController.value * 0.1),
                            colors: [
                              AppTheme.primaryGreen.withOpacity(isDark ? 0.08 : 0.04),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 300),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
                    decoration: BoxDecoration(
                      color: cardColor.withValues(alpha: isDark ? 0.94 : 0.96),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: borderColor),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.08),
                          blurRadius: 40,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // App logo icon (static on desktop to avoid continuous GPU shader buffer churn)
                      Platform.isWindows
                          ? Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.35),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(24),
                                child: Image.asset(
                                  'assets/images/logo.png',
                                  width: 96,
                                  height: 96,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            )
                          : AnimatedBuilder(
                              animation: _pulseController,
                              builder: (context, child) {
                                return Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(24),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF0EA5E9).withOpacity(0.22 * _pulseController.value),
                                        blurRadius: 28,
                                        spreadRadius: 2,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(24),
                                    child: Image.asset(
                                      'assets/images/logo.png',
                                      width: 96,
                                      height: 96,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                );
                              },
                            ),
                      const SizedBox(height: 28),
                      // App Name
                      Text(
                        'QuickBill POS',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: textColor,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Intelligent Retail Suite',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: subTextColor,
                        ),
                      ),
                      
                      const SizedBox(height: 40),

                      if (_errorMessage == null) ...[
                        // Dynamic progress text
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: Text(
                            _statusMessage,
                            key: ValueKey(_statusMessage),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: textColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        // Premium smooth progress bar (bounded safely to card width)
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final clamped = _progress.clamp(0.0, 1.0);
                            return Stack(
                              children: [
                                Container(
                                  height: 7,
                                  width: constraints.maxWidth,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 320),
                                  curve: Curves.easeOutCubic,
                                  height: 7,
                                  width: constraints.maxWidth * clamped,
                                  decoration: BoxDecoration(
                                    gradient: AppTheme.primaryGradient,
                                    borderRadius: BorderRadius.circular(4),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.primaryGreen.withValues(alpha: 0.35),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        // Percentage ticker & live step pills
                        Text(
                          '${(_progress.clamp(0.0, 1.0) * 100).toInt()}%',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _buildStepPill('Database', _progress >= 0.25, isDark),
                            _buildStepPill('Settings', _progress >= 0.60, isDark),
                            _buildStepPill('POS Ready', _progress >= 0.95, isDark),
                          ],
                        ),
                      ] else ...[
                        // Error Panel
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppTheme.errorRed.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppTheme.errorRed.withOpacity(0.2)),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.error_outline_rounded, color: AppTheme.errorRed),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      'Startup failed to complete.',
                                      style: GoogleFonts.plusJakartaSans(
                                        color: AppTheme.errorRed,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'A service failed to respond. This is usually caused by missing Google services credentials or lack of connection during initial load.',
                                style: GoogleFonts.plusJakartaSans(
                                  color: subTextColor,
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        
                        const SizedBox(height: 20),
                        
                        // Technical details accordion
                        InkWell(
                          onTap: () {
                            setState(() {
                              _showErrorDetails = !_showErrorDetails;
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _showErrorDetails ? 'Hide details' : 'Show details',
                                  style: GoogleFonts.plusJakartaSans(
                                    color: subTextColor,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Icon(
                                  _showErrorDetails ? Icons.expand_less : Icons.expand_more,
                                  color: subTextColor,
                                  size: 16,
                                ),
                              ],
                            ),
                          ),
                        ),
                        
                        if (_showErrorDetails) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  fontFamily: 'Courier',
                                  fontSize: 12,
                                  color: AppTheme.errorRed,
                                ),
                              ),
                            ),
                          ),
                        ],
                        
                        const SizedBox(height: 28),
                        
                        // Action buttons
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: AppTheme.errorRed.withOpacity(0.5)),
                                  foregroundColor: AppTheme.errorRed,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                ),
                                onPressed: () {
                                  // Skip / Proceed offline override
                                  widget.onInitializationComplete();
                                },
                                icon: const Icon(Icons.arrow_forward),
                                label: const Text('Skip / Offline'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 14),
                                ),
                                onPressed: _runInitialization,
                                icon: const Icon(Icons.replay_rounded),
                                label: const Text('Retry Startup'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepPill(String label, bool done, bool isDark) {
    final activeColor = AppTheme.primaryGreen;
    final inactiveColor = isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: done
            ? activeColor.withValues(alpha: 0.14)
            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: done
              ? activeColor.withValues(alpha: 0.5)
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            size: 13,
            color: done ? activeColor : inactiveColor,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: done ? FontWeight.w700 : FontWeight.w500,
              color: done ? activeColor : inactiveColor,
            ),
          ),
        ],
      ),
    );
  }
}
