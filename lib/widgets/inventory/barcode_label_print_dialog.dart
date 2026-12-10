import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/preference_provider.dart';
import '../../services/barcode_label_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../receipt/receipt_widget.dart';

/// Modal dialog for printing scannable Barcode & Shelf Price Tag stickers
/// on either a Thermal Label Roll (50x30mm) or an A4 Sticker Sheet.
class BarcodeLabelPrintDialog extends ConsumerStatefulWidget {
  final Product product;

  const BarcodeLabelPrintDialog({super.key, required this.product});

  static Future<void> show(BuildContext context, Product product) {
    return showDialog<void>(
      context: context,
      builder: (_) => BarcodeLabelPrintDialog(product: product),
    );
  }

  @override
  ConsumerState<BarcodeLabelPrintDialog> createState() =>
      _BarcodeLabelPrintDialogState();
}

class _BarcodeLabelPrintDialogState
    extends ConsumerState<BarcodeLabelPrintDialog> {
  final _copiesCtrl = TextEditingController(text: '5');
  bool _isA4Sheet = false;
  bool _includeExpiry = true;
  bool _isPrinting = false;

  @override
  void dispose() {
    _copiesCtrl.dispose();
    super.dispose();
  }

  int get _copies => (int.tryParse(_copiesCtrl.text.trim()) ?? 1).clamp(1, 200);

  Future<void> _print() async {
    setState(() => _isPrinting = true);
    try {
      final settings = ref.read(settingsProvider);
      await BarcodeLabelService.instance.printBarcodeLabels(
        product: widget.product,
        settings: settings,
        copies: _copies,
        isA4Sheet: _isA4Sheet,
        expiryDate: _includeExpiry ? widget.product.expiryDate : null,
      );
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✓ Sent $_copies barcode label(s) to printer'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Label print failed: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF64748B);
    final p = widget.product;

    return AlertDialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(Icons.qr_code_2_rounded, color: AppTheme.primaryGreen, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.isSi ? 'Barcode Sticker Print කරන්න' : 'Print Barcode Labels',
              style: GoogleFonts.notoSansSinhala(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Live Sticker Preview (exactly what prints!) ──
              Text(
                l10n.isSi
                    ? 'Sticker පෙරදසුන (${_isA4Sheet ? 'A4 Sheet — 24/පිටුව' : 'Thermal 50×30mm'})'
                    : 'Live Sticker Preview (${_isA4Sheet ? 'A4 Sheet — 24/pg' : 'Thermal 50×30mm'})',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? Colors.white12 : const Color(0xFFCBD5E1),
                  ),
                ),
                child: Center(
                  child: Container(
                    width: _isA4Sheet ? 230 : 270,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          ref.watch(settingsProvider).shopName,
                          style: GoogleFonts.inter(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.black54,
                            letterSpacing: 0.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p.sinhalaOrName,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ReceiptBarcodeWidget(
                          data: (p.baseBarcode != null && p.baseBarcode!.trim().isNotEmpty)
                              ? p.baseBarcode!.trim()
                              : 'QB${(p.id ?? 1).toString().padLeft(6, '0')}',
                          width: _isA4Sheet ? 190 : 220,
                          height: 40,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              Formatters.currency(p.price),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: Colors.black,
                              ),
                            ),
                            if (_includeExpiry && p.expiryDate != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                'EXP: ${DateFormat('yy-MM-dd').format(p.expiryDate!)}',
                                style: GoogleFonts.inter(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black87,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            Text(
              l10n.isSi ? 'Sticker ප්‍රමාණය' : 'Number of Labels',
              style: GoogleFonts.notoSansSinhala(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [1, 5, 10, 24, 50].map((n) {
                return ChoiceChip(
                  label: Text('$n'),
                  selected: _copies == n,
                  onSelected: (_) => setState(() => _copiesCtrl.text = '$n'),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _copiesCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              style: TextStyle(color: textPrimary),
              decoration: InputDecoration(
                labelText: l10n.isSi ? 'වෙනත් ගණනක් (1 - 200)' : 'Custom Copies (1 - 200)',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: false,
                  label: Text('Thermal Sticker'),
                  icon: Icon(Icons.label_outline_rounded, size: 16),
                ),
                ButtonSegment(
                  value: true,
                  label: Text('A4 Sheet (24/pg)'),
                  icon: Icon(Icons.grid_view_rounded, size: 16),
                ),
              ],
              selected: {_isA4Sheet},
              onSelectionChanged: (s) => setState(() => _isA4Sheet = s.first),
            ),
              if (p.expiryDate != null) ...[
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _includeExpiry,
                  onChanged: (v) => setState(() => _includeExpiry = v ?? true),
                  title: Text(
                    l10n.isSi ? 'Expiry දිනයත් print කරන්න' : 'Include Expiry Date on Label',
                    style: TextStyle(fontSize: 13, color: textPrimary),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _isPrinting ? null : _print,
          icon: _isPrinting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.print_rounded, size: 16),
          label: Text(l10n.isSi ? 'Print ($_copies)' : 'Print $_copies Labels'),
        ),
      ],
    );
  }
}
