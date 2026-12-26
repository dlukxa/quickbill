import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/desktop_license_service.dart';

/// Compact warning banner shown at the top of the desktop POS workspace when:
/// - A new offline PC still needs one-time online activation (within 3-day grace)
/// - The 30-day free trial has 7 or fewer days remaining
/// - A paid license is expiring soon (<= 5 days)
/// - The 14-day offline grace period is nearly exceeded
class DesktopLicenseBanner extends StatefulWidget {
  final DesktopLicenseState licenseState;
  final Future<DesktopLicenseState?> Function()? onVerifyPressed;
  final Future<DesktopLicenseState?> Function()? onGoogleSignInPressed;
  final bool isSi;

  const DesktopLicenseBanner({
    super.key,
    required this.licenseState,
    this.onVerifyPressed,
    this.onGoogleSignInPressed,
    this.isSi = true,
  });

  static bool shouldShow(DesktopLicenseState? state) {
    if (state == null || state.isLocked) return false;
    if (state.status == DesktopLicenseStatus.expiringSoon ||
        state.status == DesktopLicenseStatus.graceWarning) {
      return true;
    }
    if (state.status == DesktopLicenseStatus.trial && state.daysRemaining <= 7) {
      return true;
    }
    return false;
  }

  @override
  State<DesktopLicenseBanner> createState() => _DesktopLicenseBannerState();
}

class _DesktopLicenseBannerState extends State<DesktopLicenseBanner> {
  bool _isVerifying = false;

  Future<void> _handleAction(Future<DesktopLicenseState?> Function()? cb) async {
    if (cb == null || _isVerifying) return;
    setState(() => _isVerifying = true);
    try {
      final updated = await cb();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;

      final isSi = widget.isSi;
      final err = DesktopLicenseService.instance.lastRemoteError;
      final detail = DesktopLicenseService.instance.lastRemoteErrorDetail;

      if (updated != null && updated.isActivatedOnline && !updated.isLocked && err == null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? '✅ Online සක්‍රිය කිරීම සාර්ථකයි! (දින ${updated.daysRemaining}ක් ඉතිරියි)'
                  : '✅ Online verification succeeded! (${updated.daysRemaining} days left)',
            ),
            backgroundColor: const Color(0xFF059669),
            duration: const Duration(seconds: 3),
          ),
        );
      } else if (err == 'google-signin-failed') {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? '⚠️ Google Login අසාර්ථකයි: ${detail ?? "නැවත උත්සාහ කරන්න."}'
                  : '⚠️ Google sign-in failed: ${detail ?? "Please try again."}',
            ),
            backgroundColor: Colors.redAccent.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      } else if (err == 'permission-denied') {
        final suffix = detail != null ? ' [$detail]' : '';
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? '⚠️ Server permission දෝෂයක් (HTTP 403)$suffix — Firebase firestore.rules publish කරන්න.'
                  : '⚠️ Server permission denied (HTTP 403)$suffix — publish firestore.rules in Firebase.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 6),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              isSi
                  ? '⚠️ Online සම්බන්ධ විය නොහැක. Wi-Fi / Hotspot පරීක්ෂා කර නැවත උත්සාහ කරන්න.'
                  : '⚠️ Could not reach verification server. Check internet connection and retry.',
            ),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  Future<void> _handleVerify() => _handleAction(widget.onVerifyPressed);

  Future<void> _handleGoogleSignIn() => _handleAction(widget.onGoogleSignInPressed);

  void _showHowToConnectDialog(BuildContext context) {
    final isSi = widget.isSi;
    final licenseState = widget.licenseState;
    final isFirstTime = !licenseState.isActivatedOnline;
    final daysLeft = licenseState.graceDaysRemaining ?? licenseState.daysRemaining;

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            const Icon(Icons.wifi_rounded, color: Colors.amber, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isSi ? 'Online සම්බන්ධ වෙන්නේ කොහොමද?' : 'How to Verify Online',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isFirstTime
                    ? (isSi
                        ? 'මේ පරිගණකයේ දින 30 නොමිලේ Trial එක සක්‍රිය කිරීමට තව දින $daysLeft ක් ඇතුළත එක් වරක් පමණක් Internet සම්බන්ධ කරන්න.'
                        : 'Connect this PC to the internet once within $daysLeft day${daysLeft == 1 ? '' : 's'} to unlock your full 30-day free trial.')
                    : (isSi
                        ? 'POS එක දිගටම සක්‍රියව තබා ගැනීමට තව දින $daysLeft ක් ඇතුළත එක් වරක් Internet සම්බන්ධ කරන්න.'
                        : 'Connect briefly within $daysLeft day${daysLeft == 1 ? '' : 's'} to refresh your offline grace period.'),
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 12.5,
                  color: const Color(0xFFCBD5E1),
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              _stepRow('1', isSi ? 'PC එක Wi-Fi හෝ Phone Hotspot එකකට සම්බන්ධ කරන්න.' : 'Connect your PC to Wi-Fi or a mobile hotspot.'),
              const SizedBox(height: 8),
              _stepRow('2', isSi ? 'ඉහළ තීරුවේ ඇති "Verify Online" button එක click කරන්න.' : 'Click "Verify Online" on the top banner.'),
              const SizedBox(height: 8),
              _stepRow(
                '3',
                isSi
                    ? 'සක්‍රිය වූ පසු දින 14ක් Internet නැතුවත් සාමාන්‍ය පරිදි බිල් දාන්න පුළුවන්.'
                    : 'Once verified, you can keep billing offline for up to 14 days at a time.',
              ),
              const SizedBox(height: 12),
              Text(
                isSi
                    ? '• ඔබේ බිල්පත්, භාණ්ඩ සහ දත්ත සියල්ල පරිගණකයේ ආරක්ෂිතව පවතී.'
                    : '• All your bills, products, and data stay safely on this PC.',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 11.5,
                  color: const Color(0xFF94A3B8),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(isSi ? 'හරි' : 'Close', style: const TextStyle(color: Colors.white70)),
          ),
          if (widget.onVerifyPressed != null)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                _handleVerify();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(isSi ? 'දැන් Verify කරන්න' : 'Verify Now'),
            ),
        ],
      ),
    );
  }

  Widget _stepRow(String num, String label) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.22),
            shape: BoxShape.circle,
          ),
          child: Text(
            num,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.notoSansSinhala(
              fontSize: 12.2,
              color: Colors.white,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final licenseState = widget.licenseState;
    final isSi = widget.isSi;
    if (!DesktopLicenseBanner.shouldShow(licenseState)) return const SizedBox.shrink();

    final isGrace = licenseState.status == DesktopLicenseStatus.graceWarning;
    final isFirstTimeOffline = isGrace && !licenseState.isActivatedOnline;
    final bgColor = isGrace ? const Color(0xFF78350F) : const Color(0xFF1E3A8A);
    final borderColor = isGrace ? Colors.amber : const Color(0xFF60A5FA);
    final icon = isGrace ? Icons.wifi_off_rounded : Icons.schedule_rounded;

    final daysLeft = isGrace
        ? (licenseState.graceDaysRemaining ?? licenseState.daysRemaining)
        : licenseState.daysRemaining;

    final String text;
    if (isFirstTimeOffline) {
      text = isSi
          ? 'දින 30 නොමිලේ Trial එක සක්‍රිය කිරීමට තව දින $daysLeft ක් ඇතුළත එක් වරක් Internet (Wi-Fi / Hotspot) සම්බන්ධ කරන්න.'
          : 'Connect to the internet once (Wi-Fi / Hotspot) within $daysLeft day${daysLeft == 1 ? '' : 's'} to activate your 30-day free trial.';
    } else if (isGrace) {
      text = isSi
          ? 'POS එක දිගටම භාවිත කිරීමට තව දින $daysLeft ක් ඇතුළත එක් වරක් Internet සම්බන්ධ කරන්න.'
          : (licenseState.message ?? 'Offline check due in $daysLeft day${daysLeft == 1 ? '' : 's'}. Connect to internet to keep POS active.');
    } else if (licenseState.isTrial) {
      text = isSi
          ? 'දින 30 නොමිලේ අත්හදා බැලීම අවසන් වීමට තව දින $daysLeft ක් ඉතිරිව ඇත.'
          : '$daysLeft day${daysLeft == 1 ? '' : 's'} left in your 30-day free trial.';
    } else {
      text = isSi
          ? 'QuickBill බලපත්‍රය අලුත් කිරීමට තව දින $daysLeft ක් ඉතිරිව ඇත.'
          : '$daysLeft day${daysLeft == 1 ? '' : 's'} left before QuickBill renewal.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(bottom: BorderSide(color: borderColor.withValues(alpha: 0.45))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: borderColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          if (isGrace) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _showHowToConnectDialog(context),
              style: TextButton.styleFrom(
                foregroundColor: Colors.amber.shade200,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 28),
              ),
              child: Text(
                isSi ? 'කොහොමද?' : 'How?',
                style: GoogleFonts.notoSansSinhala(fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
          if (widget.onGoogleSignInPressed != null && !licenseState.isActivatedOnline) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _isVerifying ? null : _handleGoogleSignIn,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF0F172A),
                backgroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 28),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.login_rounded, size: 14),
              label: Text(
                isSi ? 'Google සමඟ සක්‍රිය කරන්න' : 'Activate with Google',
                style: const TextStyle(fontSize: 11.2, fontWeight: FontWeight.bold),
              ),
            ),
          ],
          if (widget.onVerifyPressed != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _isVerifying ? null : _handleVerify,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white.withValues(alpha: 0.16),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                minimumSize: const Size(0, 28),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: _isVerifying
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white),
                        ),
                        SizedBox(width: 6),
                        Text('Verifying…', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                      ],
                    )
                  : const Text(
                      'Verify Online',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
