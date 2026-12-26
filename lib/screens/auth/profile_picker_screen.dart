import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../main.dart';
import '../../providers/desktop_nav_provider.dart';
import '../../providers/employee_provider.dart';
import '../../utils/pin_lockout_tracker.dart';
import '../../widgets/animate_in.dart';
import '../../models/employee.dart';
import '../../generated/l10n/app_localizations.dart';
import '../../services/sync_service.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ProfilePickerScreen extends ConsumerWidget {
  final Future<void> Function()? onSignOut;

  const ProfilePickerScreen({super.key, this.onSignOut});

  // ─────────────────────────────────────────────────────
  // Disconnect / Sign Out / Unlink handler
  // ─────────────────────────────────────────────────────
  Future<void> _handleSignOutOrUnlink(BuildContext context, WidgetRef ref) async {
    final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final isStaffDevice = ref.read(isStaffDeviceProvider);
    final l10n = AppLocalizations.of(context);

    final title = isDesktop
        ? (l10n?.localeName == 'si' ? 'වෙළඳසැල් පිවිසුම් තිරයට ආපසු යන්නද?' : 'Return to Shop Login?')
        : (isStaffDevice ? 'Unlink This Device' : (l10n?.signOut ?? 'Sign Out'));

    final content = isDesktop
        ? (l10n?.localeName == 'si'
            ? 'ඔබව නැවත Shop Login / QR තිරයට ගෙන යයි. ඔබේ පරිගණකයේ ඇති භාණ්ඩ සහ බිල්පත් දත්ත කිසිවක් මැකෙන්නේ නැත.'
            : 'You will return to the shop connection screen. Your local products and sales data will NOT be deleted.')
        : (isStaffDevice
            ? 'Are you sure you want to unlink this device from the shop? All local data will be cleared.'
            : (l10n?.localeName == 'si'
                ? 'ඔබට විශ්වාසද ඉවත් වීමට අවශ්‍ය බව?'
                : l10n?.localeName == 'ta'
                    ? 'நீங்கள் வெளியேற விரும்புகிறீர்களா?'
                    : l10n?.localeName == 'hi'
                        ? 'क्या आप साइन आउट करना चाहते हैं?'
                        : l10n?.localeName == 'bn'
                            ? 'আপনি কি সাইন আউট করতে চান?'
                            : l10n?.localeName == 'dv'
                                ? 'ސައިން އައުޓް ކުރަންވީތޯ؟'
                                : 'Are you sure you want to sign out?'));

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(
          content,
          style: GoogleFonts.plusJakartaSans(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isDesktop ? AppTheme.primaryGreen : Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isDesktop
                ? (l10n?.localeName == 'si' ? 'ආපසු යන්න' : 'Go Back')
                : (l10n?.signOut ?? 'Sign Out')),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    if (onSignOut != null) {
      await onSignOut!();
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('desktop_shop_uid');
    await prefs.remove('active_shop_uid');
    await prefs.remove('current_employee_id');
    await prefs.setBool('is_staff_device', false);
    await ref.read(isStaffDeviceProvider.notifier).setStaffDevice(false);
    await ref.read(currentEmployeeProvider.notifier).logout();
    await AuthService.instance.signOut();

    if (context.mounted) {
      RestartWidget.restartApp(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final employeeList = ref.watch(employeeListProvider);
    final currentEmployeeAsync = ref.watch(currentEmployeeProvider);
    final isStaffDevice = ref.watch(isStaffDeviceProvider);
    final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      backgroundColor: context.scaffoldColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => _handleSignOutOrUnlink(context, ref),
          icon: Icon(Icons.arrow_back_rounded, color: context.onSurface.withValues(alpha: 0.7)),
          tooltip: l10n?.localeName == 'si' ? 'ආපසු / වෙළඳසැල මාරු කරන්න' : 'Back / Switch Shop',
        ),
        actions: [
          IconButton(
            onPressed: () async {
              await ref.read(syncServiceProvider).syncEssentialData();
              await DatabaseService.instance.ensureOwnerExists(1);
              ref.invalidate(employeeListProvider);
            },
            icon: Icon(Icons.sync_rounded, color: context.onSurface.withValues(alpha: 0.5)),
            tooltip: 'Sync Profiles',
          ),
          const SizedBox(width: 8),
        ],
      ),

      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 20),
                AnimateIn(
                  child: Text(
                    l10n?.whoAreYou ?? 'Who are you?',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: context.onSurface,
                      letterSpacing: -1,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                AnimateIn(
                  delay: const Duration(milliseconds: 100),
                  child: Text(
                    l10n?.selectProfilePrompt ?? 'Select your profile to continue',
                    style: GoogleFonts.plusJakartaSans(
                      color: context.subText,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 48),
                Expanded(
                  child: employeeList.when(
                    data: (employees) {
                      bool isAnonymous = true;
                      try {
                        if (!isDesktop && Firebase.apps.isNotEmpty) {
                          isAnonymous = FirebaseAuth.instance.currentUser?.isAnonymous ?? true;
                        }
                      } catch (_) {
                        isAnonymous = true;
                      }
                      // On Desktop POS, or if user is authenticated as owner, or if no other profiles exist, always show owner
                      final showOwner = isDesktop ||
                          !isAnonymous ||
                          !isStaffDevice ||
                          employees.every((e) => e.role == EmployeeRole.owner);

                      final displayEmployees = showOwner
                          ? employees
                          : employees.where((e) => e.role != EmployeeRole.owner).toList();

                      if (displayEmployees.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.person_search_rounded, size: 64, color: context.borderColor),
                              const SizedBox(height: 16),
                              Text(
                                l10n?.noProfilesFound ?? 'No Profiles Found',
                                style: GoogleFonts.plusJakartaSans(
                                  color: context.subText,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 24),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                alignment: WrapAlignment.center,
                                children: [
                                  ElevatedButton.icon(
                                    onPressed: () async {
                                      await DatabaseService.instance.ensureOwnerExists(1);
                                      ref.invalidate(employeeListProvider);
                                    },
                                    icon: const Icon(Icons.person_add_rounded),
                                    label: const Text('Add Default Profiles (PIN: 1234)'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.primaryGreen,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () async {
                                      await ref.read(syncServiceProvider).syncEssentialData();
                                      await DatabaseService.instance.ensureOwnerExists(1);
                                      ref.invalidate(employeeListProvider);
                                    },
                                    icon: const Icon(Icons.cloud_download_rounded),
                                    label: const Text('Sync Profiles from Cloud'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.primaryGreen,
                                      side: const BorderSide(color: AppTheme.primaryGreen),
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }
                      return Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                          child: Wrap(
                            spacing: 24,
                            runSpacing: 24,
                            alignment: WrapAlignment.center,
                            runAlignment: WrapAlignment.center,
                            children: [
                              for (final employee in displayEmployees)
                                SizedBox(
                                  width: 210,
                                  height: 225,
                                  child: _ProfileCard(employee: employee),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                    loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.primaryGreen)),
                    error: (e, _) => Center(child: Text('Error: $e')),
                  ),
                ),
              ],
            ),
          ),
          // Loading Overlay for selection
          if (currentEmployeeAsync.isLoading)
            Container(
              color: Colors.black.withValues(alpha: 0.3),
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppTheme.primaryGreen),
                    SizedBox(height: 16),
                    Text(
                      'Signing in...',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ProfileCard extends ConsumerWidget {
  final Employee employee;

  const _ProfileCard({required this.employee});

  bool _hasAccessToDesktopTab(Employee emp, int tabIndex) {
    switch (tabIndex) {
      case 0: // POS Terminal
      case 3: // Invoices & Sales
      case 4: // Customers
        return true;
      case 1: // Dashboard
      case 6: // Expenses
      case 9: // Timeline
      case 10: // Ask QuickBill
        return emp.canViewReports;
      case 2: // Inventory
      case 5: // Suppliers
      case 8: // Batches
        return emp.canManageInventory;
      case 7: // Settings
        return emp.canManageEmployees || emp.isAdmin;
      case 11: // Staff & Access (Owner Only)
        return emp.isAdmin;
      default:
        return false;
    }
  }

  Future<void> _promptPinAndSelect(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final isSi = l10n?.localeName == 'si';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lockoutKey = 'emp_${employee.id ?? employee.name}';
    final pinCtrl = TextEditingController();
    String? errorText;
    Timer? lockoutTimer;

    try {
      final initialRem = PinLockoutTracker.instance.remainingLockout(lockoutKey);
      if (initialRem > Duration.zero) {
        errorText = isSi
            ? 'වැරදි උත්සාහයන් වැඩියි. තත්පර ${initialRem.inSeconds} කින් නැවත උත්සාහ කරන්න.'
            : 'Too many attempts. Try again in ${initialRem.inSeconds}s.';
      }

      final verified = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            void ensureTicker() {
              if (lockoutTimer?.isActive ?? false) return;
              if (!PinLockoutTracker.instance.isLocked(lockoutKey)) return;
              lockoutTimer = Timer.periodic(const Duration(seconds: 1), (t) {
                if (!ctx.mounted) {
                  t.cancel();
                  return;
                }
                final rem = PinLockoutTracker.instance.remainingLockout(lockoutKey);
                if (rem == Duration.zero) {
                  t.cancel();
                  setDialogState(() => errorText = null);
                } else {
                  setDialogState(() {
                    errorText = isSi
                        ? 'වැරදි උත්සාහයන් වැඩියි. තත්පර ${rem.inSeconds} කින් නැවත උත්සාහ කරන්න.'
                        : 'Too many attempts. Try again in ${rem.inSeconds}s.';
                  });
                }
              });
            }

            ensureTicker();

            void submitPin() {
              final rem = PinLockoutTracker.instance.remainingLockout(lockoutKey);
              if (rem > Duration.zero) {
                setDialogState(() {
                  errorText = isSi
                      ? 'වැරදි උත්සාහයන් වැඩියි. තත්පර ${rem.inSeconds} කින් නැවත උත්සාහ කරන්න.'
                      : 'Too many attempts. Try again in ${rem.inSeconds}s.';
                });
                ensureTicker();
                return;
              }

              final entered = pinCtrl.text.trim();
              if (entered.isEmpty) {
                setDialogState(() {
                  errorText = isSi ? 'PIN අංකය ඇතුළත් කරන්න' : 'Please enter your PIN';
                });
                return;
              }

              if (!employee.verifyPin(entered)) {
                final lockedFor = PinLockoutTracker.instance.recordFailure(lockoutKey);
                final left = PinLockoutTracker.instance.remainingAttempts(lockoutKey);
                pinCtrl.clear();
                setDialogState(() {
                  errorText = lockedFor > Duration.zero
                      ? (isSi
                          ? 'වැරදි උත්සාහයන් 5ක්! තත්පර ${lockedFor.inSeconds} කට අගුළු දමා ඇත.'
                          : 'Too many attempts. Locked for ${lockedFor.inSeconds}s.')
                      : (isSi
                          ? 'PIN අංකය වැරදියි (තවත් අවස්ථා $left ක් ඇත)'
                          : 'Incorrect PIN ($left attempt${left == 1 ? '' : 's'} left).');
                });
                if (lockedFor > Duration.zero) ensureTicker();
                return;
              }

              PinLockoutTracker.instance.recordSuccess(lockoutKey);
              Navigator.of(ctx).pop(true);
            }

            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.15),
                    child: Icon(
                      employee.isAdmin ? Icons.shield_rounded : Icons.lock_rounded,
                      color: AppTheme.primaryGreen,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          employee.name,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          isSi ? 'ඇතුළු වීමට PIN අංකය යොදන්න' : 'Enter PIN to unlock profile',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: context.subText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: pinCtrl,
                      autofocus: true,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      textAlign: TextAlign.center,
                      onSubmitted: (_) => submitPin(),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 8,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        labelText: isSi ? 'PIN අංකය' : 'PIN',
                        errorText: errorText,
                        prefixIcon: const Icon(Icons.pin_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    if (employee.hasDefaultPin) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline_rounded, size: 16, color: Colors.amber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isSi
                                    ? 'පළමු වරට ඇතුළු වීමෙන් පසු Staff & Access තුළින් ඔබේ PIN අංකය වෙනස් කරගන්න.'
                                    : 'Default PIN active. Please set a custom PIN in Staff & Access after signing in.',
                                style: GoogleFonts.plusJakartaSans(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(l10n?.cancel ?? 'Cancel'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: submitPin,
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: Text(isSi ? 'ඇතුළු වන්න' : 'Unlock'),
                ),
              ],
            );
          },
        ),
      );

      if (verified != true) return;

      await ref.read(currentEmployeeProvider.notifier).selectEmployee(employee);

      // Reset active desktop tab to POS Terminal if this profile lacks access to the previous tab
      final currentTab = ref.read(desktopNavIndexProvider);
      if (!_hasAccessToDesktopTab(employee, currentTab)) {
        ref.read(desktopNavIndexProvider.notifier).state = 0;
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Login failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      lockoutTimer?.cancel();
      pinCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOwner = employee.rawRole == EmployeeRole.owner;
    final l10n = AppLocalizations.of(context);

    return AnimateIn(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _promptPinAndSelect(context, ref),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            decoration: BoxDecoration(
              color: context.cardColor,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: context.borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: context.onSurface.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isOwner ? Icons.shield_rounded : Icons.person_rounded,
                    size: 32,
                    color: isOwner ? context.onSurface : AppTheme.primaryGreen,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  employee.name,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: context.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  isOwner ? (l10n?.owner ?? 'Owner') : (l10n?.staff ?? 'Staff'),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.subText,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
