import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/employee.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/database_service.dart';
import '../../config/theme.dart';
import '../../utils/pos_l10n.dart';
import '../../utils/pin_lockout_tracker.dart';

/// Returns true when the currently logged-in user is a restricted Staff/Cashier
/// (not the Shop Owner).
bool isCurrentStaffCashier(WidgetRef ref) {
  final emp = ref.read(currentEmployeeProvider).value;
  return emp != null && emp.role == EmployeeRole.staff;
}

/// Prompts for the Owner Security PIN when a Cashier attempts a restricted action
/// (e.g., discount above the configured cap or voiding/clearing a bill).
/// If the active user is already the Shop Owner, returns `true` immediately.
Future<bool> verifyOwnerPin(
  BuildContext context,
  WidgetRef ref, {
  required String reasonSi,
  required String reasonEn,
}) async {
  if (!isCurrentStaffCashier(ref)) return true;

  final settings = ref.read(settingsProvider);
  final l10n = PosL10n.of(settings.languageCode);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final pinCtrl = TextEditingController();
  String? errorText;

  try {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          const lockoutKey = 'owner_override';
          Future<void> validateAndSubmit() async {
            final rem = PinLockoutTracker.instance.remainingLockout(lockoutKey);
            if (rem > Duration.zero) {
              setState(() {
                errorText = l10n.isSi
                    ? 'වැරදි උත්සාහයන් වැඩියි. තත්පර ${rem.inSeconds} කින් නැවත උත්සාහ කරන්න.'
                    : 'Too many attempts. Try again in ${rem.inSeconds}s.';
              });
              return;
            }

            final entered = pinCtrl.text.trim();
            if (entered.isEmpty) {
              setState(() => errorText = l10n.isSi ? 'PIN අංකය ඇතුළත් කරන්න' : 'Enter Owner PIN');
              return;
            }
            bool matched = false;
            bool checkedOwnerProfile = false;
            try {
              final db = await DatabaseService.instance.database;
              final rows = await db.query(
                'employees',
                where: "role = 'owner' AND status = 'active' AND deleted = 0",
              );
              if (rows.isNotEmpty) {
                checkedOwnerProfile = true;
                for (final row in rows) {
                  final owner = Employee.fromMap(row);
                  if (owner.verifyPin(entered)) {
                    matched = true;
                    break;
                  }
                }
              }
            } catch (_) {}

            // Single source of truth: SQLite active Owner profile PIN when present.
            // Fall back to legacy ownerSecurityPin only if no Owner row exists yet.
            if (!matched && !checkedOwnerProfile) {
              matched = entered == settings.ownerSecurityPin;
            }

            if (matched) {
              PinLockoutTracker.instance.recordSuccess(lockoutKey);
              if (ctx.mounted) Navigator.pop(ctx, true);
            } else {
              final lockedFor = PinLockoutTracker.instance.recordFailure(lockoutKey);
              final left = PinLockoutTracker.instance.remainingAttempts(lockoutKey);
              pinCtrl.clear();
              setState(() => errorText = lockedFor > Duration.zero
                  ? (l10n.isSi
                      ? 'වැරදි උත්සාහයන් 5ක්! තත්පර ${lockedFor.inSeconds} කට අගුළු දමා ඇත.'
                      : 'Too many attempts. Locked for ${lockedFor.inSeconds}s.')
                  : (l10n.isSi
                      ? 'PIN අංකය වැරදියි (තවත් අවස්ථා $left ක් ඇත)'
                      : 'Incorrect Owner PIN ($left attempt${left == 1 ? '' : 's'} left).'));
            }
          }

          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.lock_rounded, color: Colors.amber, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.isSi ? 'Owner PIN අවසරය අවශ්‍යයි' : 'Owner PIN Required',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.isSi ? reasonSi : reasonEn,
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 13,
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: pinCtrl,
                    obscureText: true,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    onSubmitted: (_) => validateAndSubmit(),
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 6,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      labelText: l10n.isSi ? 'Owner PIN අංකය' : 'Owner PIN',
                      errorText: errorText,
                      prefixIcon: const Icon(Icons.vpn_key_rounded, size: 18),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.isSi ? 'අවලංගු කරන්න' : 'Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.verified_user_rounded, size: 16),
                label: Text(l10n.isSi ? 'අනුමත කරන්න' : 'Authorize'),
                onPressed: validateAndSubmit,
              ),
            ],
          );
        },
      ),
    );
    return result == true;
  } finally {
    pinCtrl.dispose();
  }
}
