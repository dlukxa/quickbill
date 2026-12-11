import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/theme.dart';
import '../models/cart_item.dart';
import '../providers/cart_provider.dart';
import '../providers/employee_provider.dart';
import '../providers/preference_provider.dart';
import '../services/smart_intelligence_service.dart';
import '../utils/formatters.dart';
import '../utils/pos_l10n.dart';
import '../utils/region_utils.dart';

enum DiscountInputMode { percentage, fixedAmount }

/// Dedicated dialog for adding, modifying, or clearing a product's discount in the cart.
class CartItemDiscountDialog extends ConsumerStatefulWidget {
  final CartItem item;
  final int itemIndex;
  final bool isDark;

  const CartItemDiscountDialog({
    super.key,
    required this.item,
    required this.itemIndex,
    this.isDark = true,
  });

  static Future<void> show(
    BuildContext context, {
    required CartItem item,
    required int index,
    bool isDark = true,
  }) {
    return showDialog(
      context: context,
      builder: (context) => CartItemDiscountDialog(
        item: item,
        itemIndex: index,
        isDark: isDark,
      ),
    );
  }

  @override
  ConsumerState<CartItemDiscountDialog> createState() => _CartItemDiscountDialogState();
}

class _CartItemDiscountDialogState extends ConsumerState<CartItemDiscountDialog> {
  late TextEditingController _controller;
  DiscountInputMode _mode = DiscountInputMode.fixedAmount;
  bool _perUnit = false; // false = Total for all items; true = Per 1 unit (multiplied by pricingQuantity)
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    final subtotal = item.subtotal;

    // Restore exact previous discount mode (Per-Unit Rs., Percentage %, or Total Rs.)
    if (item.perUnitDiscount != null && item.perUnitDiscount! > 0) {
      _mode = DiscountInputMode.fixedAmount;
      _perUnit = true;
      final v = item.perUnitDiscount!;
      _controller = TextEditingController(
        text: v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2),
      );
    } else if (item.appliedDiscountPercent != null && item.appliedDiscountPercent! > 0) {
      _mode = DiscountInputMode.percentage;
      _perUnit = false;
      final pct = item.appliedDiscountPercent!;
      _controller = TextEditingController(
        text: pct == pct.roundToDouble() ? pct.toInt().toString() : pct.toStringAsFixed(1),
      );
    } else {
      _mode = DiscountInputMode.fixedAmount;
      _perUnit = false;
      if (item.discount > 0 && subtotal > 0) {
        _controller = TextEditingController(
          text: item.discount == item.discount.roundToDouble()
              ? item.discount.toInt().toString()
              : item.discount.toStringAsFixed(2),
        );
      } else {
        _controller = TextEditingController();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _enteredValue => double.tryParse(_controller.text.trim()) ?? 0.0;

  double get _calculatedDiscount {
    final subtotal = widget.item.subtotal;
    if (_mode == DiscountInputMode.percentage) {
      final pct = _enteredValue.clamp(0.0, 100.0);
      return ((subtotal * (pct / 100.0)) * 100).round() / 100;
    } else {
      final raw = _perUnit
          ? (_enteredValue * widget.item.pricingQuantity)
          : _enteredValue;
      return ((raw * 100).round() / 100).clamp(0.0, subtotal);
    }
  }

  double get _calculatedPercent {
    final subtotal = widget.item.subtotal;
    if (subtotal <= 0) return 0.0;
    return ((_calculatedDiscount / subtotal) * 100).clamp(0.0, 100.0);
  }

  double get _netLineTotal {
    final subtotal = widget.item.subtotal;
    return (subtotal - _calculatedDiscount).clamp(0.0, double.infinity);
  }

  void _switchMode(DiscountInputMode newMode) {
    if (_mode == newMode) return;
    setState(() {
      final currentDisc = _calculatedDiscount;
      _mode = newMode;
      if (newMode == DiscountInputMode.percentage) {
        final pct = widget.item.subtotal > 0 ? (currentDisc / widget.item.subtotal) * 100 : 0.0;
        _controller.text = pct > 0
            ? (pct == pct.round() ? pct.toInt().toString() : pct.toStringAsFixed(1))
            : '';
      } else {
        final displayVal = _perUnit && widget.item.pricingQuantity > 0
            ? (currentDisc / widget.item.pricingQuantity)
            : currentDisc;
        _controller.text = displayVal > 0
            ? (displayVal == displayVal.roundToDouble()
                ? displayVal.toInt().toString()
                : displayVal.toStringAsFixed(2))
            : '';
      }
      _errorMessage = null;
    });
  }

  void _applyPresetPercent(double pct) {
    setState(() {
      _mode = DiscountInputMode.percentage;
      _controller.text = pct == pct.round() ? pct.toInt().toString() : pct.toString();
      _errorMessage = null;
    });
  }

  void _clearDiscount() {
    setState(() {
      _controller.text = '';
      _errorMessage = null;
    });
    ref.read(cartProvider.notifier).updateItemDiscount(
          discount: 0.0,
          index: widget.itemIndex,
        );
    Navigator.pop(context);
  }

  void _confirm() {
    final subtotal = widget.item.subtotal;
    final discount = _calculatedDiscount;
    final permissions = ref.read(currentEmployeeProvider).value?.permissions;

    if (permissions != null && !permissions.canGiveDiscount && discount > 0) {
      setState(() => _errorMessage = 'Access denied: You do not have permission to give discounts.');
      return;
    }

    if (permissions != null && permissions.canGiveDiscount && discount > 0) {
      final maxPct = permissions.maxDiscountPercent;
      final actualPct = subtotal > 0 ? (discount / subtotal) * 100 : 0.0;
      if (actualPct > maxPct + 0.01) {
        setState(() => _errorMessage = 'Discount exceeds maximum allowed limit (${maxPct.toStringAsFixed(0)}%).');
        return;
      }
    }

    if (discount < 0 || discount > subtotal) {
      setState(() => _errorMessage = 'Discount cannot be greater than line subtotal.');
      return;
    }

    final double? perUnit =
        (_mode == DiscountInputMode.fixedAmount && _perUnit && _enteredValue > 0)
            ? _enteredValue
            : null;
    final double? pct =
        (_mode == DiscountInputMode.percentage && _enteredValue > 0)
            ? _enteredValue.clamp(0.0, 100.0)
            : null;

    ref.read(cartProvider.notifier).updateItemDiscount(
          discount: discount,
          perUnitDiscount: perUnit,
          discountPercent: pct,
          index: widget.itemIndex,
        );

    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final dialogBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark ? Colors.white60 : const Color(0xFF64748B);
    final item = widget.item;
    final permissions = ref.watch(currentEmployeeProvider).value?.permissions;

    return Dialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        width: 440,
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: isDark ? 0.4 : 0.3),
                    ),
                  ),
                  child: const Icon(
                    Icons.local_offer_rounded,
                    color: Colors.amber,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.itemName,
                        style: GoogleFonts.notoSansSinhala(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Subtotal: ${Formatters.currency(item.subtotal)} • ${item.formattedQuantity}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: subColor,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: subColor, size: 20),
                  onPressed: () => Navigator.pop(context),
                  tooltip: 'Close',
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Mode Selector: [Currency Amount] (default) or [% Percentage]
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildModeTab(
                      label: 'Amount (${globalAppRegion.currencySymbol})',
                      icon: Icons.payments_outlined,
                      isActive: _mode == DiscountInputMode.fixedAmount,
                      onTap: () => _switchMode(DiscountInputMode.fixedAmount),
                    ),
                  ),
                  Expanded(
                    child: _buildModeTab(
                      label: 'Percentage (%)',
                      icon: Icons.percent_rounded,
                      isActive: _mode == DiscountInputMode.percentage,
                      onTap: () => _switchMode(DiscountInputMode.percentage),
                    ),
                  ),
                ],
              ),
            ),

            // Per-Unit vs Total Scope Toggle (when in Amount mode)
            if (_mode == DiscountInputMode.fixedAmount) ...[
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
                  final pQty = item.pricingQuantity;
                  final qtyStr = pQty == pQty.roundToDouble()
                      ? pQty.toInt().toString()
                      : pQty.toStringAsFixed(2);
                  final unitLbl = item.sellingMode == 'pack'
                      ? (item.selectedUnit ?? 'pack')
                      : item.productBaseUnit;
                  return Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(
                              l10n.isSi ? 'ඔක්කොටම මේ ගාණ (Total)' : 'Total for All',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          selected: !_perUnit,
                          selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.2),
                          onSelected: (_) => setState(() {
                            _perUnit = false;
                            _errorMessage = null;
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(
                              l10n.isSi
                                  ? 'එකකට (× $qtyStr $unitLbl)'
                                  : 'Per 1 $unitLbl (× $qtyStr)',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          selected: _perUnit,
                          selectedColor: Colors.amber.withValues(alpha: 0.22),
                          onSelected: (_) => setState(() {
                            _perUnit = true;
                            _errorMessage = null;
                          }),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 14),

            // Quick Preset Percentage Chips
            Text(
              'Quick Presets',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: subColor,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildPresetChip('5%', 5),
                _buildPresetChip('10%', 10),
                _buildPresetChip('15%', 15),
                _buildPresetChip('20%', 20),
                _buildPresetChip('25%', 25),
                _buildPresetChip('50%', 50),
                if (item.discount > 0 || _enteredValue > 0)
                  InkWell(
                    onTap: () => setState(() {
                      _controller.text = '';
                      _errorMessage = null;
                    }),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.clear_rounded, size: 12, color: Colors.redAccent),
                          const SizedBox(width: 4),
                          Text(
                            'Clear',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.redAccent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // Numeric Input Field
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
              decoration: InputDecoration(
                labelText: _mode == DiscountInputMode.percentage
                    ? 'Discount Percentage'
                    : (_perUnit
                        ? 'Discount Per 1 ${item.sellingMode == 'pack' ? (item.selectedUnit ?? 'pack') : item.productBaseUnit}'
                        : 'Total Discount Amount'),
                hintText: _mode == DiscountInputMode.percentage ? 'e.g. 10' : '0.00',
                prefixIcon: Icon(
                  _mode == DiscountInputMode.percentage ? Icons.percent_rounded : Icons.local_offer_outlined,
                  size: 18,
                  color: Colors.amber,
                ),
                suffixText: _mode == DiscountInputMode.percentage ? '%' : globalAppRegion.currencySymbol,
                helperText: (_mode == DiscountInputMode.fixedAmount && _perUnit && _enteredValue > 0)
                    ? '${Formatters.currency(_enteredValue)} × ${item.pricingQuantity == item.pricingQuantity.roundToDouble() ? item.pricingQuantity.toInt() : item.pricingQuantity} = -${Formatters.currency(_calculatedDiscount)}'
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              ),
              onChanged: (_) => setState(() => _errorMessage = null),
              onFieldSubmitted: (_) => _confirm(),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.error_outline, size: 14, color: AppTheme.errorRed),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: GoogleFonts.inter(fontSize: 11, color: AppTheme.errorRed, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ],

            if (permissions != null && permissions.canGiveDiscount && permissions.maxDiscountPercent < 100) ...[
              const SizedBox(height: 6),
              Text(
                'Max allowed cashier discount: ${permissions.maxDiscountPercent.toStringAsFixed(0)}%',
                style: GoogleFonts.inter(fontSize: 11, color: subColor),
              ),
            ],

            const SizedBox(height: 18),

            // Live Calculation Box
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _calculatedDiscount > 0
                      ? AppTheme.primaryGreen.withValues(alpha: 0.4)
                      : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Item Gross Subtotal:', style: GoogleFonts.inter(fontSize: 12, color: subColor)),
                      Text(
                        Formatters.currency(item.subtotal),
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: textColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Discount Applied:', style: GoogleFonts.inter(fontSize: 12, color: subColor)),
                      Text(
                        _calculatedDiscount > 0
                            ? '-${Formatters.currency(_calculatedDiscount)} (${_calculatedPercent.toStringAsFixed(_calculatedPercent == _calculatedPercent.round() ? 0 : 1)}%)'
                            : Formatters.currency(0.0),
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _calculatedDiscount > 0 ? Colors.amber : subColor,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'New Line Total:',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                        ),
                      ),
                      Text(
                        Formatters.currency(_netLineTotal),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // #3 Smart Margin & Loss Guard Warning
            Builder(
              builder: (_) {
                final guard = SmartIntelligenceService.evaluateCartDiscount(
                  lineSubtotal: item.subtotal,
                  discountAmount: _calculatedDiscount,
                  pricingQuantity: item.pricingQuantity,
                  unitCostPrice: item.product?.costPrice,
                );
                if (!guard.hasWarning) return const SizedBox.shrink();
                final warnColor = guard.isCritical ? Colors.redAccent : Colors.orange;
                final isSi = ref.watch(settingsProvider).languageCode == 'si';
                return Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: warnColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: warnColor.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        guard.isCritical
                            ? Icons.warning_amber_rounded
                            : Icons.info_outline_rounded,
                        color: warnColor,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isSi ? guard.titleSi : guard.titleEn,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: warnColor,
                              ),
                            ),
                            Text(
                              isSi ? guard.detailSi : guard.detailEn,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 11.5,
                                color: textColor.withValues(alpha: 0.9),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 20),

            // Actions
            Row(
              children: [
                if (item.discount > 0)
                  TextButton.icon(
                    onPressed: _clearDiscount,
                    icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                    label: Text(
                      'Remove',
                      style: GoogleFonts.plusJakartaSans(color: Colors.redAccent, fontWeight: FontWeight.w600),
                    ),
                  ),
                const Spacer(),
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text('Cancel', style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _confirm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text(
                    'Apply Discount',
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeTab({
    required String label,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final isDark = widget.isDark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isActive ? (isDark ? const Color(0xFF334155) : Colors.white) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  )
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isActive ? Colors.amber : (isDark ? Colors.white60 : const Color(0xFF64748B)),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                color: isActive
                    ? (isDark ? Colors.white : const Color(0xFF0F172A))
                    : (isDark ? Colors.white60 : const Color(0xFF64748B)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPresetChip(String label, double pct) {
    final currentPct = _calculatedPercent;
    final isSelected = (currentPct - pct).abs() < 0.1 && _calculatedDiscount > 0;
    return InkWell(
      onTap: () => _applyPresetPercent(pct),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.amber
              : (widget.isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? Colors.amber : (widget.isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
            color: isSelected ? Colors.black : (widget.isDark ? Colors.white : const Color(0xFF334155)),
          ),
        ),
      ),
    );
  }
}
