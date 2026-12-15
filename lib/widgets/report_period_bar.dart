import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../providers/preference_provider.dart';
import '../../providers/report_provider.dart';

/// Shared Desktop/Tablet period switcher bar for report sub-screens
/// (Today, Yesterday, This Week, This Month, Custom Date Range).
class ReportPeriodBar extends ConsumerWidget {
  const ReportPeriodBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(reportDateRangeProvider);
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    final startStr = DateFormat('yyyy MMM dd').format(range.start);
    final endStr = DateFormat('yyyy MMM dd').format(range.end);
    final periodText = startStr == endStr ? startStr : '$startStr – $endStr';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _PeriodChip(
                label: isSi ? 'අද' : 'Today',
                selected: range.preset == ReportPreset.day,
                onTap: () => ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange.fromPreset(ReportPreset.day),
                isDark: isDark,
              ),
              _PeriodChip(
                label: isSi ? 'ඊයේ' : 'Yesterday',
                selected: range.preset == ReportPreset.yesterday,
                onTap: () => ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange.fromPreset(ReportPreset.yesterday),
                isDark: isDark,
              ),
              _PeriodChip(
                label: isSi ? 'මෙම සතිය' : 'This Week',
                selected: range.preset == ReportPreset.week,
                onTap: () => ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange.fromPreset(ReportPreset.week),
                isDark: isDark,
              ),
              _PeriodChip(
                label: isSi ? 'මෙම මාසය' : 'This Month',
                selected: range.preset == ReportPreset.month,
                onTap: () => ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange.fromPreset(ReportPreset.month),
                isDark: isDark,
              ),
              _PeriodChip(
                label: isSi ? 'දින 90' : '3 Months',
                selected: range.preset == ReportPreset.threeMonths,
                onTap: () => ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange.fromPreset(ReportPreset.threeMonths),
                isDark: isDark,
              ),
            ],
          ),
          InkWell(
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDateRangePicker(
                context: context,
                initialDateRange: DateTimeRange(
                  start: range.start,
                  end: range.end.isAfter(now) ? now : range.end,
                ),
                firstDate: DateTime(2020),
                lastDate: now,
              );
              if (picked != null) {
                ref.read(reportDateRangeProvider.notifier).state =
                    ReportDateRange(
                  start: DateTime(
                      picked.start.year, picked.start.month, picked.start.day),
                  end: DateTime(picked.end.year, picked.end.month,
                      picked.end.day, 23, 59, 59, 999),
                  preset: ReportPreset.custom,
                );
              }
            },
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.calendar_month_rounded,
                      size: 15, color: AppTheme.primaryBlue),
                  const SizedBox(width: 6),
                  Text(
                    periodText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.edit_calendar_rounded,
                      size: 13, color: textSecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PeriodChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isDark;

  const _PeriodChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primaryBlue
              : (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected
                ? Colors.white
                : (isDark ? Colors.white70 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }
}
