import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../utils/pos_l10n.dart';

/// Dialog for configuring global Minimum Stock Alert threshold and applying it
/// to all active products in one click.
class MinStockSettingsDialog extends ConsumerStatefulWidget {
  final int lowStockCount;
  final VoidCallback? onViewLowStock;

  const MinStockSettingsDialog({
    super.key,
    this.lowStockCount = 0,
    this.onViewLowStock,
  });

  static Future<void> show(
    BuildContext context, {
    int lowStockCount = 0,
    VoidCallback? onViewLowStock,
  }) {
    return showDialog(
      context: context,
      builder: (_) => MinStockSettingsDialog(
        lowStockCount: lowStockCount,
        onViewLowStock: onViewLowStock,
      ),
    );
  }

  @override
  ConsumerState<MinStockSettingsDialog> createState() =>
      _MinStockSettingsDialogState();
}

class _MinStockSettingsDialogState
    extends ConsumerState<MinStockSettingsDialog> {
  late TextEditingController _ctrl;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final threshold = ref.read(settingsProvider).lowStockThreshold;
    _ctrl = TextEditingController(text: threshold.toString());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double? _parseThreshold() {
    final val = double.tryParse(_ctrl.text.trim());
    if (val == null || val < 0) {
      setState(() => _error = 'Enter a valid non-negative number');
      return null;
    }
    setState(() => _error = null);
    return val;
  }

  Future<void> _saveDefaultOnly() async {
    final val = _parseThreshold();
    if (val == null) return;
    setState(() => _isSaving = true);
    try {
      await ref
          .read(settingsProvider.notifier)
          .updateLowStockThreshold(val.round());
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Default Minimum Stock Alert saved (${val.toStringAsFixed(val == val.roundToDouble() ? 0 : 1)})',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _applyToAllProducts() async {
    final val = _parseThreshold();
    if (val == null) return;
    setState(() => _isSaving = true);
    try {
      final branchId = ref.read(currentBranchIdProvider);
      await ref
          .read(settingsProvider.notifier)
          .updateLowStockThreshold(val.round());
      final updatedCount = await DatabaseService.instance
          .applyMinStockToAllProducts(val, branchId: branchId);
      ref.invalidate(productsProvider);
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.primaryGreen,
            content: Text(
              'Applied Minimum Stock Alert (${val.toStringAsFixed(val == val.roundToDouble() ? 0 : 1)}) to $updatedCount products',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to update: $e';
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.notifications_active_rounded,
              color: Color(0xFFF59E0B),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  posL10n.minStockDialogTitle,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: textPrimary,
                  ),
                ),
                Text(
                  posL10n.minStockDialogSub,
                  style: GoogleFonts.inter(fontSize: 12, color: textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.lowStockCount > 0) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFF59E0B),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        posL10n.minStockLowBanner(widget.lowStockCount),
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFFFCD34D)
                              : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                    if (widget.onViewLowStock != null)
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onViewLowStock!();
                        },
                        child: Text(posL10n.viewBtnLabel),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _ctrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: posL10n.minStockFieldLabel,
                hintText: '10',
                errorText: _error,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                prefixIcon: const Icon(Icons.inventory_2_outlined, size: 18),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final preset in const ['5', '10', '15', '20', '50'])
                  ActionChip(
                    label: Text(preset),
                    onPressed: () => setState(() {
                      _ctrl.text = preset;
                      _error = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              posL10n.minStockExplanation,
              style: GoogleFonts.inter(fontSize: 12, color: textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: Text(posL10n.cancel),
        ),
        OutlinedButton(
          onPressed: _isSaving ? null : _saveDefaultOnly,
          child: Text(posL10n.saveDefaultOnlyBtn),
        ),
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _applyToAllProducts,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          icon: _isSaving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.done_all_rounded, size: 16),
          label: Text(posL10n.applyToAllProductsBtn),
        ),
      ],
    );
  }
}
