import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/employee_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/cash_drawer_log_service.dart';
import '../../services/cash_drawer_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../sinhala_input_field.dart';

/// Dialog for recording mid-day Cash In (e.g., adding change float) and
/// Cash Out (e.g., tea/petty cash/owner draw) so the Day-End Z-Report balances.
class CashInOutDialog extends ConsumerStatefulWidget {
  const CashInOutDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const CashInOutDialog(),
    );
  }

  @override
  ConsumerState<CashInOutDialog> createState() => _CashInOutDialogState();
}

class _CashInOutDialogState extends ConsumerState<CashInOutDialog> {
  String _type = 'out'; // 'in' | 'out'
  final _amountCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  List<CashDrawerMovement> _todayLog = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadLog();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLog() async {
    final branchId = ref.read(currentBranchIdProvider);
    final items = await CashDrawerLogService.instance.getMovementsForDate(branchId);
    if (!mounted) return;
    setState(() {
      _todayLog = items;
      _isLoading = false;
    });
  }

  Future<void> _save() async {
    final amt = double.tryParse(_amountCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref.read(settingsProvider).languageCode == 'si'
                ? 'කරුණාකර නිවැරදි මුදලක් ඇතුළත් කරන්න'
                : 'Please enter a valid amount',
          ),
          backgroundColor: Colors.orange.shade800,
        ),
      );
      return;
    }
    final isSi = ref.read(settingsProvider).languageCode == 'si';
    final reason = _reasonCtrl.text.trim().isEmpty
        ? (_type == 'in'
            ? (isSi ? 'මාරු කාසි / අමතර මුදල් දැමීම' : 'Cash Float Added')
            : (isSi ? 'සුළු වියදම් / මුදල් ගැනීම' : 'Petty Cash / Owner Draw'))
        : _reasonCtrl.text.trim();
    final branchId = ref.read(currentBranchIdProvider);
    final staff = ref.read(currentEmployeeProvider).value?.name;

    final settings = ref.read(settingsProvider);
    await CashDrawerLogService.instance.addMovement(
      branchId: branchId,
      type: _type,
      amount: amt,
      reason: reason,
      staffName: staff,
    );
    // Automatically pop open the physical cash drawer so the cashier can take out / put in cash
    CashDrawerService.instance.openCashDrawer(settings, isManual: true);
    _amountCtrl.clear();
    _reasonCtrl.clear();
    await _loadLog();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_type == 'in' ? 'Cash In (+)' : 'Cash Out (-)'} ${Formatters.currency(amt)} • $reason',
          ),
          backgroundColor: AppTheme.primaryGreen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final timeFmt = DateFormat('HH:mm');
    final isCashIn = _type == 'in';
    final accent = isCashIn ? AppTheme.primaryGreen : Colors.redAccent;

    final cardBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    final totalIn = _todayLog
        .where((e) => e.type == 'in')
        .fold(0.0, (s, e) => s + e.amount);
    final totalOut = _todayLog
        .where((e) => e.type == 'out')
        .fold(0.0, (s, e) => s + e.amount);

    final quickReasons = isCashIn
        ? (l10n.isSi
            ? ['මාරු කාසි දැම්මා', 'මුදලාලි දැම්මා', 'අමතර මුදල්']
            : ['Change Float Added', 'Owner Deposit', 'Extra Cash'])
        : (l10n.isSi
            ? ['තේ / කෑම', 'මුදලාලි ගත්තා', 'සැපයුම්කරුට ගෙවීම', 'ප්‍රවාහන / සුළු වියදම්']
            : ['Tea / Meals', 'Owner Draw', 'Supplier Payout', 'Transport / Petty']);

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: 600,
        height: 620,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ──
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.swap_vert_rounded, color: accent, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? 'ලාච්චු මුදල් දැමීම / ගැනීම (Cash In / Out)'
                              : 'Drawer Cash In / Cash Out',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'දවස මැද මාරු කාසි දැමීම් හෝ සුළු වියදම් සටහන් කරන්න — Z-Report එකට auto එකතු වේ'
                              : 'Record mid-day float additions or petty cash payouts — synced to Z-Report',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 11.5,
                            color: textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ── Clean Segmented Type Selector ──
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _type = 'out'),
                        borderRadius: BorderRadius.circular(9),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: !isCashIn
                                ? Colors.redAccent.withValues(alpha: 0.18)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: !isCashIn
                                  ? Colors.redAccent.withValues(alpha: 0.6)
                                  : Colors.transparent,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.arrow_upward_rounded,
                                size: 16,
                                color: !isCashIn ? Colors.redAccent : textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l10n.isSi ? 'මුදල් ගැනීම (Cash Out -)' : 'Cash Out (-)',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: !isCashIn ? Colors.redAccent : textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _type = 'in'),
                        borderRadius: BorderRadius.circular(9),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: isCashIn
                                ? AppTheme.primaryGreen.withValues(alpha: 0.18)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: isCashIn
                                  ? AppTheme.primaryGreen.withValues(alpha: 0.6)
                                  : Colors.transparent,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.arrow_downward_rounded,
                                size: 16,
                                color: isCashIn ? AppTheme.primaryGreen : textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l10n.isSi ? 'මුදල් දැමීම (Cash In +)' : 'Cash In (+)',
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isCashIn ? AppTheme.primaryGreen : textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── Organized Entry Card ──
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Amount + Quick Amount Chips
                    Row(
                      children: [
                        SizedBox(
                          width: 190,
                          child: TextField(
                            controller: _amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            autofocus: true,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                            decoration: InputDecoration(
                              labelText: l10n.isSi ? 'මුදල (Rs.)' : 'Amount (Rs.)',
                              prefixText: 'Rs. ',
                              isDense: true,
                              filled: true,
                              fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [100, 500, 1000, 2000, 5000].map((val) {
                              return ActionChip(
                                label: Text(
                                  '+$val',
                                  style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700),
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  final cur = double.tryParse(_amountCtrl.text.replaceAll(',', '').trim()) ?? 0;
                                  _amountCtrl.text = (cur + val).toStringAsFixed(0);
                                },
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Reason with standard Sinhala / English toggle!
                    SinhalaInputField(
                      controller: _reasonCtrl,
                      initialSinhalaMode: l10n.isSi,
                      onSubmitted: (_) => _save(),
                      decoration: InputDecoration(
                        labelText: l10n.isSi
                            ? 'හේතුව (සිංහලෙන් හෝ English වලින්)'
                            : 'Reason (Sinhala / English)',
                        hintText: l10n.isSi
                            ? 'උදා: මාරු කාසි, තේ, මුදලාලි ගත්තා...'
                            : 'e.g., Change float, Tea, Owner draw...',
                        prefixIcon: const Icon(Icons.edit_note_rounded, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // 1-Tap Quick Reason Chips
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: quickReasons.map((r) {
                        return ActionChip(
                          label: Text(
                            r,
                            style: GoogleFonts.notoSansSinhala(fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _reasonCtrl.text = r),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _save,
                        icon: Icon(
                          isCashIn ? Icons.add_circle_outline_rounded : Icons.remove_circle_outline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          isCashIn
                              ? (l10n.isSi ? 'මුදල් දැමීම සටහන් කරන්න (Cash In +)' : 'Record Cash In (+)')
                              : (l10n.isSi ? 'මුදල් ගැනීම සටහන් කරන්න (Cash Out -)' : 'Record Cash Out (-)'),
                          style: GoogleFonts.notoSansSinhala(fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── Today's Log Header & Totals ──
              Row(
                children: [
                  Text(
                    l10n.isSi
                        ? 'අද සටහන් (${_todayLog.length})'
                        : 'Today\'s Drawer Log (${_todayLog.length})',
                    style: GoogleFonts.notoSansSinhala(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '+${Formatters.currency(totalIn)}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '-${Formatters.currency(totalOut)}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.redAccent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // ── Today's Log List ──
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _todayLog.isEmpty
                        ? Center(
                            child: Text(
                              l10n.isSi ? 'අද මුදල් දැමීම්/ගැනීම් සටහන් නැත' : 'No cash movements recorded today',
                              style: GoogleFonts.notoSansSinhala(fontSize: 12.5, color: textSecondary),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _todayLog.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final m = _todayLog[idx];
                              final isIn = m.type == 'in';
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: (isIn ? AppTheme.primaryGreen : Colors.redAccent)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        isIn ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                                        size: 15,
                                        color: isIn ? AppTheme.primaryGreen : Colors.redAccent,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            m.reason,
                                            style: GoogleFonts.notoSansSinhala(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13,
                                              color: textPrimary,
                                            ),
                                          ),
                                          Text(
                                            '${timeFmt.format(m.timestamp)}${m.staffName != null ? ' • ${m.staffName}' : ''}',
                                            style: TextStyle(fontSize: 11, color: textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '${isIn ? '+' : '-'}${Formatters.currency(m.amount)}',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: isIn ? AppTheme.primaryGreen : Colors.redAccent,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
