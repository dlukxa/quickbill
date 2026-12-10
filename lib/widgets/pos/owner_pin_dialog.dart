import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/employee.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/database_service.dart';
import '../../config/theme.dart';
import '../../utils/pos_l10n.dart';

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
          Future<void> validateAndSubmit() async {
            final entered = pinCtrl.text.trim();
            if (entered.isEmpty) {
              setState(() => errorText = l10n.isSi ? 'PIN අංකය ඇතුළත් කරන්න' : 'Enter Owner PIN');
              return;
            }
            bool matched = entered == settings.ownerSecurityPin;
            if (!matched) {
              try {
                final db = await DatabaseService.instance.database;
                final rows = await db.query(
                  'employees',
                  where: "role = 'owner' AND status = 'active' AND deleted = 0",
                );
                for (final row in rows) {
                  final owner = Employee.fromMap(row);
                  if (owner.verifyPin(entered) || owner.pin == entered) {
                    matched = true;
                    break;
                  }
                }
              } catch (_) {}
            }

            if (matched) {
              if (ctx.mounted) Navigator.pop(ctx, true);
            } else {
              setState(() => errorText = l10n.isSi
                  ? 'PIN අංකය වැරදියි — Owner PIN එක නැවත පරීක්ෂා කරන්න'
                  : 'Incorrect Owner PIN. Please try again.');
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
