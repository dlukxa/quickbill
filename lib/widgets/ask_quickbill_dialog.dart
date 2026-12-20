import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../config/theme.dart';
import '../providers/branch_provider.dart';
import '../services/ai/offline_nlp_query_service.dart';

/// Fast, 100% offline Sinhala/Singlish Mini-NLP command palette ("Ask QuickBill").
/// Triggered globally with Ctrl+K / Cmd+K or from the sidebar button.
class AskQuickBillDialog extends ConsumerStatefulWidget {
  final ValueChanged<int>? onNavigateTo;

  const AskQuickBillDialog({super.key, this.onNavigateTo});

  static Future<void> show(
    BuildContext context, {
    ValueChanged<int>? onNavigateTo,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => AskQuickBillDialog(onNavigateTo: onNavigateTo),
    );
  }

  @override
  ConsumerState<AskQuickBillDialog> createState() => _AskQuickBillDialogState();
}

class _AskQuickBillDialogState extends ConsumerState<AskQuickBillDialog> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  NlpQueryResult? _result;
  bool _isLoading = false;
  String? _errorText;
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    final ctrl = _queryController;
    final fn = _inputFocusNode;
    // Defer disposal until dialog exit animation finishes to prevent framework assertions.
    Future.delayed(const Duration(milliseconds: 450), () {
      ctrl.dispose();
      fn.dispose();
    });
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
      setState(() {
        _errorText = 'දත්ත ලබාගැනීමේ දෝෂයක්: $e';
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
    final surfaceBg = isDark ? const Color(0xFF141A26) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1C2434) : const Color(0xFFF8FAFC);
    final borderColor = isDark ? const Color(0xFF2B3548) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: Container(
          decoration: BoxDecoration(
            color: surfaceBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header / Search Input ───────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        color: AppTheme.primaryGreen,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        focusNode: _inputFocusNode,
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
                          hintText: 'අහන්න: ලොකුම තොගය, ඇයි තොගය වැඩි?, අද ලාභය...',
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
                    const SizedBox(width: 4),
                    FilledButton.icon(
                      onPressed: _isLoading ? null : () => _runQuery(_queryController.text),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.search_rounded, size: 16),
                      label: const Text(
                        'අහන්න',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: Icon(Icons.cancel_outlined, size: 20, color: textMuted),
                      tooltip: 'Close (Esc)',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              Divider(height: 1, color: borderColor),

              // ── Body: Suggestions + Result ──────────────────────────────
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Quick suggestion chips
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: OfflineNlpQueryService.suggestions.map((prompt) {
                          final active = _lastQuery == prompt.query;
                          return InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => _applyPrompt(prompt),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                              decoration: BoxDecoration(
                                color: active
                                    ? AppTheme.primaryGreen.withValues(alpha: 0.18)
                                    : cardBg,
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
                                    size: 14,
                                    color: active ? AppTheme.primaryGreen : textMuted,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    prompt.label,
                                    style: TextStyle(
                                      fontSize: 12,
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

                      const SizedBox(height: 16),

                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: AppTheme.primaryGreen,
                            ),
                          ),
                        )
                      else if (_errorText != null)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                          ),
                          child: Text(
                            _errorText!,
                            style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                          ),
                        )
                      else if (_result != null)
                        _buildResultCard(
                          _result!,
                          isDark: isDark,
                          cardBg: cardBg,
                          borderColor: borderColor,
                          textPrimary: textPrimary,
                          textMuted: textMuted,
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: borderColor),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.bolt_rounded, size: 32, color: Colors.amber.shade600),
                              const SizedBox(height: 8),
                              Text(
                                'QuickBill Smart Lookup (100% Offline)',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'උඩ තියෙන ප්‍රශ්නයක් click කරන්න, නැත්නම් සිංහල / Singlish / English වලින් ටයිප් කරලා Enter ඔබන්න. Internet හෝ GPU අවශ්‍ය නැහැ.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: textMuted),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // ── Footer hint ─────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                  border: Border(top: BorderSide(color: borderColor)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.offline_bolt_outlined, size: 14, color: AppTheme.primaryGreen),
                    const SizedBox(width: 6),
                    const Text(
                      '100% Offline • QuickBill Smart Lookup',
                      style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                    ),
                    const Spacer(),
                    Text(
                      'Ctrl+K විවෘත • Esc වසන්න',
                      style: TextStyle(fontSize: 11, color: textMuted, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultCard(
    NlpQueryResult result, {
    required bool isDark,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textMuted,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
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
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '⚡ ${result.elapsedMs} ms • Offline',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            result.headline,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            result.subtitle,
            style: TextStyle(fontSize: 12.5, color: textMuted),
          ),
          if (result.rows.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: borderColor),
            const SizedBox(height: 8),
            ...result.rows.map((row) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.label,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (row.detail != null && row.detail!.isNotEmpty)
                            Text(
                              row.detail!,
                              style: TextStyle(fontSize: 11.5, color: textMuted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    if (row.badge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: (row.badgeColor ?? AppTheme.primaryGreen)
                              .withValues(alpha: isDark ? 0.18 : 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          row.badge!,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: row.badgeColor ?? AppTheme.primaryGreen,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 10),
                    Text(
                      row.value,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13.5,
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
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onNavigateTo!(result.navIndex!);
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryGreen,
                  side: BorderSide(color: AppTheme.primaryGreen.withValues(alpha: 0.6)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                label: Text(
                  result.actionLabel!,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
