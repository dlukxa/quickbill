import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../providers/preference_provider.dart';
import '../../utils/pos_l10n.dart';

/// Quick Keyboard Shortcuts Cheat Sheet for fast counter billing.
class KeyboardShortcutsDialog extends ConsumerWidget {
  const KeyboardShortcutsDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const KeyboardShortcutsDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);

    final shortcuts = <(String, String, String)>[
      ('F2', 'භාණ්ඩ සොයන්න (Search Focus)', 'Focus Product Search Bar'),
      ('F3', 'නව භාණ්ඩයක් එක් කරන්න', 'Add New Product'),
      ('F4', 'ක්ෂණික භාණ්ඩය (+ Custom Item)', 'Quick Custom Item'),
      ('F6', 'වත්මන් බිල පැත්තකින් තබන්න (Hold)', 'Hold / Park Current Bill'),
      ('F8', 'ඉක්මන් බිල් ආපසු ගැනීම (Return)', 'Quick Return & Exchange'),
      ('F9', 'මුදල් ලාච්චුව අරින්න', 'Open Cash Drawer'),
      ('F12', 'ගෙවීම ලබාගන්න (Checkout)', 'Open Checkout Dialog'),
      ('5* + Scan', 'එකම භාණ්ඩය ගුණාකාරයෙන් scan කරන්න', 'Multiply next barcode scan qty (e.g. 5*barcode)'),
      ('Bill Scan', 'බිලේ Barcode scan කර Return ගන්න', 'Scan printed receipt barcode to open Return'),
    ];

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 520,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.keyboard_rounded, color: AppTheme.primaryBlue, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.isSi ? 'ඉක්මන් Keyboard Shortcuts' : 'POS Keyboard Shortcuts',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...shortcuts.map((s) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Container(
                        width: 92,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Text(
                          s.$1,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l10n.isSi ? s.$2 : s.$3,
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}
