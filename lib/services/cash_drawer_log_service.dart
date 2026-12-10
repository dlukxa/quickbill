import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CashDrawerMovement {
  final String id;
  final String type; // 'in' | 'out'
  final double amount;
  final String reason;
  final String? staffName;
  final DateTime timestamp;

  const CashDrawerMovement({
    required this.id,
    required this.type,
    required this.amount,
    required this.reason,
    this.staffName,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'amount': amount,
        'reason': reason,
        'staffName': staffName,
        'timestamp': timestamp.toIso8601String(),
      };

  factory CashDrawerMovement.fromJson(Map<String, dynamic> m) => CashDrawerMovement(
        id: (m['id'] ?? '').toString(),
        type: (m['type'] ?? 'out').toString(),
        amount: (m['amount'] as num?)?.toDouble() ?? 0.0,
        reason: (m['reason'] ?? '').toString(),
        staffName: m['staffName'] as String?,
        timestamp: DateTime.tryParse((m['timestamp'] ?? '').toString()) ?? DateTime.now(),
      );
}

/// Persists daily Cash In / Cash Out (petty cash) drawer movements per branch.
class CashDrawerLogService {
  CashDrawerLogService._();
  static final CashDrawerLogService instance = CashDrawerLogService._();

  String _keyFor(int branchId, DateTime date) =>
      'cash_drawer_log_b${branchId}_${DateFormat('yyyy-MM-dd').format(date)}';

  Future<List<CashDrawerMovement>> getMovementsForDate(int branchId, {DateTime? date}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyFor(branchId, date ?? DateTime.now()));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => CashDrawerMovement.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    } catch (_) {
      return [];
    }
  }

  Future<void> addMovement({
    required int branchId,
    required String type, // 'in' | 'out'
    required double amount,
    required String reason,
    String? staffName,
  }) async {
    final now = DateTime.now();
    final existing = await getMovementsForDate(branchId, date: now);
    final updated = [
      CashDrawerMovement(
        id: now.microsecondsSinceEpoch.toString(),
        type: type,
        amount: amount,
        reason: reason,
        staffName: staffName,
        timestamp: now,
      ),
      ...existing,
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyFor(branchId, now),
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
  }

  Future<({double cashIn, double cashOut})> getTodayTotals(int branchId) async {
    final items = await getMovementsForDate(branchId);
    double totalIn = 0.0;
    double totalOut = 0.0;
    for (final m in items) {
      if (m.type == 'in') {
        totalIn += m.amount;
      } else {
        totalOut += m.amount;
      }
    }
    return (cashIn: totalIn, cashOut: totalOut);
  }
}
