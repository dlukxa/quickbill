import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../config/theme.dart';
import '../utils/formatters.dart';

class SalesChart extends StatelessWidget {
  final List<Map<String, dynamic>> data;
  final double height;
  final String emptyText;

  const SalesChart({
    super.key,
    required this.data,
    this.height = 240,
    this.emptyText = 'No sales data for this period',
  });

  double _valueForRow(Map<String, dynamic> row) {
    return (row['revenue'] as num?)?.toDouble() ??
        (row['total_sales'] as num?)?.toDouble() ??
        0.0;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? Colors.white60 : const Color(0xFF64748B);

    final hasNonZero = data.any((e) => _valueForRow(e) > 0);
    if (data.isEmpty || !hasNonZero) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(emptyText, style: TextStyle(color: subColor)),
        ),
      );
    }

    final maxVal = data.fold<double>(
      0,
      (m, e) {
        final v = _valueForRow(e);
        return v > m ? v : m;
      },
    );

    final int labelStep =
        data.length <= 7 ? 1 : ((data.length / 6).ceil()).clamp(1, data.length);

    return SizedBox(
      height: height,
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: maxVal > 0 ? maxVal * 1.18 : 100,
          barTouchData: BarTouchData(
            enabled: true,
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                final idx = group.x;
                if (idx < 0 || idx >= data.length) return null;
                final row = data[idx];
                final dateStr = row['date'] as String?;
                final dt = dateStr != null ? DateTime.tryParse(dateStr) : null;
                final dateLabel =
                    dt != null ? DateFormat('EEE, dd MMM').format(dt) : (dateStr ?? '');
                final count = (row['count'] as num?)?.toInt();
                final subtitle = count != null ? '\n$count bills' : '';
                return BarTooltipItem(
                  '$dateLabel\n${Formatters.currency(rod.toY)}$subtitle',
                  const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                );
              },
            ),
          ),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (v) => FlLine(
              color: Colors.grey.withValues(alpha: 0.14),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 28,
                getTitlesWidget: (value, meta) {
                  final idx = value.toInt();
                  if (idx < 0 || idx >= data.length) {
                    return const SizedBox.shrink();
                  }
                  if (idx % labelStep != 0 && idx != data.length - 1) {
                    return const SizedBox.shrink();
                  }
                  final dateStr = data[idx]['date'] as String?;
                  final date = dateStr != null ? DateTime.tryParse(dateStr) : null;
                  if (date == null) return const SizedBox.shrink();
                  final label = data.length <= 7
                      ? DateFormat('EEE').format(date)
                      : DateFormat('dd/MM').format(date);
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 10.5, color: subColor),
                    ),
                  );
                },
              ),
            ),
          ),
          barGroups: data.asMap().entries.map((entry) {
            final idx = entry.key;
            final val = _valueForRow(entry.value);
            return BarChartGroupData(
              x: idx,
              barRods: [
                BarChartRodData(
                  toY: val,
                  width: data.length <= 7 ? 24 : (data.length > 15 ? 8 : 16),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(6),
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      AppTheme.primaryGreen,
                      Color(0xFF34D399),
                    ],
                  ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}
