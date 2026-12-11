import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/cash_drawer_log_service.dart';
import '../../services/database_service.dart';
import '../../services/printing_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// End-of-Day Shift Close & Cash Drawer Counting (Z-Report) Dialog.
/// Compares Expected Drawer Cash (`Opening Float + Cash Sales + Credit Collected - Expenses - Refunds`)
/// against the cashier's Actual Counted Cash, highlights any shortage/excess, and prints a thermal Z-Report.
class ShiftCloseZReportDialog extends ConsumerStatefulWidget {
  const ShiftCloseZReportDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const ShiftCloseZReportDialog(),
    );
  }

  @override
  ConsumerState<ShiftCloseZReportDialog> createState() =>
      _ShiftCloseZReportDialogState();
}

class _ShiftCloseZReportDialogState
    extends ConsumerState<ShiftCloseZReportDialog> {
  static const String _prefFloatAmount = 'shift_opening_float_amount';
  static const String _prefFloatDate = 'shift_opening_float_date';
  static const String _prefOwnerWhatsapp = 'owner_whatsapp_phone';

  final _openingFloatCtrl = TextEditingController(text: '0');
  final _actualCashCtrl = TextEditingController();

  bool _isLoading = true;
  bool _isPrinting = false;
  Map<String, dynamic> _pulse = const {};
  double _cashIn = 0.0;
  double _cashOut = 0.0;

  double get _openingFloat =>
      double.tryParse(_openingFloatCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
  double get _actualCash =>
      double.tryParse(_actualCashCtrl.text.replaceAll(',', '').trim()) ?? 0.0;

  double get _cashSales => (_pulse['today_cash_sales'] as num?)?.toDouble() ?? 0.0;
  double get _cardSales => (_pulse['today_card_sales'] as num?)?.toDouble() ?? 0.0;
  double get _creditSales => (_pulse['today_credit_sales'] as num?)?.toDouble() ?? 0.0;
  double get _creditCollected =>
      (_pulse['today_credit_collected'] as num?)?.toDouble() ?? 0.0;
  double get _expenses => (_pulse['today_expenses'] as num?)?.toDouble() ?? 0.0;
  double get _refunds => (_pulse['today_refunds'] as num?)?.toDouble() ?? 0.0;

  double get _expectedDrawerCash =>
      _openingFloat +
      _cashSales +
      _creditCollected +
      _cashIn -
      _cashOut -
      _expenses -
      _refunds;
  double get _variance => _actualCash - _expectedDrawerCash;

  @override
  void initState() {
    super.initState();
    _loadShiftData();
  }

  @override
  void dispose() {
    _openingFloatCtrl.dispose();
    _actualCashCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadShiftData() async {
    final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
    final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    final savedDate = prefs.getString(_prefFloatDate);
    final savedFloat =
        (savedDate == todayKey) ? (prefs.getDouble(_prefFloatAmount) ?? 0.0) : 0.0;

    final pulse = await DatabaseService.instance.getShopDashboardPulse(branchId);
    final drawerTotals = await CashDrawerLogService.instance.getTodayTotals(branchId);
    if (!mounted) return;
    setState(() {
      _openingFloatCtrl.text = savedFloat > 0 ? savedFloat.toStringAsFixed(0) : '0';
      _pulse = pulse;
      _cashIn = drawerTotals.cashIn;
      _cashOut = drawerTotals.cashOut;
      _isLoading = false;
    });
  }

  Future<void> _sendOwnerWhatsAppSummary() async {
    final settings = ref.read(settingsProvider);
    final prefs = await SharedPreferences.getInstance();
    String savedPhone = prefs.getString(_prefOwnerWhatsapp) ?? settings.shopPhone;

    if (!mounted) return;
    final phoneCtrl = TextEditingController(text: savedPhone);
    final confirmedPhone = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          settings.languageCode == 'si'
              ? 'මුදලාලිගේ WhatsApp අංකය'
              : 'Owner WhatsApp Number',
        ),
        content: TextField(
          controller: phoneCtrl,
          keyboardType: TextInputType.phone,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'WhatsApp Number (e.g. 0771234567)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: const Text('Send WhatsApp'),
            onPressed: () => Navigator.pop(ctx, phoneCtrl.text.trim()),
          ),
        ],
      ),
    );
    phoneCtrl.dispose();
    if (confirmedPhone == null) return;

    await prefs.setString(_prefOwnerWhatsapp, confirmedPhone);
    String digits = confirmedPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('0') && digits.length == 10) {
      digits = '94${digits.substring(1)}';
    }

    final dateStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final totalSales = _cashSales + _cardSales + _creditSales;
    final msg = StringBuffer()
      ..writeln('📊 *${settings.shopName} — Daily Z-Report*')
      ..writeln('📅 $dateStr')
      ..writeln('────────────────────')
      ..writeln('💰 Total Sales: ${Formatters.currency(totalSales)}')
      ..writeln('  • Cash: ${Formatters.currency(_cashSales)}')
      ..writeln('  • Card: ${Formatters.currency(_cardSales)}')
      ..writeln('  • Credit: ${Formatters.currency(_creditSales)}')
      ..writeln('────────────────────')
      ..writeln('Opening Float: ${Formatters.currency(_openingFloat)}')
      ..writeln('Credit Collected (+): ${Formatters.currency(_creditCollected)}')
      ..writeln('Drawer Cash In (+): ${Formatters.currency(_cashIn)}')
      ..writeln('Drawer Cash Out (-): ${Formatters.currency(_cashOut)}')
      ..writeln('Expenses (-): ${Formatters.currency(_expenses)}')
      ..writeln('Refunds (-): ${Formatters.currency(_refunds)}')
      ..writeln('────────────────────')
      ..writeln('✅ *Expected Cash: ${Formatters.currency(_expectedDrawerCash)}*');
    if (_actualCashCtrl.text.trim().isNotEmpty) {
      msg.writeln('💵 *Actual Counted: ${Formatters.currency(_actualCash)}*');
      msg.writeln(
        '${_variance.abs() <= 0.01 ? '✅ Balanced' : (_variance > 0 ? '📈 Excess: +${Formatters.currency(_variance)}' : '⚠️ Shortage: ${Formatters.currency(_variance)}')}',
      );
    }

    final encoded = Uri.encodeComponent(msg.toString());
    final uri = digits.isNotEmpty
        ? Uri.parse('https://wa.me/$digits?text=$encoded')
        : Uri.parse('https://wa.me/?text=$encoded');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _saveOpeningFloat() async {
    final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefFloatDate, todayKey);
    await prefs.setDouble(_prefFloatAmount, _openingFloat);
  }

  Future<void> _printZReport() async {
    setState(() => _isPrinting = true);
    try {
      await _saveOpeningFloat();
      final settings = ref.read(settingsProvider);
      final widthMm = settings.is58mm ? 58.0 : 80.0;
      final pageFormat = PdfPageFormat(
        widthMm * PdfPageFormat.mm,
        double.infinity,
        marginAll: 4 * PdfPageFormat.mm,
      );

      final doc = pw.Document();
      final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
      final totalSales = _cashSales + _cardSales + _creditSales;

      pw.Widget lineRow(String label, double amount, {bool bold = false}) {
        final style = pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        );
        return pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(label, style: style),
              pw.Text(Formatters.currency(amount), style: style),
            ],
          ),
        );
      }

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Center(
                child: pw.Text(
                  settings.shopName.toUpperCase(),
                  style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.Center(
                child: pw.Text(
                  'DAY-END SHIFT Z-REPORT',
                  style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.Center(child: pw.Text(nowStr, style: const pw.TextStyle(fontSize: 8))),
              pw.Divider(thickness: 0.8),
              lineRow('Opening Float', _openingFloat),
              lineRow('Cash Sales', _cashSales),
              lineRow('Card Sales', _cardSales),
              lineRow('Credit Sales', _creditSales),
              lineRow('Total Sales', totalSales, bold: true),
              pw.Divider(thickness: 0.5),
              lineRow('Credit Collected (+)', _creditCollected),
              lineRow('Expenses (-)', _expenses),
              lineRow('Refunds (-)', _refunds),
              pw.Divider(thickness: 0.8),
              lineRow('Expected Drawer Cash', _expectedDrawerCash, bold: true),
              if (_actualCashCtrl.text.trim().isNotEmpty) ...[
                lineRow('Actual Counted Cash', _actualCash, bold: true),
                lineRow(
                  _variance >= 0 ? 'Cash Excess (+)' : 'Cash Shortage (-)',
                  _variance.abs(),
                  bold: true,
                ),
              ],
              pw.SizedBox(height: 10),
              pw.Center(
                child: pw.Text(
                  'QuickBill POS • Shift Closed',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              ),
            ],
          ),
        ),
      );

      final pdfBytes = await doc.save();
      await PrintingService.instance.directPrintPdfBytes(
        pdfBytes: pdfBytes,
        jobName: 'ZReport_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}',
        settings: settings,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✓ Day-End Z-Report sent to printer'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Z-Report print error: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final settings = ref.watch(settingsProvider);
    final l10n = PosL10n.of(settings.languageCode);
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final cardBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF475569);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final hasCounted = _actualCashCtrl.text.trim().isNotEmpty;

    Color varianceColor = AppTheme.primaryGreen;
    String varianceLabel = l10n.isSi ? 'හරියටම ගැලපෙනවා (Exact Match)' : 'Exact Match';
    if (hasCounted && _variance < -0.01) {
      varianceColor = AppTheme.errorRed;
      varianceLabel = l10n.isSi
          ? 'මුදල් අඩුයි (Shortage): ${Formatters.currency(_variance.abs())}'
          : 'Cash Shortage: -${Formatters.currency(_variance.abs())}';
    } else if (hasCounted && _variance > 0.01) {
      varianceColor = const Color(0xFFF59E0B);
      varianceLabel = l10n.isSi
          ? 'මුදල් වැඩියි (Excess): +${Formatters.currency(_variance)}'
          : 'Cash Excess: +${Formatters.currency(_variance)}';
    }

    return Dialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: _isLoading
              ? const SizedBox(
                  height: 180,
                  child: Center(child: CircularProgressIndicator()),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.summarize_rounded,
                                color: AppTheme.primaryGreen, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l10n.isSi
                                      ? 'දවස අවසාන ලාච්චු ගණනය (Z-Report)'
                                      : 'Day-End Shift Close (Z-Report)',
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: textPrimary,
                                  ),
                                ),
                                Text(
                                  DateFormat('EEEE, d MMM yyyy').format(DateTime.now()),
                                  style: TextStyle(fontSize: 12, color: textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: Icon(Icons.close_rounded, color: textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Opening Float input
                      TextField(
                        controller: _openingFloatCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) {
                          setState(() {});
                          _saveOpeningFloat();
                        },
                        style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700),
                        decoration: InputDecoration(
                          labelText: l10n.isSi
                              ? 'උදේ ලාච්චුවේ තැබූ ආරම්භක මුදල (Opening Float)'
                              : 'Opening Float Cash (Morning)',
                          prefixText: 'Rs. ',
                          filled: true,
                          fillColor: cardBg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Today's Cash Summary Breakdown
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          children: [
                            _row(l10n.isSi ? 'අද මුදල් විකුණුම් (Cash)' : 'Today Cash Sales', _cashSales, textSecondary, textPrimary),
                            _row(l10n.isSi ? 'කාඩ් විකුණුම් (Card)' : 'Today Card Sales', _cardSales, textSecondary, textPrimary),
                            _row(l10n.isSi ? 'ණය විකුණුම් (Credit)' : 'Today Credit Sales', _creditSales, textSecondary, textPrimary),
                            const Divider(height: 16),
                            _row(l10n.isSi ? 'ණය එකතු කිරීම් (+)' : 'Credit Collected (+)', _creditCollected, textSecondary, AppTheme.primaryGreen),
                            if (_cashIn > 0)
                              _row(l10n.isSi ? 'ලාච්චු මුදල් දැමීම් (+)' : 'Drawer Cash In (+)', _cashIn, textSecondary, AppTheme.primaryGreen),
                            if (_cashOut > 0)
                              _row(l10n.isSi ? 'ලාච්චු මුදල් ගැනීම් (-)' : 'Drawer Cash Out (-)', -_cashOut, textSecondary, Colors.redAccent),
                            _row(l10n.isSi ? 'අද වියදම් (-)' : 'Today Expenses (-)', -_expenses, textSecondary, Colors.orange),
                            _row(l10n.isSi ? 'ආපසු ගෙවීම් (-)' : 'Today Refunds (-)', -_refunds, textSecondary, Colors.redAccent),
                            const Divider(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  l10n.isSi ? 'ලාච්චුවේ තිබිය යුතු මුදල' : 'Expected Drawer Cash',
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: textPrimary,
                                  ),
                                ),
                                Text(
                                  Formatters.currency(_expectedDrawerCash),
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
                      const SizedBox(height: 14),

                      // Actual Counted Cash Input
                      TextField(
                        controller: _actualCashCtrl,
                        keyboardType: TextInputType.number,
                        autofocus: true,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(
                          color: textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                        decoration: InputDecoration(
                          labelText: l10n.isSi
                              ? 'ලාච්චුවේ ගණන් කළ ඇත්ත මුදල (Actual Cash)'
                              : 'Actual Counted Cash in Drawer',
                          prefixText: 'Rs. ',
                          filled: true,
                          fillColor: cardBg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),

                      if (hasCounted) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: varianceColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: varianceColor.withValues(alpha: 0.4)),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _variance.abs() <= 0.01
                                    ? Icons.check_circle_rounded
                                    : Icons.warning_amber_rounded,
                                color: varianceColor,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  varianceLabel,
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: varianceColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),

                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(l10n.cancel, style: TextStyle(color: textSecondary)),
                            ),
                            OutlinedButton.icon(
                              onPressed: _sendOwnerWhatsAppSummary,
                              icon: const Icon(Icons.chat_rounded, size: 16, color: Color(0xFF25D366)),
                              label: Text(
                                l10n.isSi ? 'මුදලාලිට WhatsApp' : 'WhatsApp Owner',
                                style: GoogleFonts.notoSansSinhala(
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF25D366),
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: const Color(0xFF25D366).withValues(alpha: 0.6)),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            ElevatedButton.icon(
                              onPressed: _isPrinting ? null : _printZReport,
                              icon: _isPrinting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.print_rounded, size: 18),
                              label: Text(
                                l10n.isSi ? 'Z-Report Print කරන්න' : 'Print Z-Report',
                                style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _row(String label, double value, Color labelColor, Color valColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: GoogleFonts.notoSansSinhala(fontSize: 12.5, color: labelColor)),
          Text(
            Formatters.currency(value),
            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: valColor),
          ),
        ],
      ),
    );
  }
}
