import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../utils/formatters.dart';
import '../utils/l10n_extensions.dart';

class CategoryPieChart extends StatelessWidget {
  final List<Map<String, dynamic>> data;
  final String emptyText;

  const CategoryPieChart({
    super.key,
    required this.data,
    this.emptyText = 'No category data available',
  });

  static const List<Color> _palette = [
    Color(0xFF2563EB), // Blue
    Color(0xFF10B981), // Emerald
    Color(0xFFF59E0B), // Amber
    Color(0xFFEF4444), // Red
    Color(0xFF8B5CF6), // Violet
    Color(0xFFEC4899), // Pink
    Color(0xFF06B6D4), // Cyan
    Color(0xFFF97316), // Orange
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? Colors.white60 : const Color(0xFF64748B);
    final badgeBg = isDark ? const Color(0xFF1E293B) : Colors.white;

    final nonZero = data
        .where((item) => ((item['total_sales'] as num?)?.toDouble() ?? 0) > 0)
        .toList()
      ..sort((a, b) => ((b['total_sales'] as num?)?.toDouble() ?? 0)
          .compareTo((a['total_sales'] as num?)?.toDouble() ?? 0));

    if (nonZero.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: Text(emptyText, style: TextStyle(color: subColor)),
        ),
      );
    }

    // Group categories beyond top 6 into 'Other' so badges never overlap
    final List<Map<String, dynamic>> displayItems;
    if (nonZero.length <= 6) {
      displayItems = nonZero;
    } else {
      displayItems = nonZero.take(5).toList();
      final otherSum = nonZero.skip(5).fold<double>(
            0.0,
            (sum, item) =>
                sum + ((item['total_sales'] as num?)?.toDouble() ?? 0.0),
          );
      displayItems.add({'category': 'Other', 'total_sales': otherSum});
    }

    final totalSales = displayItems.fold<double>(
      0,
      (sum, item) => sum + ((item['total_sales'] as num?)?.toDouble() ?? 0),
    );

    Color colorFor(int idx, double val) {
      final base = _palette[idx % _palette.length];
      final pct = totalSales > 0 ? val / totalSales : 0.0;
      return pct > 0.05 ? base : base.withValues(alpha: 0.72);
    }

    return Column(
      children: [
        SizedBox(
          height: 205,
          child: PieChart(
            PieChartData(
              sectionsSpace: 3,
              centerSpaceRadius: 42,
              sections: displayItems.asMap().entries.map((entry) {
                final idx = entry.key;
                final item = entry.value;
                final val = (item['total_sales'] as num?)?.toDouble() ?? 0;
                final pct = totalSales > 0 ? val / totalSales : 0.0;
                final color = colorFor(idx, val);

                return PieChartSectionData(
                  color: color,
                  value: val,
                  title: pct >= 0.06 ? '${(pct * 100).toStringAsFixed(0)}%' : '',
                  titleStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                  radius: pct >= 0.06 ? 54 : 46,
                  badgeWidget: pct >= 0.08
                      ? _Badge(
                          context.getLocalizedCategory(
                            (item['category'] as String?) ?? 'Other',
                          ),
                          color,
                          badgeBg,
                        )
                      : null,
                  badgePositionPercentageOffset: 1.32,
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(height: 24),
        // Legend with amounts & % share
        Wrap(
          spacing: 14,
          runSpacing: 8,
          children: displayItems.asMap().entries.map((entry) {
            final idx = entry.key;
            final item = entry.value;
            final val = (item['total_sales'] as num?)?.toDouble() ?? 0;
            final pct = totalSales > 0 ? (val / totalSales) * 100 : 0.0;
            final categoryStr = item['category'] as String?;
            final color = colorFor(idx, val);
            return _LegendItem(
              color: color,
              text:
                  '${context.getLocalizedCategory(categoryStr ?? 'Other')} (${pct.toStringAsFixed(0)}% • ${Formatters.currency(val)})',
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  final Color bgColor;
  const _Badge(this.text, this.color, this.bgColor);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String text;
  const _LegendItem({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500)),
      ],
    );
  }
}
