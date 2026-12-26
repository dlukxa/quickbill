import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/employee.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../settings/add_employee_screen.dart';
import '../settings/branch_management_screen.dart';
import 'desktop_switch_account_screen.dart';

/// Owner-only Desktop Staff & Access Control Page.
/// Left pane lists staff members; right pane lets the owner select any staff
/// member and toggle their individual permissions, role presets, status & PIN.
class DesktopStaffAccessView extends ConsumerStatefulWidget {
  final bool embedded;
  const DesktopStaffAccessView({super.key, this.embedded = false});

  @override
  ConsumerState<DesktopStaffAccessView> createState() => _DesktopStaffAccessViewState();
}

class _DesktopStaffAccessViewState extends ConsumerState<DesktopStaffAccessView> {
  int? _selectedEmployeeId;
  Employee? _loadedEmployee;

  late EmployeePermissions _draftPermissions;
  late EmployeeStatus _draftStatus;
  final _maxDiscountController = TextEditingController(text: '5.0');
  bool _isSaving = false;
  bool _hasChanges = false;

  @override
  void dispose() {
    _maxDiscountController.dispose();
    super.dispose();
  }

  void _loadEmployeeIntoEditor(Employee emp) {
    _selectedEmployeeId = emp.id;
    _loadedEmployee = emp;
    _draftPermissions = emp.rawPermissions;
    _draftStatus = emp.status;
    _maxDiscountController.text = emp.rawPermissions.maxDiscountPercent.toStringAsFixed(0);
    _hasChanges = false;
  }

  void _updatePermissions(EmployeePermissions next) {
    setState(() {
      _draftPermissions = next;
      _hasChanges = true;
    });
  }

  void _applyPreset(EmployeePermissions preset) {
    setState(() {
      _draftPermissions = preset;
      _maxDiscountController.text = preset.maxDiscountPercent.toStringAsFixed(0);
      _hasChanges = true;
    });
  }

  Future<void> _saveChanges(Employee emp) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final parsedDiscount = double.tryParse(_maxDiscountController.text.trim()) ?? _draftPermissions.maxDiscountPercent;
      final finalPermissions = EmployeePermissions(
        canGiveDiscount: _draftPermissions.canGiveDiscount,
        canDeleteBill: _draftPermissions.canDeleteBill,
        canViewReports: _draftPermissions.canViewReports,
        canManageInventory: _draftPermissions.canManageInventory,
        canManageEmployees: _draftPermissions.canManageEmployees,
        canProcessReturn: _draftPermissions.canProcessReturn,
        canEditPrice: _draftPermissions.canEditPrice,
        canManageCashDrawer: _draftPermissions.canManageCashDrawer,
        canCloseShift: _draftPermissions.canCloseShift,
        canViewCostPrice: _draftPermissions.canViewCostPrice,
        canSellOutOfStock: _draftPermissions.canSellOutOfStock,
        maxDiscountPercent: parsedDiscount.clamp(0.0, 100.0),
      );

      final updated = emp.copyWith(
        permissions: finalPermissions,
        status: _draftStatus,
        updatedAt: DateTime.now(),
      );

      await ref.read(employeeListProvider.notifier).updateEmployee(updated);

      if (mounted) {
        setState(() {
          _loadedEmployee = updated;
          _draftPermissions = finalPermissions;
          _hasChanges = false;
          _isSaving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Access updated for ${emp.name}'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving access: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentEmp = ref.watch(currentEmployeeProvider).value;
    final employeesAsync = ref.watch(employeeListProvider);
    final branchState = ref.watch(branchProvider);
    final selectedBranch = branchState.selectedBranch;
    final branches = branchState.branches;

    final bgColor = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    // Owner-only guard
    if (currentEmp != null && !currentEmp.isAdmin) {
      return Scaffold(
        backgroundColor: bgColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded, size: 56, color: Colors.orange),
              const SizedBox(height: 16),
              Text(
                'Owner Access Required',
                style: GoogleFonts.plusJakartaSans(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Only the shop owner can manage staff accounts and permissions.',
                style: GoogleFonts.plusJakartaSans(fontSize: 14, color: context.subText),
              ),
            ],
          ),
        ),
      );
    }

    final contentView = employeesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error loading staff: $e')),
      data: (employees) {
        if (employees.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.group_off_rounded, size: 52, color: context.subText.withValues(alpha: 0.5)),
                const SizedBox(height: 12),
                Text(
                  'No staff profiles yet',
                  style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  'Click "Add Staff Member" to create your first cashier or manager.',
                  style: GoogleFonts.plusJakartaSans(fontSize: 13, color: context.subText),
                ),
              ],
            ),
          );
        }

        // If a staff member is tapped/selected, drill into their access control view
        Employee? activeSelection;
        if (_selectedEmployeeId != null) {
          for (final e in employees) {
            if (e.id == _selectedEmployeeId) {
              activeSelection = e;
              break;
            }
          }
        }

        if (activeSelection != null) {
          if (_loadedEmployee?.id != activeSelection.id) {
            _loadEmployeeIntoEditor(activeSelection);
          }
          return Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: cardBg,
                  border: Border(bottom: BorderSide(color: borderColor)),
                ),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _selectedEmployeeId = null;
                          _loadedEmployee = null;
                          _hasChanges = false;
                        });
                      },
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('Back to Staff List'),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '/  ${activeSelection.name}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: context.subText,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _buildPermissionEditor(
                  context,
                  activeSelection,
                  cardBg,
                  borderColor,
                  isDark,
                ),
              ),
            ],
          );
        }

        // Default: Staff List (tap any staff member to go inside and edit their access)
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: employees.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final emp = employees[index];
            final isCurrentSession = currentEmp?.id == emp.id;

            return InkWell(
              onTap: () => setState(() => _loadEmployeeIntoEditor(emp)),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isCurrentSession
                        ? AppTheme.primaryGreen.withValues(alpha: 0.45)
                        : borderColor,
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: emp.isAdmin
                          ? Colors.amber.withValues(alpha: 0.2)
                          : AppTheme.primaryGreen.withValues(alpha: 0.15),
                      child: Text(
                        emp.name.isNotEmpty ? emp.name[0].toUpperCase() : 'E',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: emp.isAdmin ? Colors.amber.shade700 : AppTheme.primaryGreen,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                emp.name,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: (emp.isAdmin ? Colors.amber.shade700 : Colors.blueAccent)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  emp.isAdmin ? 'OWNER' : 'STAFF',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: emp.isAdmin ? Colors.amber.shade700 : Colors.blueAccent,
                                  ),
                                ),
                              ),
                              if (isCurrentSession) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'ACTIVE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            emp.isAdmin
                                ? 'Full Access (Owner)'
                                : (emp.status == EmployeeStatus.inactive
                                    ? 'Inactive • Tap to manage access'
                                    : 'Tap to open & edit access permissions'),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: emp.status == EmployeeStatus.inactive
                                  ? Colors.redAccent
                                  : context.subText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!emp.isAdmin && emp.id != null)
                      IconButton(
                        tooltip: 'Delete Staff Account',
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        onPressed: () => _confirmDelete(context, emp),
                      ),
                    const Icon(Icons.chevron_right_rounded, color: AppTheme.primaryGreen),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (widget.embedded) {
      return Container(
        height: 580,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        child: contentView,
      );
    }

    return Scaffold(
      backgroundColor: bgColor,
      body: Column(
        children: [
          // Top Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(bottom: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.admin_panel_settings_rounded, color: AppTheme.primaryGreen, size: 24),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Staff & Access Control',
                      style: GoogleFonts.plusJakartaSans(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Select a staff member to configure their permissions (${selectedBranch?.name ?? 'Main Branch'})',
                      style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.subText),
                    ),
                  ],
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const DesktopSwitchAccountScreen()),
                    );
                  },
                  icon: const Icon(Icons.switch_account_rounded, size: 18),
                  label: const Text('Switch Account'),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AddEmployeeScreen()),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  icon: const Icon(Icons.person_add_rounded, size: 18, color: Colors.white),
                  label: const Text(
                    'Add Staff Member',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),

          // Body
          Expanded(child: contentView),

          // Bottom Branch Switch & Management Bar (inside Staff & Access)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(top: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                const Icon(Icons.storefront_rounded, size: 18, color: AppTheme.primaryGreen),
                const SizedBox(width: 8),
                Text(
                  'Branch:',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: context.subText,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: branches.map((b) {
                        final isActive = b.id == selectedBranch?.id;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(b.name),
                            selected: isActive,
                            selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                            labelStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                              color: isActive ? AppTheme.primaryGreen : null,
                            ),
                            side: BorderSide(
                              color: isActive ? AppTheme.primaryGreen : borderColor,
                            ),
                            onSelected: (_) async {
                              await ref.read(branchProvider.notifier).selectBranch(b);
                              if (mounted) {
                                setState(() {
                                  _selectedEmployeeId = null;
                                  _loadedEmployee = null;
                                });
                              }
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const BranchManagementScreen()),
                    );
                    await ref.read(branchProvider.notifier).refreshBranches();
                  },
                  icon: const Icon(Icons.add_business_rounded, size: 17),
                  label: const Text('Manage Branches'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionEditor(
    BuildContext context,
    Employee emp,
    Color cardBg,
    Color borderColor,
    bool isDark,
  ) {
    if (emp.isAdmin) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: Colors.amber.withValues(alpha: 0.2),
                child: Icon(Icons.verified_user_rounded, size: 32, color: Colors.amber.shade700),
              ),
              const SizedBox(height: 16),
              Text(
                '${emp.name} (Owner)',
                style: GoogleFonts.plusJakartaSans(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'Owner accounts always have full access to all modules, reports, inventory, and settings. Select a staff member on the left to customize their permissions.',
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(fontSize: 13, color: context.subText),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () => _showChangePinDialog(context, emp),
                icon: const Icon(Icons.pin_outlined, size: 18),
                label: const Text('Change Owner PIN'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Staff Profile Header Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.15),
                        child: Text(
                          emp.name.isNotEmpty ? emp.name[0].toUpperCase() : 'S',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              emp.name,
                              style: GoogleFonts.plusJakartaSans(fontSize: 17, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              'Configure what ${emp.name} can view and edit',
                              style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.subText),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            _draftStatus == EmployeeStatus.active ? 'Active' : 'Inactive',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _draftStatus == EmployeeStatus.active
                                  ? AppTheme.primaryGreen
                                  : Colors.redAccent,
                            ),
                          ),
                          Switch(
                            value: _draftStatus == EmployeeStatus.active,
                            activeColor: AppTheme.primaryGreen,
                            onChanged: (val) {
                              setState(() {
                                _draftStatus = val ? EmployeeStatus.active : EmployeeStatus.inactive;
                                _hasChanges = true;
                              });
                            },
                          ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => _showChangePinDialog(context, emp),
                        icon: const Icon(Icons.pin_outlined, size: 16),
                        label: const Text('PIN'),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Delete Staff',
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        onPressed: () => _confirmDelete(context, emp),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Quick Role Presets
                Text(
                  'Quick Role Presets',
                  style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.bold, color: context.subText),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.point_of_sale_rounded, size: 16),
                      label: const Text('Cashier (POS Only)'),
                      onPressed: () => _applyPreset(EmployeePermissions.cashier()),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.inventory_2_outlined, size: 16),
                      label: const Text('Stock Keeper (Inventory)'),
                      onPressed: () => _applyPreset(EmployeePermissions.stockKeeper()),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.manage_accounts_outlined, size: 16),
                      label: const Text('Manager (Almost Full)'),
                      onPressed: () => _applyPreset(EmployeePermissions.manager()),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Permission Groups
                _buildPermissionGroup(
                  title: 'POS & Billing',
                  cardBg: cardBg,
                  borderColor: borderColor,
                  children: [
                    _permTile(
                      title: 'Give Discounts',
                      subtitle: 'Allow applying discounts on bills',
                      value: _draftPermissions.canGiveDiscount,
                      onChanged: (v) => _updatePermissions(
                        _copyPerms(canGiveDiscount: v),
                      ),
                    ),
                    if (_draftPermissions.canGiveDiscount)
                      Padding(
                        padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
                        child: SizedBox(
                          width: 220,
                          child: TextField(
                            controller: _maxDiscountController,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() => _hasChanges = true),
                            decoration: const InputDecoration(
                              labelText: 'Max Discount %',
                              suffixText: '%',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ),
                    _permTile(
                      title: 'Edit Item Price on Bill',
                      subtitle: 'Override product selling price during checkout',
                      value: _draftPermissions.canEditPrice,
                      onChanged: (v) => _updatePermissions(_copyPerms(canEditPrice: v)),
                    ),
                    _permTile(
                      title: 'Process Returns & Refunds',
                      subtitle: 'Handle customer returns and exchanges',
                      value: _draftPermissions.canProcessReturn,
                      onChanged: (v) => _updatePermissions(_copyPerms(canProcessReturn: v)),
                    ),
                    _permTile(
                      title: 'Delete / Void Bills',
                      subtitle: 'Delete or void completed sales invoices',
                      value: _draftPermissions.canDeleteBill,
                      onChanged: (v) => _updatePermissions(_copyPerms(canDeleteBill: v)),
                    ),
                    _permTile(
                      title: 'Cash Drawer (In / Out)',
                      subtitle: 'Open cash drawer and record cash in/out',
                      value: _draftPermissions.canManageCashDrawer,
                      onChanged: (v) => _updatePermissions(_copyPerms(canManageCashDrawer: v)),
                    ),
                    _permTile(
                      title: 'Close Shift (Z-Report)',
                      subtitle: 'Perform end-of-shift closing and view Z-report',
                      value: _draftPermissions.canCloseShift,
                      onChanged: (v) => _updatePermissions(_copyPerms(canCloseShift: v)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                _buildPermissionGroup(
                  title: 'Inventory & Reports',
                  cardBg: cardBg,
                  borderColor: borderColor,
                  children: [
                    _permTile(
                      title: 'Inventory Edit Access',
                      subtitle: 'Add products, edit prices/stock, manage suppliers & batches',
                      value: _draftPermissions.canManageInventory,
                      onChanged: (v) => _updatePermissions(_copyPerms(canManageInventory: v)),
                    ),
                    _permTile(
                      title: 'Sell Out-of-Stock Items',
                      subtitle: 'Allow billing 0-stock items (e.g. sugar/rice) with negative stock',
                      value: _draftPermissions.canSellOutOfStock,
                      onChanged: (v) => _updatePermissions(_copyPerms(canSellOutOfStock: v)),
                    ),
                    _permTile(
                      title: 'View Cost Price & Profit',
                      subtitle: 'Show buy price and profit margins',
                      value: _draftPermissions.canViewCostPrice,
                      onChanged: (v) => _updatePermissions(_copyPerms(canViewCostPrice: v)),
                    ),
                    _permTile(
                      title: 'View Reports & Analytics',
                      subtitle: 'Access dashboard, expenses, timeline & Ask QuickBill',
                      value: _draftPermissions.canViewReports,
                      onChanged: (v) => _updatePermissions(_copyPerms(canViewReports: v)),
                    ),
                    _permTile(
                      title: 'Manage Other Staff',
                      subtitle: 'Create or edit other staff accounts',
                      value: _draftPermissions.canManageEmployees,
                      onChanged: (v) => _updatePermissions(_copyPerms(canManageEmployees: v)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Bottom Save Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(
            color: cardBg,
            border: Border(top: BorderSide(color: borderColor)),
          ),
          child: Row(
            children: [
              Text(
                _hasChanges ? 'Unsaved permission changes for ${emp.name}' : 'All changes saved',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  color: _hasChanges ? Colors.orange : context.subText,
                  fontWeight: _hasChanges ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: (!_hasChanges || _isSaving) ? null : () => _saveChanges(emp),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded, size: 18, color: Colors.white),
                label: Text(
                  _isSaving ? 'Saving...' : 'Save Access Changes',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  EmployeePermissions _copyPerms({
    bool? canGiveDiscount,
    bool? canDeleteBill,
    bool? canViewReports,
    bool? canManageInventory,
    bool? canManageEmployees,
    bool? canProcessReturn,
    bool? canEditPrice,
    bool? canManageCashDrawer,
    bool? canCloseShift,
    bool? canViewCostPrice,
    bool? canSellOutOfStock,
  }) {
    return EmployeePermissions(
      canGiveDiscount: canGiveDiscount ?? _draftPermissions.canGiveDiscount,
      canDeleteBill: canDeleteBill ?? _draftPermissions.canDeleteBill,
      canViewReports: canViewReports ?? _draftPermissions.canViewReports,
      canManageInventory: canManageInventory ?? _draftPermissions.canManageInventory,
      canManageEmployees: canManageEmployees ?? _draftPermissions.canManageEmployees,
      canProcessReturn: canProcessReturn ?? _draftPermissions.canProcessReturn,
      canEditPrice: canEditPrice ?? _draftPermissions.canEditPrice,
      canManageCashDrawer: canManageCashDrawer ?? _draftPermissions.canManageCashDrawer,
      canCloseShift: canCloseShift ?? _draftPermissions.canCloseShift,
      canViewCostPrice: canViewCostPrice ?? _draftPermissions.canViewCostPrice,
      canSellOutOfStock: canSellOutOfStock ?? _draftPermissions.canSellOutOfStock,
      maxDiscountPercent: _draftPermissions.maxDiscountPercent,
    );
  }

  Widget _buildPermissionGroup({
    required String title,
    required Color cardBg,
    required Color borderColor,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Divider(),
          ...children,
        ],
      ),
    );
  }

  Widget _permTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(title, style: GoogleFonts.plusJakartaSans(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: GoogleFonts.plusJakartaSans(fontSize: 11.5, color: context.subText)),
      value: value,
      activeColor: AppTheme.primaryGreen,
      onChanged: onChanged,
      contentPadding: EdgeInsets.zero,
      dense: true,
    );
  }

  Future<void> _showChangePinDialog(BuildContext context, Employee emp) async {
    final pinController = TextEditingController();
    final newPin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Change PIN for ${emp.name}'),
        content: TextField(
          controller: pinController,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'New PIN (4-6 digits)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryGreen),
            onPressed: () {
              final val = pinController.text.trim();
              if (val.length >= 4) Navigator.pop(ctx, val);
            },
            child: const Text('Save PIN', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (newPin != null && newPin.isNotEmpty) {
      final updated = emp.copyWith(
        pin: Employee.hashPin(newPin),
        updatedAt: DateTime.now(),
      );
      await ref.read(employeeListProvider.notifier).updateEmployee(updated);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('PIN updated for ${emp.name}'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    }
  }

  Future<void> _confirmDelete(BuildContext context, Employee emp) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Staff Member'),
        content: Text('Are you sure you want to delete ${emp.name}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && emp.id != null) {
      try {
        await ref.read(employeeListProvider.notifier).deleteEmployee(emp.id!);
        if (mounted) {
          setState(() {
            _selectedEmployeeId = null;
            _loadedEmployee = null;
          });
          ScaffoldMessenger.of(this.context).showSnackBar(
            SnackBar(
              content: Text('${emp.name} deleted.'),
              backgroundColor: AppTheme.primaryGreen,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(this.context).showSnackBar(
            SnackBar(
              content: Text('Delete failed: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }
  }
}
