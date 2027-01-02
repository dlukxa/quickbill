import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Curated highlight colors (ARGB ints) for emphasizing high-priority Quick Pins.
const List<int> kQuickPinHighlightPalette = [
  0xFFF59E0B, // Amber / Gold
  0xFF10B981, // Emerald
  0xFF38BDF8, // Sky Blue
  0xFFF43F5E, // Rose / Pink
  0xFFA855F7, // Violet
  0xFFF97316, // Orange
];

/// Persists fast-moving / barcode-less pinned product IDs for 1-tap POS access.
class PinnedProductsNotifier extends StateNotifier<List<int>> {
  PinnedProductsNotifier() : super(const []) {
    _load();
  }

  static const String _prefsKey = 'pos_pinned_product_ids';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_prefsKey) ?? const [];
      final loaded = raw.map(int.tryParse).whereType<int>().toList();
      if (!mounted) return;
      if (state.isEmpty) {
        state = loaded;
      } else {
        // Merge without dropping any IDs added before _load() finished
        final merged = <int>{...loaded, ...state}.toList();
        state = merged;
      }
      // Also pull pinned IDs from Firestore if signed in
      _pullFromCloud(prefs);
    } catch (_) {}
  }

  /// Re-pulls pinned product IDs from Firestore (e.g. right after shop login).
  Future<void> refreshFromCloud() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _pullFromCloud(prefs);
    } catch (_) {}
  }

  Future<void> _pullFromCloud(SharedPreferences prefs) async {
    try {
      if (Firebase.apps.isEmpty || FirebaseAuth.instance.currentUser == null) {
        return;
      }
      final shopUid = prefs.getString('active_shop_uid') ??
          prefs.getString('desktop_shop_uid');
      if (shopUid == null || shopUid.isEmpty || shopUid == 'local_pc_shop') {
        return;
      }
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(shopUid)
          .collection('config')
          .doc('pos_preferences')
          .get()
          .timeout(const Duration(seconds: 6));
      final cloudRaw = doc.data()?['pinned_product_ids'];
      if (cloudRaw is List && mounted) {
        final cloudIds = cloudRaw
            .map((e) => e is int ? e : int.tryParse('$e'))
            .whereType<int>()
            .toList();
        if (cloudIds.isNotEmpty) {
          final merged = <int>{...state, ...cloudIds}.toList();
          state = merged;
          await prefs.setStringList(
            _prefsKey,
            state.map((e) => e.toString()).toList(),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, state.map((e) => e.toString()).toList());
      _pushToCloud(prefs, state);
    } catch (_) {}
  }

  void _pushToCloud(SharedPreferences prefs, List<int> ids) {
    try {
      if (Firebase.apps.isEmpty || FirebaseAuth.instance.currentUser == null) {
        return;
      }
      final shopUid = prefs.getString('active_shop_uid') ??
          prefs.getString('desktop_shop_uid');
      if (shopUid == null || shopUid.isEmpty || shopUid == 'local_pc_shop') {
        return;
      }
      FirebaseFirestore.instance
          .collection('users')
          .doc(shopUid)
          .collection('config')
          .doc('pos_preferences')
          .set(
            {
              'pinned_product_ids': ids,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            SetOptions(merge: true),
          )
          .catchError((_) {});
    } catch (_) {}
  }

  bool isPinned(int productId) => state.contains(productId);

  Future<void> togglePin(int productId) async {
    if (state.contains(productId)) {
      state = state.where((id) => id != productId).toList();
    } else {
      state = [...state, productId];
    }
    await _save();
  }

  Future<void> setPinned(List<int> ids) async {
    state = ids.toSet().toList();
    await _save();
  }
}

final pinnedProductsProvider =
    StateNotifierProvider<PinnedProductsNotifier, List<int>>(
  (ref) => PinnedProductsNotifier(),
);

/// Persists optional highlight color (productId -> ARGB int) for pinned POS products.
class PinnedHighlightsNotifier extends StateNotifier<Map<int, int>> {
  PinnedHighlightsNotifier() : super(const {}) {
    _load();
  }

  static const String _prefsKey = 'pos_pinned_highlight_colors';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map && mounted) {
          final loaded = <int, int>{};
          decoded.forEach((k, v) {
            final pid = int.tryParse('$k');
            final colorVal = v is int ? v : int.tryParse('$v');
            if (pid != null && colorVal != null) {
              loaded[pid] = colorVal;
            }
          });
          if (state.isEmpty) {
            state = loaded;
          } else {
            state = {...loaded, ...state};
          }
        }
      }
      _pullFromCloud(prefs);
    } catch (_) {}
  }

  Future<void> refreshFromCloud() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _pullFromCloud(prefs);
    } catch (_) {}
  }

  Future<void> _pullFromCloud(SharedPreferences prefs) async {
    try {
      if (Firebase.apps.isEmpty || FirebaseAuth.instance.currentUser == null) {
        return;
      }
      final shopUid = prefs.getString('active_shop_uid') ??
          prefs.getString('desktop_shop_uid');
      if (shopUid == null || shopUid.isEmpty || shopUid == 'local_pc_shop') {
        return;
      }
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(shopUid)
          .collection('config')
          .doc('pos_preferences')
          .get()
          .timeout(const Duration(seconds: 6));
      final cloudRaw = doc.data()?['pinned_highlight_colors'];
      if (cloudRaw is Map && mounted) {
        final cloudMap = <int, int>{};
        cloudRaw.forEach((k, v) {
          final pid = int.tryParse('$k');
          final colorVal = v is int ? v : int.tryParse('$v');
          if (pid != null && colorVal != null) {
            cloudMap[pid] = colorVal;
          }
        });
        if (cloudMap.isNotEmpty) {
          state = {...cloudMap, ...state};
          final encoded = jsonEncode(
            state.map((k, v) => MapEntry('$k', v)),
          );
          await prefs.setString(_prefsKey, encoded);
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final strMap = state.map((k, v) => MapEntry('$k', v));
      await prefs.setString(_prefsKey, jsonEncode(strMap));
      _pushToCloud(prefs, strMap);
    } catch (_) {}
  }

  void _pushToCloud(SharedPreferences prefs, Map<String, int> strMap) {
    try {
      if (Firebase.apps.isEmpty || FirebaseAuth.instance.currentUser == null) {
        return;
      }
      final shopUid = prefs.getString('active_shop_uid') ??
          prefs.getString('desktop_shop_uid');
      if (shopUid == null || shopUid.isEmpty || shopUid == 'local_pc_shop') {
        return;
      }
      FirebaseFirestore.instance
          .collection('users')
          .doc(shopUid)
          .collection('config')
          .doc('pos_preferences')
          .set(
            {
              'pinned_highlight_colors': strMap,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            SetOptions(merge: true),
          )
          .catchError((_) {});
    } catch (_) {}
  }

  Future<void> setHighlight(int productId, int? colorValue) async {
    final next = Map<int, int>.from(state);
    if (colorValue == null) {
      next.remove(productId);
    } else {
      next[productId] = colorValue;
    }
    state = next;
    await _save();
  }
}

final pinnedHighlightsProvider =
    StateNotifierProvider<PinnedHighlightsNotifier, Map<int, int>>(
  (ref) => PinnedHighlightsNotifier(),
);
