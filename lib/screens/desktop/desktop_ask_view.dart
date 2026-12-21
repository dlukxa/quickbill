import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/ai/offline_nlp_query_service.dart';
import '../../widgets/sinhala_input_field.dart';

/// Dedicated Desktop Navbar Tab for QuickBill's 100% Offline Sinhala/Singlish Smart Lookup.
class DesktopAskView extends ConsumerStatefulWidget {
  final ValueChanged<int>? onNavigateTo;

  const DesktopAskView({super.key, this.onNavigateTo});

  @override
  ConsumerState<DesktopAskView> createState() => _DesktopAskViewState();
}

class _DesktopAskViewState extends ConsumerState<DesktopAskView> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final SinhalaInputFormatter _sinhalaFormatter = SinhalaInputFormatter(enabled: false);

  NlpQueryResult? _result;
  bool _isLoading = false;
  String? _errorText;
  String _lastQuery = '';

  @override
  void dispose() {
    _queryController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  Future<void> _runQuery(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;

    setState(() {
      _isLoading = true;
      _errorText = null;
      _lastQuery = q;
    });

    try {
      final branchId = ref.read(branchProvider).selectedBranch?.id ?? 1;
      final res = await OfflineNlpQueryService.answer(q, branchId: branchId);
      if (!mounted) return;
      setState(() {
        _result = res;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final isSi = ref.read(settingsProvider).languageCode == 'si';
      setState(() {
        _errorText = isSi ? 'දත්ත ලබාගැනීමේ දෝෂයක්: $e' : 'Failed to load data: $e';
        _isLoading = false;
      });
    }
  }

  void _applyPrompt(NlpQuickPrompt prompt) {
    _queryController.text = prompt.query;
    _queryController.selection = TextSelection.fromPosition(
      TextPosition(offset: prompt.query.length),
    );
    _runQuery(prompt.query);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F1420) : const Color(0xFFF1F5F9);
    final surfaceBg = isDark ? const Color(0xFF161C2B) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1C2436) : const Color(0xFFF8FAFC);
    final borderColor = isDark ? const Color(0xFF283247) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final inputMode = ref.watch(sinhalaInputModeProvider);
    final isSinhalaMode = inputMode == InputLanguageMode.sinhala;
    _sinhalaFormatter.enabled = isSinhalaMode;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';

    return Scaffold(
      backgroundColor: bg,
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Top Header ───────────────────────────────────────────────
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    color: AppTheme.primaryGreen,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isSi ? 'අහන්න (QuickBill Smart Lookup)' : 'Ask QuickBill (Smart Lookup)',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isSi
                            ? 'තොග, ලාභය, විකුණුම්, අඩු බඩු හා expire වෙන batches ගැන සිංහලෙන් හෝ Singlish වලින් අහන්න.'
                            : 'Ask about stock value, profit, sales, low stock, expiring batches, or any product.',
                        style: TextStyle(fontSize: 13, color: textMuted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.offline_bolt_outlined, size: 15, color: AppTheme.primaryGreen),
                      SizedBox(width: 6),
                      Text(
                        '100% Offline',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 20),

            // ── Search Input Bar ─────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: surfaceBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: textMuted, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _queryController,
                      focusNode: _inputFocusNode,
                      inputFormatters: [_sinhalaFormatter],
                      textInputAction: TextInputAction.search,
                      onSubmitted: _runQuery,
                      style: GoogleFonts.plusJakartaSans(
                        color: textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: isSi
                            ? 'අහන්න: ලොකුම තොගය, ඇයි තොගය වැඩි?, අද ලාභය...'
                            : 'Ask: top stock, why inventory high, today profit...',
                        hintStyle: GoogleFonts.plusJakartaSans(
                          color: textMuted,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  if (_queryController.text.isNotEmpty)
                    IconButton(
                      icon: Icon(Icons.close_rounded, size: 18, color: textMuted),
                      tooltip: 'Clear',
                      onPressed: () {
                        _queryController.clear();
                        setState(() {
                          _result = null;
                          _errorText = null;
                          _lastQuery = '';
                        });
                        _inputFocusNode.requestFocus();
                      },
                    ),
                  const SizedBox(width: 6),
                  Tooltip(
                    waitDuration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    message: singlishTypingGuideTooltip(isSinhalaMode: isSinhalaMode),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        ref.read(sinhalaInputModeProvider.notifier).state =
                            isSinhalaMode ? InputLanguageMode.english : InputLanguageMode.sinhala;
                        _inputFocusNode.requestFocus();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: isSinhalaMode
                              ? AppTheme.primaryGreen.withValues(alpha: 0.16)
                              : (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSinhalaMode ? AppTheme.primaryGreen : borderColor,
                          ),
                        ),
                        child: Text(
                          isSinhalaMode ? 'සිං' : 'EN',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: isSinhalaMode ? AppTheme.primaryGreen : textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _isLoading ? null : () => _runQuery(_queryController.text),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.search_rounded, size: 17),
                    label: Text(
                      isSi ? 'අහන්න' : 'Ask',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // ── Suggestion Chips ─────────────────────────────────────────
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: OfflineNlpQueryService.suggestions.map((prompt) {
                final active = _lastQuery == prompt.query;
                return InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _applyPrompt(prompt),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: active
                          ? AppTheme.primaryGreen.withValues(alpha: 0.18)
                          : surfaceBg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: active ? AppTheme.primaryGreen : borderColor,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          prompt.icon,
                          size: 15,
                          color: active ? AppTheme.primaryGreen : textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          prompt.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? AppTheme.primaryGreen : textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 20),

            // ── Result Area ──────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                child: _isLoading
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      )
                    : _errorText != null
                        ? Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.red.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              _errorText!,
                              style: const TextStyle(color: Colors.redAccent, fontSize: 13.5),
                            ),
                          )
                        : _result != null
                            ? _buildResultCard(
                                _result!,
                                isDark: isDark,
                                surfaceBg: surfaceBg,
                                cardBg: cardBg,
                                borderColor: borderColor,
                                textPrimary: textPrimary,
                                textMuted: textMuted,
                              )
                            : Container(
                                padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                                decoration: BoxDecoration(
                                  color: surfaceBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Column(
                                  children: [
                                    Icon(Icons.bolt_rounded, size: 40, color: Colors.amber.shade600),
                                    const SizedBox(height: 12),
                                    Text(
                                      isSi
                                          ? 'ප්‍රශ්නයක් අහන්න හෝ උඩ තියෙන button එකක් click කරන්න'
                                          : 'Ask a question or click a suggestion above',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      isSi
                                          ? 'සිංහල, Singlish හෝ English වලින් ටයිප් කරලා Enter ඔබන්න. Internet හෝ GPU අවශ්‍ය නැහැ.'
                                          : 'Type in English, Sinhala, or Singlish and press Enter. 100% offline — no internet or GPU required.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 13, color: textMuted),
                                    ),
                                  ],
                                ),
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultCard(
    NlpQueryResult result, {
    required bool isDark,
    required Color surfaceBg,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textMuted,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surfaceBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  result.title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '⚡ ${result.elapsedMs} ms • Offline',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            result.headline,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            result.subtitle,
            style: TextStyle(fontSize: 13, color: textMuted),
          ),
          if (result.rows.isNotEmpty) ...[
            const SizedBox(height: 16),
            Divider(height: 1, color: borderColor),
            const SizedBox(height: 10),
            ...result.rows.map((row) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor.withValues(alpha: 0.6)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.label,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (row.detail != null && row.detail!.isNotEmpty)
                            Text(
                              row.detail!,
                              style: TextStyle(fontSize: 12, color: textMuted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    if (row.badge != null) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: (row.badgeColor ?? AppTheme.primaryGreen)
                              .withValues(alpha: isDark ? 0.18 : 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          row.badge!,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: row.badgeColor ?? AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 12),
                    Text(
                      row.value,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: textPrimary,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          if (result.navIndex != null && result.actionLabel != null && widget.onNavigateTo != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () => widget.onNavigateTo!(result.navIndex!),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryGreen,
                  side: BorderSide(color: AppTheme.primaryGreen.withValues(alpha: 0.6)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                label: Text(
                  result.actionLabel!,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
