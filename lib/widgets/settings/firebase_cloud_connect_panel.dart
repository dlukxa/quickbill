import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart' show activeShopUidProvider;
import '../../providers/preference_provider.dart';
import '../../services/desktop_auth_service.dart';
import '../../services/desktop_cloud_sync_service.dart';
import '../../services/sync_service.dart';
import '../auth/phone_otp_dialog.dart';

/// Quick modal wrapper so the user can connect or sync Firebase right from the POS screen.
class FirebaseCloudConnectDialog {
  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return Dialog(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cloud_sync_rounded, color: AppTheme.primaryGreen, size: 26),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Firebase Cloud ගිණුම සහ දත්ත සම්බන්ධ කිරීම',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const FirebaseCloudConnectPanel(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Interactive panel for connecting an existing local PC shop database to a
/// signed-up Firebase account without losing any local SQLite data.
class FirebaseCloudConnectPanel extends ConsumerStatefulWidget {
  const FirebaseCloudConnectPanel({super.key});

  @override
  ConsumerState<FirebaseCloudConnectPanel> createState() =>
      _FirebaseCloudConnectPanelState();
}

class _FirebaseCloudConnectPanelState
    extends ConsumerState<FirebaseCloudConnectPanel> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _obscurePassword = true;
  bool _uploadLocalFirst = true;
  bool _showEmailFallback = false;
  bool _isBusy = false;
  bool _isWaitingForGoogleBrowser = false;
  String? _pendingGoogleUrl;
  double _progress = 0.0;
  String? _progressLabel;
  String? _resultBanner;
  bool _isErrorBanner = false;
  LocalShopDataSummary? _localSummary;

  @override
  void initState() {
    super.initState();
    final existingEmail = DesktopAuthService.instance.email;
    if (existingEmail != null && existingEmail.isNotEmpty) {
      _emailCtrl.text = existingEmail;
    }
    _refreshLocalSummary();
  }

  @override
  void dispose() {
    DesktopAuthService.instance.cancelPendingGoogleSignIn();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshLocalSummary() async {
    try {
      final summary = await DesktopCloudSyncService.instance.getLocalDataSummary();
      if (!mounted) return;
      setState(() {
        _localSummary = summary;
        // Default to keeping & uploading local data whenever the PC already has data
        _uploadLocalFirst = summary.hasExistingData;
      });
    } catch (_) {}
  }

  Future<void> _runPostLoginDataSync(TerminalCredentials creds) async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    ref.read(activeShopUidProvider.notifier).updateOverride(creds.shopUid);

    final syncSvc = ref.read(syncServiceProvider);
    DesktopSyncResult res;
    if (_uploadLocalFirst) {
      res = await syncSvc.uploadAllLocalToDesktopCloud(
        onProgress: (status, p) {
          if (!mounted) return;
          setState(() {
            _progressLabel = status;
            _progress = p.clamp(0.02, 1.0);
          });
        },
      );
    } else {
      syncSvc.startDesktopRestSync();
      res = (await syncSvc.runDesktopRestSync(
            forceFullPull: true,
            onProgress: (status, p) {
              if (!mounted) return;
              setState(() {
                _progressLabel = status;
                _progress = p.clamp(0.02, 1.0);
              });
            },
          )) ??
          DesktopSyncResult(
            uploadedCount: 0,
            downloadedCount: 0,
            completedAt: DateTime.now(),
          );
    }

    await _refreshLocalSummary();
    if (!mounted) return;
    setState(() {
      _isErrorBanner = false;
      _passwordCtrl.clear();
      _resultBanner = isSi
          ? 'සාර්ථකව සම්බන්ධ වුණා (${creds.email ?? "Google"})! Upload කළ දත්ත: ${res.uploadedCount} • Cloud එකෙන් ලබාගත් අමතර දත්ත: ${res.downloadedCount}'
          : 'Connected (${creds.email ?? "Google"})! Uploaded ${res.uploadedCount} • Downloaded ${res.downloadedCount}.';
    });
  }

  Future<void> _handlePhoneOtpLoginAndSync() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final creds = await PhoneOtpDialog.showLogin(context, isSi: isSi);
    if (creds == null || !mounted) return;
    setState(() {
      _isBusy = true;
      _isErrorBanner = false;
      _resultBanner = null;
      _progress = 0.08;
      _progressLabel = isSi
          ? 'දුරකථන අංකය තහවුරු වුණා! දත්ත සම්බන්ධ කරමින්...'
          : 'Phone verified! Syncing shop data...';
    });
    try {
      await _runPostLoginDataSync(creds);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
        });
      }
    }
  }

  Future<void> _handleGoogleLoginAndSync() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    setState(() {
      _isBusy = true;
      _isWaitingForGoogleBrowser = true;
      _pendingGoogleUrl = null;
      _isErrorBanner = false;
      _resultBanner = null;
      _progress = 0.04;
      _progressLabel = isSi
          ? 'Browser එකේ විවෘත වුණු පිටුවෙන් ඔබේ Google ගිණුම තෝරන්න...'
          : 'Please choose your Google account in the browser window...';
    });

    try {
      final creds = await DesktopAuthService.instance.signInWithGoogleBrowser(
        onBrowserUrlReady: (url) {
          if (!mounted) return;
          setState(() => _pendingGoogleUrl = url);
        },
      );
      if (!mounted) return;
      setState(() {
        _isWaitingForGoogleBrowser = false;
        _pendingGoogleUrl = null;
        _progress = 0.08;
        _progressLabel = isSi
            ? 'Google ගිණුම තහවුරු වුණා! දත්ත සම්බන්ධ කරමින්...'
            : 'Google account verified! Syncing shop data...';
      });
      await _runPostLoginDataSync(creds);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _isWaitingForGoogleBrowser = false;
          _pendingGoogleUrl = null;
          _progressLabel = null;
        });
      }
    }
  }

  Future<void> _handleLoginAndSync() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _isErrorBanner = true;
        _resultBanner = isSi
            ? 'කරුණාකර ඔබ Sign Up වුණු Email ලිපිනය සහ Password එක ඇතුළත් කරන්න.'
            : 'Please enter your signed-up Email and Password.';
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _isErrorBanner = false;
      _resultBanner = null;
      _progress = 0.02;
      _progressLabel = isSi
          ? 'Firebase ගිණුමට Login වෙමින් පවතී...'
          : 'Signing in to Firebase...';
    });

    try {
      final creds = await DesktopAuthService.instance.signInWithEmailPassword(
        email: email,
        password: password,
      );
      await _runPostLoginDataSync(creds);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
        });
      }
    }
  }

  Future<void> _handleTwoWaySync({bool forceFullPull = false}) async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    setState(() {
      _isBusy = true;
      _isErrorBanner = false;
      _resultBanner = null;
      _progress = 0.05;
      _progressLabel = isSi ? 'Cloud Sync ආරම්භ කරමින්...' : 'Starting Cloud Sync...';
    });

    try {
      final res = await ref.read(syncServiceProvider).runDesktopRestSync(
        forceFullPull: forceFullPull,
        onProgress: (status, p) {
          if (!mounted) return;
          setState(() {
            _progressLabel = status;
            _progress = p.clamp(0.05, 1.0);
          });
        },
      );
      await _refreshLocalSummary();
      if (!mounted) return;
      setState(() {
        _isErrorBanner = false;
        _resultBanner = isSi
            ? 'Sync සම්පූර්ණයි! Upload: ${res?.uploadedCount ?? 0} • Download: ${res?.downloadedCount ?? 0}'
            : 'Sync complete! Uploaded: ${res?.uploadedCount ?? 0} • Downloaded: ${res?.downloadedCount ?? 0}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
        });
      }
    }
  }

  Future<void> _handleUploadAllLocal() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    setState(() {
      _isBusy = true;
      _isErrorBanner = false;
      _resultBanner = null;
      _progress = 0.03;
      _progressLabel = isSi
          ? 'මේ PC එකේ සියලු දත්ත Cloud එකට Upload කරමින්...'
          : 'Uploading all local PC data to Cloud...';
    });

    try {
      final res = await ref.read(syncServiceProvider).uploadAllLocalToDesktopCloud(
        onProgress: (status, p) {
          if (!mounted) return;
          setState(() {
            _progressLabel = status;
            _progress = p.clamp(0.03, 1.0);
          });
        },
      );
      await _refreshLocalSummary();
      if (!mounted) return;
      setState(() {
        _isErrorBanner = false;
        _resultBanner = isSi
            ? 'PC එකේ සියලු දත්ත සාර්ථකව Firebase ගිණුමට Upload වුණා! (වාර්තා ${res.uploadedCount} ක් Upload විය, අමතර ${res.downloadedCount} ක් Cloud එකෙන් එකතු විය)'
            : 'Uploaded ${res.uploadedCount} local records and merged ${res.downloadedCount} cloud records!';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _progressLabel = null;
        });
      }
    }
  }

  Future<void> _handlePasswordReset() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final email = _emailCtrl.text.trim();
    if (email.isEmpty) {
      setState(() {
        _isErrorBanner = true;
        _resultBanner = isSi
            ? 'Password Reset ලින්ක් එක යැවීමට පළමුව ඔබේ Email ලිපිනය උඩ කොටුවේ ටයිප් කරන්න.'
            : 'Enter your email address above first to receive a password reset link.';
      });
      return;
    }
    try {
      await DesktopAuthService.instance.sendPasswordResetEmail(email);
      if (!mounted) return;
      setState(() {
        _isErrorBanner = false;
        _resultBanner = isSi
            ? '$email වෙත Password Reset ලින්ක් එකක් යැව්වා. ඔබේ Email Inbox පරීක්ෂා කරන්න.'
            : 'Password reset email sent to $email.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _resultBanner = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _handleCloudDisconnectOnly() async {
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isSi ? 'Cloud ගිණුමෙන් පමණක් ඉවත් වන්නද?' : 'Disconnect Cloud Account?'),
        content: Text(
          isSi
              ? 'මෙම පරිගණකයේ දැනට තියෙන භාණ්ඩ, තොග හෝ බිල්පත් කිසිවක් මැකෙන්නේ නැත. Firebase Cloud සම්බන්ධතාවය පමණක් විසන්ධි වන අතර ඔබට වෙනත් Email එකකින් නැවත Login විය හැක.'
              : 'None of your local products, stock, or bills on this PC will be deleted. Only the Firebase Cloud session will be signed out so you can sign in to another account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isSi ? 'Cloud Logout (දත්ත තියාගෙන)' : 'Sign Out of Cloud',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      ref.read(syncServiceProvider).stopSync();
      await DesktopAuthService.instance.signOut();
      if (!mounted) return;
      setState(() {
        _isErrorBanner = false;
        _resultBanner = isSi
            ? 'Cloud ගිණුමෙන් ඉවත් වුණා. ඔබේ PC එකේ සියලුම දත්ත එලෙසම ආරක්ෂිතව ඇත.'
            : 'Signed out of Cloud. All local PC data remains intact.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final lastSync = ref.watch(lastSyncTimeProvider);

    return ValueListenableBuilder<TerminalAuthState>(
      valueListenable: DesktopAuthService.instance.authStateNotifier,
      builder: (context, authState, _) {
        final auth = DesktopAuthService.instance;
        final isConnected = auth.isConnected;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Local SQLite Data Safety Summary Strip
            if (_localSummary != null) _buildLocalDataSafetyBox(isDark, isSi, _localSummary!),
            const SizedBox(height: 16),

            // 2. Connection Status & Login OR Connected Controls
            if (!isConnected)
              _buildLoginConnectForm(isDark, isSi)
            else
              _buildConnectedDashboard(isDark, isSi, auth, lastSync),

            // 3. Live Progress Bar
            if (_isBusy) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _progressLabel ?? 'Syncing...',
                            style: GoogleFonts.notoSansSinhala(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${(_progress * 100).round()}%',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 7,
                        backgroundColor: isDark ? Colors.white12 : Colors.black12,
                        valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primaryGreen),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 4. Result / Error Banner
            if (_resultBanner != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: (_isErrorBanner ? Colors.red : AppTheme.primaryGreen)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (_isErrorBanner ? Colors.red : AppTheme.primaryGreen)
                        .withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _isErrorBanner
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_rounded,
                      color: _isErrorBanner ? Colors.redAccent : AppTheme.primaryGreen,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _resultBanner!,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _isErrorBanner
                              ? Colors.redAccent
                              : (isDark ? Colors.greenAccent : Colors.green.shade800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildLocalDataSafetyBox(
    bool isDark,
    bool isSi,
    LocalShopDataSummary s,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_rounded, color: AppTheme.primaryGreen, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isSi
                      ? 'මේ පරිගණකයේ දැනට තැන්පත්ව ඇති ඔබේ දත්ත (100% ආරක්ෂිතයි — මැකෙන්නේ නැත):'
                      : 'Local data currently stored on this PC (100% safe — will not be wiped):',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _statChip(
                icon: Icons.inventory_2_rounded,
                label: isSi ? 'භාණ්ඩ: ${s.productsCount}' : 'Products: ${s.productsCount}',
                isDark: isDark,
              ),
              _statChip(
                icon: Icons.receipt_long_rounded,
                label: isSi ? 'බිල්පත්: ${s.salesCount}' : 'Bills: ${s.salesCount}',
                isDark: isDark,
              ),
              _statChip(
                icon: Icons.people_alt_rounded,
                label: isSi
                    ? 'පාරිභෝගිකයින්: ${s.customersCount}'
                    : 'Customers: ${s.customersCount}',
                isDark: isDark,
              ),
              if (s.pendingQueueCount > 0)
                _statChip(
                  icon: Icons.cloud_upload_rounded,
                  label: isSi
                      ? 'Sync වීමට ඇති නව වෙනස්කම්: ${s.pendingQueueCount}'
                      : 'Unsynced changes: ${s.pendingQueueCount}',
                  isDark: isDark,
                  highlight: Colors.orange,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statChip({
    required IconData icon,
    required String label,
    required bool isDark,
    Color? highlight,
  }) {
    final c = highlight ?? AppTheme.primaryGreen;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withValues(alpha: 0.30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: c),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.notoSansSinhala(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginConnectForm(bool isDark, bool isSi) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: isDark ? 0.08 : 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.cloud_off_rounded, color: Colors.orange, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSi
                          ? 'Firebase Cloud ගිණුමට තවම Login වී නැත'
                          : 'Not Signed In to Firebase Cloud Yet',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.orange.shade300 : Colors.orange.shade900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isSi
                          ? 'ඔබ කලින් QuickBill Sign Up වුණු Google ගිණුමෙන් Login වී මේ PC එකේ තියෙන Data ඔක්කොම ඒ ගිණුමට Connect කරන්න.'
                          : 'Sign in with your Google account to link and sync all data on this PC.',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 12.5,
                        color: isDark ? Colors.white70 : const Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Text(
            isSi ? '1. Connect වීමේදී දත්ත සම්බන්ධ කළ යුතු ආකාරය තෝරන්න:' : '1. Choose how to sync data on login:',
            style: GoogleFonts.notoSansSinhala(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),

          _syncModeOption(
            selected: _uploadLocalFirst,
            isDark: isDark,
            title: isSi
                ? 'මේ PC එකේ දැනට තියෙන Data ඔක්කොම තියාගෙන Google/Firebase ගිණුමට Upload කර Connect කරන්න (Recommended)'
                : 'Keep all data on this PC & upload it to my Google/Firebase account (Recommended)',
            subtitle: isSi
                ? 'දැනට මේ PC එකේ ඇති භාණ්ඩ, තොග සහ බිල්පත් කිසිවක් වෙනස් නොවේ — ඒ සියල්ල ඔබේ ගිණුමට Upload වී Cloud එකේ වැඩිපුර ඇති දත්තත් එකතු වේ.'
                : 'Preserves 100% of this PC’s products, stock, and bills, uploads them to your Firebase account, and merges any extra cloud records.',
            onTap: _isBusy ? null : () => setState(() => _uploadLocalFirst = true),
          ),
          const SizedBox(height: 8),
          _syncModeOption(
            selected: !_uploadLocalFirst,
            isDark: isDark,
            title: isSi
                ? 'ගිණුමේ දැනට Cloud එකේ තියෙන Data මේ PC එකට ලබාගන්න (Cloud → PC)'
                : 'Download existing Cloud data from my account into this PC',
            subtitle: isSi
                ? 'වෙනත් ෆෝන් එකක හෝ පරිගණකයක දැනටමත් Cloud එකේ ඇති නවතම දත්ත මේ පරිගණකයට ලබාගැනීමට.'
                : 'Best for a fresh PC connecting to an already-populated Cloud shop.',
            onTap: _isBusy ? null : () => setState(() => _uploadLocalFirst = false),
          ),

          const SizedBox(height: 16),

          // Primary Sign in with Phone SMS OTP button
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _isBusy ? null : _handlePhoneOtpLoginAndSync,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.black87,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.sms_outlined, size: 20, color: Colors.black87),
              label: Text(
                isSi
                    ? 'Phone SMS OTP එකෙන් Login වී Data Connect කරන්න'
                    : 'Continue with Phone (SMS OTP) & Connect Data',
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 14.2,
                  fontWeight: FontWeight.w800,
                  color: Colors.black87,
                ),
              ),
            ),
          ),

          const SizedBox(height: 10),

          // Secondary Sign in with Google button (existing Google/Email shops)
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: _isBusy ? null : _handleGoogleLoginAndSync,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0F172A),
                elevation: 2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFF1F5F9),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Text(
                      'G',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: const Color(0xFF4285F4),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      isSi
                          ? 'Google ගිණුමෙන් Login වී Data Connect කරන්න'
                          : 'Continue with Google & Connect Data',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (_isWaitingForGoogleBrowser) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_pendingGoogleUrl != null)
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _pendingGoogleUrl!));
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isSi
                                ? 'Google Login Link එක Copy වුණා — Browser එකක Paste කර විවෘත කළ හැක.'
                                : 'Copied Google login URL to clipboard.',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: Text(
                      isSi ? 'Browser විවෘත නොවුණාද? Link එක Copy කරන්න' : 'Copy Login Link',
                      style: GoogleFonts.notoSansSinhala(fontSize: 12),
                    ),
                  ),
                TextButton.icon(
                  onPressed: () => DesktopAuthService.instance.cancelPendingGoogleSignIn(),
                  icon: const Icon(Icons.close_rounded, size: 16, color: Colors.redAccent),
                  label: Text(
                    isSi ? 'අවලංගු කරන්න (Cancel)' : 'Cancel',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.redAccent,
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 10),
          Center(
            child: TextButton.icon(
              onPressed: _isBusy
                  ? null
                  : () => setState(() => _showEmailFallback = !_showEmailFallback),
              icon: Icon(
                _showEmailFallback
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 18,
              ),
              label: Text(
                isSi
                    ? 'වෙනත් ක්‍රමයක්: Email සහ Password මගින් Login වන්න'
                    : 'Or sign in with Email & Password',
                style: GoogleFonts.notoSansSinhala(fontSize: 12.5),
              ),
            ),
          ),

          if (_showEmailFallback) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _emailCtrl,
                    enabled: !_isBusy,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: isSi ? 'Sign Up වුණු Email ලිපිනය' : 'Account Email',
                      hintText: 'shopowner@gmail.com',
                      prefixIcon: const Icon(Icons.email_outlined, size: 19),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _passwordCtrl,
                    enabled: !_isBusy,
                    obscureText: _obscurePassword,
                    onSubmitted: (_) => _isBusy ? null : _handleLoginAndSync(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                        ),
                      ),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF0F172A) : Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _isBusy ? null : _handlePasswordReset,
                  child: Text(
                    isSi ? 'Password අමතකද?' : 'Forgot Password?',
                    style: GoogleFonts.notoSansSinhala(fontSize: 12),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _isBusy ? null : _handleLoginAndSync,
                  icon: const Icon(Icons.login_rounded, color: Colors.white, size: 18),
                  label: Text(
                    isSi ? 'Email මගින් Login වන්න' : 'Sign In with Email',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _syncModeOption({
    required bool selected,
    required bool isDark,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryGreen.withValues(alpha: isDark ? 0.16 : 0.10)
              : (isDark ? const Color(0xFF0F172A) : Colors.white),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? AppTheme.primaryGreen
                : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: selected ? AppTheme.primaryGreen : Colors.grey,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 11.5,
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectedDashboard(
    bool isDark,
    bool isSi,
    DesktopAuthService auth,
    DateTime? lastSync,
  ) {
    final emailLabel = auth.email ??
        (auth.authMode == 'terminal' ? 'QR Paired POS Terminal' : 'Firebase Account');
    final uid = auth.shopUid ?? '-';
    final shortUid = uid.length > 14 ? '${uid.substring(0, 8)}...${uid.substring(uid.length - 4)}' : uid;
    final lastSyncText = lastSync != null
        ? DateFormat('yyyy-MM-dd hh:mm a').format(lastSync)
        : (isSi ? 'තවම Sync කර නැත' : 'Not synced yet this session');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.primaryGreen.withValues(alpha: isDark ? 0.10 : 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.cloud_done_rounded, color: AppTheme.primaryGreen, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSi
                          ? 'Firebase Cloud ගිණුම සාර්ථකව සම්බන්ධයි (Auto Sync සක්‍රීයයි)'
                          : 'Connected to Firebase Cloud (2-Way Sync Active)',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.greenAccent : Colors.green.shade900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$emailLabel  •  Shop ID: $shortUid  •  ${isSi ? "අවසන් Sync" : "Last Sync"}: $lastSyncText',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: _isBusy ? null : () => _handleTwoWaySync(),
                icon: const Icon(Icons.sync_rounded, color: Colors.white, size: 18),
                label: Text(
                  isSi ? 'දැන් Sync කරන්න (2-Way Sync)' : 'Sync Now (2-Way)',
                  style: GoogleFonts.notoSansSinhala(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _isBusy ? null : _handleUploadAllLocal,
                icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                label: Text(
                  isSi
                      ? 'PC එකේ Data ඔක්කොම Cloud එකට Upload කරන්න'
                      : 'Upload All Local PC Data to Cloud',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w600),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _isBusy ? null : () => _handleTwoWaySync(forceFullPull: true),
                icon: const Icon(Icons.cloud_download_rounded, size: 18),
                label: Text(
                  isSi ? 'Cloud එකෙන් සම්පූර්ණ Data ගන්න' : 'Full Pull from Cloud',
                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w600),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _isBusy ? null : _handleCloudDisconnectOnly,
                icon: const Icon(Icons.logout_rounded, size: 17, color: Colors.orange),
                label: Text(
                  isSi ? 'වෙනත් Cloud ගිණුමකට මාරු වන්න' : 'Switch Cloud Account',
                  style: GoogleFonts.notoSansSinhala(
                    fontWeight: FontWeight.w600,
                    color: Colors.orange,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
