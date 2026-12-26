import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart';
import '../../services/desktop_auth_service.dart';

/// Clean, reusable modal for Sri Lankan mobile number SMS OTP authentication
/// (powered by SMSAPI.lk via Firebase Cloud Functions).
///
/// - When [linkMode] is `false`: signs in / creates a shop account and returns
///   the authenticated [TerminalCredentials] (desktop) or `true` (mobile).
/// - When [linkMode] is `true`: links the verified phone number to the caller's
///   existing Email/Google account (0 data loss) and returns the linked phone string.
class PhoneOtpDialog extends StatefulWidget {
  final bool linkMode;
  final bool isSi;
  final String? initialPhone;
  final bool useMobileAuth;
  final String? deviceId;

  const PhoneOtpDialog({
    super.key,
    this.linkMode = false,
    this.isSi = true,
    this.initialPhone,
    this.useMobileAuth = false,
    this.deviceId,
  });

  static Future<TerminalCredentials?> showLogin(
    BuildContext context, {
    bool isSi = true,
    String? initialPhone,
  }) {
    return showDialog<TerminalCredentials>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PhoneOtpDialog(
        linkMode: false,
        isSi: isSi,
        initialPhone: initialPhone,
      ),
    );
  }

  static Future<bool> showMobileLogin(
    BuildContext context, {
    bool isSi = true,
    String? initialPhone,
    String? deviceId,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PhoneOtpDialog(
        linkMode: false,
        isSi: isSi,
        initialPhone: initialPhone,
        useMobileAuth: true,
        deviceId: deviceId,
      ),
    );
    return result == true;
  }

  static Future<String?> showLink(
    BuildContext context, {
    bool isSi = true,
    String? initialPhone,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PhoneOtpDialog(
        linkMode: true,
        isSi: isSi,
        initialPhone: initialPhone,
      ),
    );
  }

  static Future<String?> showMobileLink(
    BuildContext context, {
    bool isSi = true,
    String? initialPhone,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PhoneOtpDialog(
        linkMode: true,
        isSi: isSi,
        initialPhone: initialPhone,
        useMobileAuth: true,
      ),
    );
  }

  @override
  State<PhoneOtpDialog> createState() => _PhoneOtpDialogState();
}

class _PhoneOtpDialogState extends State<PhoneOtpDialog> {
  final _phoneCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();

  bool _otpSent = false;
  bool _loading = false;
  String? _error;
  String? _normalizedPhone;
  int _cooldownSec = 0;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    if (widget.initialPhone != null && widget.initialPhone!.trim().isNotEmpty) {
      _phoneCtrl.text = widget.initialPhone!.trim();
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSec = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_cooldownSec <= 1) {
        t.cancel();
        setState(() => _cooldownSec = 0);
      } else {
        setState(() => _cooldownSec--);
      }
    });
  }

  Future<void> _sendOtp() async {
    final phone = _phoneCtrl.text.trim();
    if (phone.isEmpty) {
      setState(() => _error = widget.isSi
          ? 'කරුණාකර ඔබේ ජංගම දුරකථන අංකය ඇතුළත් කරන්න.'
          : 'Please enter your mobile number.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final res = widget.useMobileAuth
          ? await AuthService.instance.sendPhoneOtp(
              phone: phone,
              purpose: widget.linkMode ? 'link' : 'login',
            )
          : await DesktopAuthService.instance.sendPhoneOtp(
              phone: phone,
              purpose: widget.linkMode ? 'link' : 'login',
            );
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _normalizedPhone = res.phone;
        _loading = false;
      });
      _startCooldown(res.cooldownSec);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _verifyOtp() async {
    final phone = _normalizedPhone ?? _phoneCtrl.text.trim();
    final otp = _otpCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      setState(() => _error = widget.isSi
          ? 'ඉලක්කම් 6ක SMS OTP කේතය ඇතුළත් කරන්න.'
          : 'Enter the 6-digit SMS OTP code.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (widget.linkMode) {
        final linkedPhone = widget.useMobileAuth
            ? await AuthService.instance.linkPhoneWithOtp(
                phone: phone,
                otp: otp,
              )
            : await DesktopAuthService.instance.linkPhoneWithOtp(
                phone: phone,
                otp: otp,
              );
        if (mounted) Navigator.of(context).pop(linkedPhone);
      } else if (widget.useMobileAuth) {
        await AuthService.instance.signInWithPhoneOtp(
          phone: phone,
          otp: otp,
          deviceId: widget.deviceId,
        );
        if (mounted) Navigator.of(context).pop(true);
      } else {
        final creds = await DesktopAuthService.instance.verifyPhoneOtpAndSignIn(
          phone: phone,
          otp: otp,
        );
        if (mounted) Navigator.of(context).pop(creds);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = widget.isSi;

    final title = widget.linkMode
        ? (isSi ? 'දුරකථන අංකය සම්බන්ධ කරන්න' : 'Link Phone Number')
        : (isSi ? 'SMS OTP මඟින් පිවිසෙන්න' : 'Sign In with SMS OTP');

    final subtitle = widget.linkMode
        ? (isSi
            ? 'ඔබේ දැනට පවතින Google/Email ගිණුමටම මෙම අංකය සම්බන්ධ වේ (කිසිදු දත්තයක් නැති නොවේ).'
            : 'Attach this number to your existing Google/Email shop account with zero data loss.')
        : (isSi
            ? 'ඔබේ ශ්‍රී ලංකා ජංගම අංකයට එන ඉලක්කම් 6ක කේතයෙන් තත්පර කිහිපයකින් පිවිසෙන්න.'
            : 'Sign in using a 6-digit code sent to your Sri Lankan mobile number.');

    return AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreen.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.sms_outlined, color: AppTheme.primaryGreen, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 410),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              subtitle,
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12.5,
                height: 1.45,
                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _phoneCtrl,
              enabled: !_otpSent && !_loading,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d+\s\-]'))],
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
              decoration: InputDecoration(
                labelText: isSi ? 'ජංගම දුරකථන අංකය' : 'Mobile Number',
                hintText: '077 123 4567',
                prefixIcon: const Icon(Icons.phone_android_rounded, size: 18),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onSubmitted: (_) => _otpSent ? null : _sendOtp(),
            ),
            if (_otpSent) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isSi
                          ? '${_normalizedPhone ?? _phoneCtrl.text} වෙත SMS කේතය යවන ලදී'
                          : 'OTP sent to ${_normalizedPhone ?? _phoneCtrl.text}',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 12,
                        color: AppTheme.primaryGreen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _loading
                        ? null
                        : () => setState(() {
                              _otpSent = false;
                              _otpCtrl.clear();
                              _error = null;
                            }),
                    child: Text(isSi ? 'වෙනස් කරන්න' : 'Change', style: const TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _otpCtrl,
                enabled: !_loading,
                autofocus: true,
                maxLength: 6,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
                decoration: InputDecoration(
                  counterText: '',
                  labelText: isSi ? 'ඉලක්කම් 6ක OTP කේතය' : '6-Digit OTP Code',
                  hintText: '••••••',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onSubmitted: (_) => _verifyOtp(),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: (_cooldownSec > 0 || _loading) ? null : _sendOtp,
                  child: Text(
                    _cooldownSec > 0
                        ? (isSi ? 'නැවත යවන්න (${_cooldownSec}s)' : 'Resend in ${_cooldownSec}s')
                        : (isSi ? 'OTP නැවත යවන්න' : 'Resend OTP'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  _error!,
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 12,
                    color: Colors.redAccent.shade200,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(null),
          child: Text(isSi ? 'අවලංගු කරන්න' : 'Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: _loading ? null : (_otpSent ? _verifyOtp : _sendOtp),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                )
              : Icon(_otpSent ? Icons.verified_user_rounded : Icons.send_rounded, size: 17),
          label: Text(
            _otpSent
                ? (widget.linkMode
                    ? (isSi ? 'තහවුරු කර Link කරන්න' : 'Verify & Link')
                    : (isSi ? 'තහවුරු කර පිවිසෙන්න' : 'Verify & Sign In'))
                : (isSi ? 'SMS කේතය යවන්න' : 'Send SMS Code'),
            style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
