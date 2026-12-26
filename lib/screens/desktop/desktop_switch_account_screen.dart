import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/employee.dart';
import '../../providers/branch_provider.dart';
import '../../providers/desktop_nav_provider.dart';
import '../../providers/employee_provider.dart';
import '../../utils/pin_lockout_tracker.dart';

/// Dedicated Desktop Switch Account Page.
/// Allows staff/cashiers/owners to quickly switch profiles using their PIN
/// without signing out of the shop terminal.
class DesktopSwitchAccountScreen extends ConsumerStatefulWidget {
  const DesktopSwitchAccountScreen({super.key});

  @override
  ConsumerState<DesktopSwitchAccountScreen> createState() => _DesktopSwitchAccountScreenState();
}

class _DesktopSwitchAccountScreenState extends ConsumerState<DesktopSwitchAccountScreen> {
  Employee? _selectedEmployee;
  final _pinController = TextEditingController();
  final _pinFocusNode = FocusNode();
  String? _errorText;
  bool _isSwitching = false;
  Timer? _lockoutTimer;

  String _lockoutKey(Employee emp) => 'emp_${emp.id ?? emp.name}';

  void _startLockoutTickerIfNeeded(Employee emp) {
    _lockoutTimer?.cancel();
    if (!PinLockoutTracker.instance.isLocked(_lockoutKey(emp))) return;
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final rem = PinLockoutTracker.instance.remainingLockout(_lockoutKey(emp));
      if (rem == Duration.zero) {
        timer.cancel();
        setState(() => _errorText = null);
      } else {
        setState(() {
          _errorText = 'Too many attempts. Try again in ${rem.inSeconds}s.';
        });
      }
    });
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _pinController.dispose();
    _pinFocusNode.dispose();
    super.dispose();
  }

  void _selectEmployee(Employee emp) {
    final rem = PinLockoutTracker.instance.remainingLockout(_lockoutKey(emp));
    setState(() {
      _selectedEmployee = emp;
      _pinController.clear();
      _errorText = rem > Duration.zero
          ? 'Too many attempts. Try again in ${rem.inSeconds}s.'
          : null;
    });
    _startLockoutTickerIfNeeded(emp);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pinFocusNode.requestFocus();
    });
  }

  Future<void> _submitSwitch() async {
    final emp = _selectedEmployee;
    if (emp == null || _isSwitching) return;

    final key = _lockoutKey(emp);
    final rem = PinLockoutTracker.instance.remainingLockout(key);
    if (rem > Duration.zero) {
      setState(() => _errorText = 'Too many attempts. Try again in ${rem.inSeconds}s.');
      _startLockoutTickerIfNeeded(emp);
      return;
    }

    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _errorText = 'Please enter PIN');
      return;
    }

    if (!emp.verifyPin(pin)) {
      final lockedFor = PinLockoutTracker.instance.recordFailure(key);
      final left = PinLockoutTracker.instance.remainingAttempts(key);
      setState(() {
        _errorText = lockedFor > Duration.zero
            ? 'Too many attempts. Locked for ${lockedFor.inSeconds}s.'
            : 'Incorrect PIN ($left attempt${left == 1 ? '' : 's'} left).';
        _pinController.clear();
      });
      if (lockedFor > Duration.zero) {
        _startLockoutTickerIfNeeded(emp);
      } else {
        _pinFocusNode.requestFocus();
      }
      return;
    }

    PinLockoutTracker.instance.recordSuccess(key);

    setState(() {
      _isSwitching = true;
      _errorText = null;
    });

    try {
      await ref.read(currentEmployeeProvider.notifier).selectEmployee(emp);

      // Reset to POS Terminal tab if the switched user lacks access to the active tab
      final currentTab = ref.read(desktopNavIndexProvider);
      if (!_hasAccessToTab(emp, currentTab)) {
        ref.read(desktopNavIndexProvider.notifier).state = 0;
      }

      if (mounted) {
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Switched to ${emp.name} (${emp.role.name.toUpperCase()})'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'Failed to switch account: $e';
          _isSwitching = false;
        });
      }
    }
  }

  bool _hasAccessToTab(Employee emp, int tabIndex) {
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

  String _roleSummary(Employee emp) {
    if (emp.isAdmin) return 'Owner • Full Access';
    final perms = <String>[];
    if (emp.canManageInventory) perms.add('Inventory');
    if (emp.canViewReports) perms.add('Reports');
    if (emp.canProcessReturn) perms.add('Returns');
    if (perms.isEmpty) return 'Cashier • POS Only';
    return 'Staff • ${perms.join(', ')}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final employeesAsync = ref.watch(employeeListProvider);
    final currentEmp = ref.watch(currentEmployeeProvider).value;
    final selectedBranch = ref.watch(branchProvider).selectedBranch;

    final bgColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: cardBg,
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.switch_account_rounded, color: AppTheme.primaryGreen),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Switch Account',
                  style: GoogleFonts.plusJakartaSans(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Text(
                  'Branch: ${selectedBranch?.name ?? 'Main Branch'}',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.subText),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (currentEmp != null)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Active: ${currentEmp.name}',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: employeesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error loading staff: $e')),
        data: (employees) {
          final activeEmployees = employees
              .where((e) => e.status == EmployeeStatus.active)
              .toList();

          if (activeEmployees.isEmpty) {
            return Center(
              child: Text(
                'No active staff profiles found.',
                style: GoogleFonts.plusJakartaSans(fontSize: 16, color: context.subText),
              ),
            );
          }

          return Row(
            children: [
              // Left: Employee Cards Grid
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Select a staff profile to switch',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: context.subText,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: GridView.builder(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 260,
                            mainAxisSpacing: 16,
                            crossAxisSpacing: 16,
                            childAspectRatio: 1.35,
                          ),
                          itemCount: activeEmployees.length,
                          itemBuilder: (context, index) {
                            final emp = activeEmployees[index];
                            final isCurrent = currentEmp?.id == emp.id;
                            final isSelected = _selectedEmployee?.id == emp.id;

                            return InkWell(
                              onTap: () => _selectEmployee(emp),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSelected
                                        ? AppTheme.primaryGreen
                                        : (isCurrent ? AppTheme.primaryGreen.withValues(alpha: 0.4) : borderColor),
                                    width: isSelected ? 2.2 : 1,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        CircleAvatar(
                                          radius: 20,
                                          backgroundColor: emp.isAdmin
                                              ? Colors.amber.withValues(alpha: 0.2)
                                              : AppTheme.primaryGreen.withValues(alpha: 0.15),
                                          child: Text(
                                            emp.name.isNotEmpty ? emp.name[0].toUpperCase() : 'U',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                              color: emp.isAdmin ? Colors.amber.shade700 : AppTheme.primaryGreen,
                                            ),
                                          ),
                                        ),
                                        const Spacer(),
                                        if (isCurrent)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: const Text(
                                              'CURRENT',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryGreen,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          emp.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _roleSummary(emp),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 11,
                                            color: context.subText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Right: PIN Entry Panel
              Container(
                width: 340,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: cardBg,
                  border: Border(left: BorderSide(color: borderColor)),
                ),
                child: _selectedEmployee == null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.touch_app_rounded, size: 48, color: context.subText.withValues(alpha: 0.5)),
                          const SizedBox(height: 12),
                          Text(
                            'Select a profile on the left\nand enter PIN to switch',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              color: context.subText,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CircleAvatar(
                            radius: 32,
                            backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.15),
                            child: Text(
                              _selectedEmployee!.name.isNotEmpty
                                  ? _selectedEmployee!.name[0].toUpperCase()
                                  : 'U',
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            _selectedEmployee!.name,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _roleSummary(_selectedEmployee!),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: context.subText,
                            ),
                          ),
                          const SizedBox(height: 24),
                          TextField(
                            controller: _pinController,
                            focusNode: _pinFocusNode,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 6,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Enter PIN',
                              errorText: _errorText,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onSubmitted: (_) => _submitSwitch(),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 46,
                            child: ElevatedButton.icon(
                              onPressed: _isSwitching ? null : _submitSwitch,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: _isSwitching
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                    )
                                  : const Icon(Icons.login_rounded, color: Colors.white),
                              label: Text(
                                _isSwitching ? 'Switching...' : 'Switch to ${_selectedEmployee!.name}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
