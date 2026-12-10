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
      state = raw.map(int.tryParse).whereType<int>().toList();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, state.map((e) => e.toString()).toList());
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
