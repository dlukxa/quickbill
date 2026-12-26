import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/employee.dart';
import '../../providers/employee_provider.dart';
import '../../providers/branch_provider.dart';
import '../../widgets/app_card.dart';
import '../../widgets/gradient_button.dart';
import '../../widgets/animate_in.dart';

class AddEmployeeScreen extends ConsumerStatefulWidget {
  final Employee? employee;
  const AddEmployeeScreen({super.key, this.employee});

  @override
  ConsumerState<AddEmployeeScreen> createState() => _AddEmployeeScreenState();
}

class _AddEmployeeScreenState extends ConsumerState<AddEmployeeScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _pinController;
  late TextEditingController _discountController;
  bool _obscurePin = true;
  late String _role;
  late int _branchId;
  late bool _canGiveDiscount;
  late bool _canDeleteBill;
  late bool _canViewReports;
  late bool _canManageInventory;
  late bool _canManageEmployees;
  late bool _canProcessReturn;
  late bool _canEditPrice;
  late bool _canManageCashDrawer;
  late bool _canCloseShift;
  late bool _canViewCostPrice;
  late bool _canSellOutOfStock;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final emp = widget.employee;
    _nameController = TextEditingController(text: emp?.name ?? '');
    _pinController = TextEditingController();
    _discountController = TextEditingController(
      text: (emp?.rawPermissions.maxDiscountPercent ?? 5.0).toString(),
    );
    _role = emp?.rawRole.name ?? 'staff';
    _branchId = emp?.branchId ?? ref.read(branchProvider).selectedBranch?.id ?? 1;
    
    _canGiveDiscount = emp?.rawPermissions.canGiveDiscount ?? true;
    _canDeleteBill = emp?.rawPermissions.canDeleteBill ?? false;
    _canViewReports = emp?.rawPermissions.canViewReports ?? false;
    _canManageInventory = emp?.rawPermissions.canManageInventory ?? false;
    _canManageEmployees = emp?.rawPermissions.canManageEmployees ?? false;
    _canProcessReturn = emp?.rawPermissions.canProcessReturn ?? false;
    _canEditPrice = emp?.rawPermissions.canEditPrice ?? false;
    _canManageCashDrawer = emp?.rawPermissions.canManageCashDrawer ?? false;
    _canCloseShift = emp?.rawPermissions.canCloseShift ?? false;
    _canViewCostPrice = emp?.rawPermissions.canViewCostPrice ?? false;
    _canSellOutOfStock = emp?.rawPermissions.canSellOutOfStock ?? false;
  }

  void _applyPreset(EmployeePermissions preset) {
    setState(() {
      _canGiveDiscount = preset.canGiveDiscount;
      _canDeleteBill = preset.canDeleteBill;
      _canViewReports = preset.canViewReports;
      _canManageInventory = preset.canManageInventory;
      _canManageEmployees = preset.canManageEmployees;
      _canProcessReturn = preset.canProcessReturn;
      _canEditPrice = preset.canEditPrice;
      _canManageCashDrawer = preset.canManageCashDrawer;
      _canCloseShift = preset.canCloseShift;
      _canViewCostPrice = preset.canViewCostPrice;
      _canSellOutOfStock = preset.canSellOutOfStock;
      _discountController.text = preset.maxDiscountPercent.toString();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _pinController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    
    setState(() => _isSaving = true);
    
    try {
      final newPermissions = EmployeePermissions(
        canGiveDiscount: _canGiveDiscount,
        canDeleteBill: _canDeleteBill,
        canViewReports: _canViewReports,
        canManageInventory: _canManageInventory,
        canManageEmployees: _canManageEmployees,
        canProcessReturn: _canProcessReturn,
        canEditPrice: _canEditPrice,
        canManageCashDrawer: _canManageCashDrawer,
        canCloseShift: _canCloseShift,
        canViewCostPrice: _canViewCostPrice,
        canSellOutOfStock: _canSellOutOfStock,
        maxDiscountPercent: double.tryParse(_discountController.text) ?? 5.0,
      );

      final enteredPin = _pinController.text.trim();

      if (widget.employee == null) {
        final newEmployee = Employee(
          name: _nameController.text.trim(),
          pin: Employee.hashPin(enteredPin),
          branchId: _branchId,
          role: EmployeeRole.values.firstWhere((e) => e.name == _role, orElse: () => EmployeeRole.staff),
          permissions: newPermissions,
          status: EmployeeStatus.active,
        );
        await ref.read(employeeListProvider.notifier).addEmployee(newEmployee);
      } else {
        final updatedEmployee = widget.employee!.copyWith(
          name: _nameController.text.trim(),
          pin: enteredPin.isNotEmpty ? Employee.hashPin(enteredPin) : widget.employee!.pin,
          branchId: _branchId,
          role: EmployeeRole.values.firstWhere((e) => e.name == _role, orElse: () => EmployeeRole.staff),
          permissions: newPermissions,
          updatedAt: DateTime.now(),
        );
        await ref.read(employeeListProvider.notifier).updateEmployee(updatedEmployee);
      }
      
      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.employee == null ? 'Employee added successfully' : 'Employee updated successfully'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppTheme.errorRed),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.employee != null;
    final branchState = ref.watch(branchProvider);
    final branches = branchState.branches;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit ? 'Edit Employee' : 'Add New Employee',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimateIn(
                child: AppCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Basic Information',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: context.onSurface,
                        ),
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _nameController,
                        style: GoogleFonts.plusJakartaSans(),
                        decoration: const InputDecoration(
                          labelText: 'Full Name',
                          hintText: 'Enter employee full name',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (value) => value == null || value.trim().isEmpty ? 'Please enter a name' : null,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _pinController,
                        obscureText: _obscurePin,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        style: GoogleFonts.plusJakartaSans(letterSpacing: 3, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          labelText: isEdit ? 'New Login PIN (optional)' : 'Login PIN (4-6 digits)',
                          hintText: isEdit ? 'Leave blank to keep existing PIN' : 'Enter 4-6 digit secret PIN',
                          counterText: '',
                          prefixIcon: const Icon(Icons.pin_outlined),
                          suffixIcon: IconButton(
                            icon: Icon(_obscurePin ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _obscurePin = !_obscurePin),
                          ),
                        ),
                        validator: (value) {
                          final trimmed = (value ?? '').trim();
                          if (!isEdit && trimmed.isEmpty) {
                            return 'Please set a 4-6 digit login PIN';
                          }
                          if (trimmed.isNotEmpty && !RegExp(r'^\d{4,6}$').hasMatch(trimmed)) {
                            return 'PIN must be 4 to 6 digits';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),
                      DropdownButtonFormField<String>(
                        value: _role,
                        style: GoogleFonts.plusJakartaSans(color: context.onSurface),
                        decoration: const InputDecoration(
                          labelText: 'Position / Role',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'owner', child: Text('Owner (Full Access)')),
                          DropdownMenuItem(value: 'staff', child: Text('Staff (Sales & POS)')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _role = val);
                        },
                      ),
                      if (branches.length > 1) ...[
                        const SizedBox(height: 20),
                        DropdownButtonFormField<int>(
                          value: _branchId,
                          style: GoogleFonts.plusJakartaSans(color: context.onSurface),
                          decoration: const InputDecoration(
                            labelText: 'Assigned Branch',
                            prefixIcon: Icon(Icons.storefront_outlined),
                          ),
                          items: branches.map((b) => DropdownMenuItem<int>(
                            value: b.id,
                            child: Text(b.name),
                          )).toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _branchId = val);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              if (_role == 'staff')
                AnimateIn(
                  delay: const Duration(milliseconds: 100),
                  child: AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.security, color: AppTheme.primaryGreen, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              'Permissions',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: context.onSurface,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ActionChip(
                              avatar: const Icon(Icons.point_of_sale, size: 16),
                              label: const Text('Cashier'),
                              onPressed: () => _applyPreset(EmployeePermissions.cashier()),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.inventory_2_outlined, size: 16),
                              label: const Text('Stock Keeper'),
                              onPressed: () => _applyPreset(EmployeePermissions.stockKeeper()),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.manage_accounts_outlined, size: 16),
                              label: const Text('Manager'),
                              onPressed: () => _applyPreset(EmployeePermissions.manager()),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(),
                        _buildPermissionSwitch(
                          title: 'Give Discounts',
                          subtitle: 'Can apply custom discounts to cart items',
                          value: _canGiveDiscount,
                          onChanged: (val) => setState(() => _canGiveDiscount = val),
                        ),
                        if (_canGiveDiscount)
                          Padding(
                            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
                            child: TextFormField(
                              controller: _discountController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: GoogleFonts.plusJakartaSans(),
                              decoration: const InputDecoration(
                                labelText: 'Maximum Allowed Discount %',
                                suffixText: '%',
                                isDense: true,
                              ),
                            ),
                          ),
                        _buildPermissionSwitch(
                          title: 'View Reports',
                          subtitle: 'Access to sales and performance metrics',
                          value: _canViewReports,
                          onChanged: (val) => setState(() => _canViewReports = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Manage Inventory',
                          subtitle: 'Can add products and update stock levels',
                          value: _canManageInventory,
                          onChanged: (val) => setState(() => _canManageInventory = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'View Cost Price & Profit',
                          subtitle: 'Can see buy prices and profit margins',
                          value: _canViewCostPrice,
                          onChanged: (val) => setState(() => _canViewCostPrice = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Edit Item Price on Bill',
                          subtitle: 'Can manually override selling price at checkout',
                          value: _canEditPrice,
                          onChanged: (val) => setState(() => _canEditPrice = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Process Returns & Refunds',
                          subtitle: 'Can process customer returns and exchanges',
                          value: _canProcessReturn,
                          onChanged: (val) => setState(() => _canProcessReturn = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Sell Out-of-Stock Items',
                          subtitle: 'Can bill 0-stock items (e.g. sugar/rice) with negative stock',
                          value: _canSellOutOfStock,
                          onChanged: (val) => setState(() => _canSellOutOfStock = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Cash Drawer (In / Out)',
                          subtitle: 'Can open drawer and record cash in/out',
                          value: _canManageCashDrawer,
                          onChanged: (val) => setState(() => _canManageCashDrawer = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Close Shift (Z-Report)',
                          subtitle: 'Can close daily shift and view Z-report',
                          value: _canCloseShift,
                          onChanged: (val) => setState(() => _canCloseShift = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Delete Bills',
                          subtitle: 'Can void or delete completed bills',
                          value: _canDeleteBill,
                          onChanged: (val) => setState(() => _canDeleteBill = val),
                        ),
                        _buildPermissionSwitch(
                          title: 'Manage Staff',
                          subtitle: 'Can create and edit other employee accounts',
                          value: _canManageEmployees,
                          onChanged: (val) => setState(() => _canManageEmployees = val),
                        ),
                      ],
                    ),
                  ),
                ),
              
              const SizedBox(height: 32),
              GradientButton(
                onPressed: _isSaving ? null : _save,
                child: _isSaving
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white))
                    : Text(
                        isEdit ? 'Save Changes' : 'Create Employee Profile',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
                      ),
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPermissionSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(title, style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: GoogleFonts.plusJakartaSans(fontSize: 12, color: context.subText)),
      value: value,
      activeColor: AppTheme.primaryGreen,
      onChanged: onChanged,
      contentPadding: EdgeInsets.zero,
    );
  }
}
