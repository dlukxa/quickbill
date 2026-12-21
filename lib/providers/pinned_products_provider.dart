import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
