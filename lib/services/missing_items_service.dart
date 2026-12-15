import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class MissingInventoryItem {
  final String id;
  final String name;
  final double price;
  final double soldQty;
  final int timesSold;
  final DateTime lastSoldAt;

  const MissingInventoryItem({
    required this.id,
    required this.name,
    required this.price,
    required this.soldQty,
    required this.timesSold,
    required this.lastSoldAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'price': price,
        'soldQty': soldQty,
        'timesSold': timesSold,
        'lastSoldAt': lastSoldAt.toIso8601String(),
      };

  factory MissingInventoryItem.fromJson(Map<String, dynamic> m) =>
      MissingInventoryItem(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        price: (m['price'] as num?)?.toDouble() ?? 0.0,
        soldQty: (m['soldQty'] as num?)?.toDouble() ?? 1.0,
        timesSold: (m['timesSold'] as num?)?.toInt() ?? 1,
        lastSoldAt: DateTime.tryParse((m['lastSoldAt'] ?? '').toString()) ??
            DateTime.now(),
      );
}

/// Tracks unlisted custom items (`F4`) sold during rush hours so the shop owner
/// can review and add them to Inventory at the end of the day.
class MissingItemsService {
  MissingItemsService._();
  static final MissingItemsService instance = MissingItemsService._();

  String _keyFor(int branchId) => 'missing_inventory_items_b$branchId';

  Future<List<MissingInventoryItem>> getItems(int branchId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyFor(branchId));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) =>
              MissingInventoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList()
        ..sort((a, b) => b.lastSoldAt.compareTo(a.lastSoldAt));
    } catch (_) {
      return [];
    }
  }

  Future<void> recordUnlistedItem({
    required int branchId,
    required String name,
    required double price,
    double soldQty = 1.0,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.toLowerCase() == 'custom item') return;

    final now = DateTime.now();
    final items = await getItems(branchId);
    final idx = items.indexWhere(
      (i) =>
          i.name.trim().toLowerCase() == cleanName.toLowerCase() &&
          (i.price - price).abs() < 0.01,
    );

    if (idx >= 0) {
      final prev = items[idx];
      items[idx] = MissingInventoryItem(
        id: prev.id,
        name: prev.name,
        price: price,
        soldQty: prev.soldQty + soldQty,
        timesSold: prev.timesSold + 1,
        lastSoldAt: now,
      );
    } else {
      items.insert(
        0,
        MissingInventoryItem(
          id: now.microsecondsSinceEpoch.toString(),
          name: cleanName,
          price: price,
          soldQty: soldQty,
          timesSold: 1,
          lastSoldAt: now,
        ),
      );
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyFor(branchId),
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> removeItem(int branchId, String id) async {
    final items = await getItems(branchId);
    items.removeWhere((i) => i.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyFor(branchId),
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> clearAll(int branchId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyFor(branchId));
  }
}
