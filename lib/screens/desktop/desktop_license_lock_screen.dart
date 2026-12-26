import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../services/desktop_license_service.dart';

/// Full-screen activation / renewal lock shown on Windows/Desktop when:
/// - The 30-day free trial has ended
/// - A paid subscription has expired or been suspended
/// - The 14-day offline grace period was exceeded
/// - The system clock appears to have been rolled backwards
class DesktopLicenseLockScreen extends StatefulWidget {
  final DesktopLicenseState licenseState;
  final Future<void> Function() onRetryOnline;
  final Future<bool> Function(String key) onActivateKey;

  const DesktopLicenseLockScreen({
    super.key,
    required this.licenseState,
    required this.onRetryOnline,
    required this.onActivateKey,
  });

  @override
  State<DesktopLicenseLockScreen> createState() => _DesktopLicenseLockScreenState();
}

class _DesktopLicenseLockScreenState extends State<DesktopLicenseLockScreen> {
  final _keyController = TextEditingController();
  bool _isRetrying = false;
  bool _isActivating = false;
  String? _feedback;
  bool _isError = false;
  bool _showAdvanced = false;

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$label copied: $value'),
          backgroundColor: AppTheme.primaryGreen,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _handleRetry() async {
    setState(() {
      _isRetrying = true;
      _feedback = null;
    });
    try {
      await widget.onRetryOnline();
    } finally {
      if (mounted) setState(() => _isRetrying = false);
    }
  }

  Future<void> _handleActivate() async {
    final key = _keyController.text.trim();
    if (key.isEmpty) {
      setState(() {
        _isError = true;
        _feedback = 'කරුණාකර Activation Key එක ඇතුළත් කරන්න (Enter activation key).';
      });
      return;
    }

    setState(() {
      _isActivating = true;
      _feedback = null;
    });

    try {
      final ok = await widget.onActivateKey(key);
      if (!ok && mounted) {
        setState(() {
          _isError = true;
          _feedback = 'වලංගු නොවන හෝ කල් ඉකුත් වූ Activation Key එකක්. කරුණාකර නැවත පරීක්ෂා කරන්න.';
        });
      }
    } finally {
      if (mounted) setState(() => _isActivating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.licenseState;
    final isActivation = state.status == DesktopLicenseStatus.activationRequired;
    final isTampered = state.status == DesktopLicenseStatus.clockTampered;
    final isSuspended = state.status == DesktopLicenseStatus.suspended;

    final titleSi = isActivation
        ? 'පළමු වරට සක්‍රිය කිරීම (One-Time Setup)'
        : isTampered
            ? 'පරිගණකයේ දිනය/වේලාව වෙනස් වී ඇත'
            : isSuspended
                ? 'ගිණුම තාවකාලිකව අත්හිටුවා ඇත'
                : state.isTrial
                    ? 'දින 30 නොමිලේ අත්හදා බැලීම අවසන්!'
                    : 'QuickBill බලපත්‍රය අලුත් කරන්න';

    final titleEn = isActivation
        ? 'One-Time Online Activation Required'
        : isTampered
            ? 'System Date/Time Verification Required'
            : isSuspended
                ? 'License Suspended'
                : state.isTrial
                    ? '30-Day Free Trial Ended'
                    : 'Subscription Renewal Required';

    final accentColor = isActivation
        ? Colors.blueAccent
        : isTampered
            ? Colors.orange
            : isSuspended
                ? Colors.redAccent
                : AppTheme.primaryGreen;

    return Scaffold(
      backgroundColor: const Color(0xFF0B1120),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 540),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF334155)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                      border: Border.all(color: accentColor.withValues(alpha: 0.35)),
                    ),
                    child: Icon(
                      isTampered
                          ? Icons.access_time_filled_rounded
                          : isSuspended
                              ? Icons.block_rounded
                              : Icons.workspace_premium_rounded,
                      size: 40,
                      color: accentColor,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  titleSi,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  titleEn,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
                if (state.message != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    state.message!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: const Color(0xFFCBD5E1),
                      height: 1.45,
                    ),
                  ),
                ],
                const SizedBox(height: 24),

                // Online verification retry button
                SizedBox(
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _isRetrying ? null : _handleRetry,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: _isRetrying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(
                      _isRetrying ? 'පරීක්ෂා කරමින්...' : 'නැවත උත්සාහ කරන්න (Verify Online)',
                      style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Keep technical IDs & offline key tucked neatly behind a subtle toggle
                Center(
                  child: TextButton.icon(
                    onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
                    icon: Icon(
                      _showAdvanced ? Icons.expand_less_rounded : Icons.vpn_key_outlined,
                      size: 16,
                      color: const Color(0xFF94A3B8),
                    ),
                    label: Text(
                      _showAdvanced ? 'විස්තර සඟවන්න' : 'Support ID / Offline Activation Key',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 12,
                        color: const Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                ),

                if (_showAdvanced) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: Column(
                      children: [
                        _idRow('Machine ID', state.machineId),
                        const Divider(height: 16, color: Color(0xFF1E293B)),
                        _idRow('Shop UID', state.shopUid),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _keyController,
                          style: GoogleFonts.robotoMono(
                            color: Colors.white,
                            fontSize: 13,
                            letterSpacing: 1.0,
                          ),
                          decoration: InputDecoration(
                            hintText: 'QB1-YYYYMMDD-XXXXXX-SIG',
                            hintStyle: GoogleFonts.robotoMono(
                              color: Colors.white24,
                              fontSize: 12,
                            ),
                            filled: true,
                            fillColor: const Color(0xFF0F172A),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: Color(0xFF334155)),
                            ),
                          ),
                          onSubmitted: (_) => _handleActivate(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: _isActivating ? null : _handleActivate,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Color(0xFF475569)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: _isActivating
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Text('Activate'),
                        ),
                      ),
                    ],
                  ),
                ],

                if (_feedback != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _feedback!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 12,
                      color: _isError ? Colors.redAccent : AppTheme.primaryGreen,
                    ),
                  ),
                ],

                const SizedBox(height: 18),
                Row(
                  children: [
                    const Icon(Icons.shield_outlined, size: 15, color: Color(0xFF10B981)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'ඔබේ සියලුම බිල්පත්, භාණ්ඩ සහ දත්ත ආරක්ෂිතව පරිගණකයේ සුරක්ෂිතව පවතී.',
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 11.5,
                          color: const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _idRow(String label, String value) {
    return Row(
      children: [
        Text(
          '$label:',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF94A3B8),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.robotoMono(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.copy_rounded, size: 16, color: Color(0xFF94A3B8)),
          tooltip: 'Copy $label',
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          padding: EdgeInsets.zero,
          onPressed: () => _copy(label, value),
        ),
      ],
    );
  }
}
