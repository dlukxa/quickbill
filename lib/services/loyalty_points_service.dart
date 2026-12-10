import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Lightweight offline Customer Loyalty Points store.
/// Default policy: Earn 1 point per Rs. 100 spent; Redeem 1 point = Rs. 1.00 discount.
class LoyaltyPointsService {
  LoyaltyPointsService._();
  static final LoyaltyPointsService instance = LoyaltyPointsService._();

  static const String _prefKey = 'customer_loyalty_points_map_v1';
  static const double spendPerPoint = 100.0;
  static const double rupeeValuePerPoint = 1.0;

  Future<Map<String, int>> _readAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0));
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeAll(Map<String, int> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, jsonEncode(map));
  }

  Future<int> getPoints(int customerId) async {
    final map = await _readAll();
    return map[customerId.toString()] ?? 0;
  }

  /// Awards points for a completed sale (after any redemption).
  /// Returns the number of new points earned.
  Future<int> recordSaleLoyalty({
    required int customerId,
    required double netSaleTotal,
    int redeemedPoints = 0,
  }) async {
    final map = await _readAll();
    final key = customerId.toString();
    final current = map[key] ?? 0;
    final afterRedeem = (current - redeemedPoints).clamp(0, 10000000);
    final earned = netSaleTotal > 0 ? (netSaleTotal / spendPerPoint).floor() : 0;
    map[key] = afterRedeem + earned;
    await _writeAll(map);
    return earned;
  }
}
