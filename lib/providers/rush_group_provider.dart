import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/cart_item.dart';
import '../widgets/pos/rush_group_panel.dart';

class RushGroupState {
  final bool isModeActive;
  final List<RushGroupEntry> entries;
  final int activeIndex;
  final int nextCustomerNumber;

  const RushGroupState({
    this.isModeActive = false,
    this.entries = const [],
    this.activeIndex = 0,
    this.nextCustomerNumber = 1,
  });

  RushGroupEntry? get activeEntry =>
      (activeIndex >= 0 && activeIndex < entries.length)
          ? entries[activeIndex]
          : null;

  RushGroupState copyWith({
    bool? isModeActive,
    List<RushGroupEntry>? entries,
    int? activeIndex,
    int? nextCustomerNumber,
  }) {
    return RushGroupState(
      isModeActive: isModeActive ?? this.isModeActive,
      entries: entries ?? this.entries,
      activeIndex: activeIndex ?? this.activeIndex,
      nextCustomerNumber: nextCustomerNumber ?? this.nextCustomerNumber,
    );
  }
}

/// Persistent Riverpod state for Desktop POS Rush Group Mode so switching
/// between POS (F1), Dashboard (F2), Inventory (F3), and Invoices (F4)
/// never loses active Rush Group cards, cash amounts, or settled ticks.
class RushGroupNotifier extends StateNotifier<RushGroupState> {
  RushGroupNotifier() : super(const RushGroupState());

  void syncActiveCart(List<CartItem> liveCart) {
    if (state.entries.isEmpty ||
        state.activeIndex < 0 ||
        state.activeIndex >= state.entries.length) {
      return;
    }
    final updated = List<RushGroupEntry>.from(state.entries);
    updated[state.activeIndex] = updated[state.activeIndex].copyWith(
      items: liveCart.map((c) => c.copyWith()).toList(),
    );
    state = state.copyWith(entries: updated);
  }

  /// Toggles Rush Group Mode. Returns the cart items that should be loaded
  /// into [cartProvider] (or null if cartProvider can stay as-is).
  List<CartItem>? toggleMode(List<CartItem> liveCart) {
    if (!state.isModeActive) {
      if (state.entries.isEmpty) {
        final first = RushGroupEntry(
          customerNumber: state.nextCustomerNumber,
          items: liveCart.map((c) => c.copyWith()).toList(),
        );
        state = state.copyWith(
          isModeActive: true,
          entries: [first],
          activeIndex: 0,
          nextCustomerNumber: state.nextCustomerNumber + 1,
        );
        return null;
      } else {
        final idx = state.activeIndex.clamp(0, state.entries.length - 1);
        state = state.copyWith(isModeActive: true, activeIndex: idx);
        return state.entries[idx].items.map((c) => c.copyWith()).toList();
      }
    } else {
      syncActiveCart(liveCart);
      state = state.copyWith(isModeActive: false);
      return null;
    }
  }

  /// Selects another group card and returns its items to load into [cartProvider].
  List<CartItem>? selectGroup(int newIndex, List<CartItem> liveCart) {
    if (newIndex < 0 || newIndex >= state.entries.length) return null;
    if (newIndex == state.activeIndex) return null;
    syncActiveCart(liveCart);
    state = state.copyWith(activeIndex: newIndex);
    return state.entries[newIndex].items.map((c) => c.copyWith()).toList();
  }

  /// Saves current active group's items and inserts a fresh empty group at the TOP
  /// so the cashier never has to scroll down to bill the next customer.
  ///
  /// If an empty group already exists, selects it instead of creating a duplicate
  /// empty card. Returns `true` if a new or existing empty group was activated.
  bool addNewGroup(List<CartItem> liveCart) {
    syncActiveCart(liveCart);
    final existingEmptyIdx =
        state.entries.indexWhere((e) => e.items.isEmpty);
    if (existingEmptyIdx != -1) {
      if (existingEmptyIdx == 0 && state.activeIndex == 0) {
        return false; // Already on the top empty Quick Bill — do nothing
      }
      final updated = List<RushGroupEntry>.from(state.entries);
      if (existingEmptyIdx != 0) {
        final emptyEntry = updated.removeAt(existingEmptyIdx);
        updated.insert(0, emptyEntry);
      }
      state = state.copyWith(entries: updated, activeIndex: 0);
      return true;
    }

    final updated = List<RushGroupEntry>.from(state.entries)
      ..insert(
        0,
        RushGroupEntry(
          customerNumber: state.nextCustomerNumber,
          items: const [],
        ),
      );
    state = state.copyWith(
      entries: updated,
      activeIndex: 0,
      nextCustomerNumber: state.nextCustomerNumber + 1,
    );
    return true;
  }

  void updateCashGiven(int index, double? cashVal) {
    if (index < 0 || index >= state.entries.length) return;
    final updated = List<RushGroupEntry>.from(state.entries);
    updated[index] = cashVal == null
        ? updated[index].copyWith(clearCashGiven: true)
        : updated[index].copyWith(cashGiven: cashVal);
    state = state.copyWith(entries: updated);
  }

  /// Toggles settled state on [index] and returns the updated entry.
  RushGroupEntry? toggleSettled(int index) {
    if (index < 0 || index >= state.entries.length) return null;
    final updated = List<RushGroupEntry>.from(state.entries);
    final next = updated[index].copyWith(
      changeSettled: !updated[index].changeSettled,
    );
    updated[index] = next;
    state = state.copyWith(entries: updated);
    return next;
  }

  /// Removes a group card and returns the items of the newly active group.
  List<CartItem> removeGroup(int index, List<CartItem> liveCart) {
    if (index < 0 || index >= state.entries.length) return liveCart;
    syncActiveCart(liveCart);
    final updated = List<RushGroupEntry>.from(state.entries)..removeAt(index);
    if (updated.isEmpty) {
      const fresh = RushGroupEntry(customerNumber: 1, items: []);
      state = state.copyWith(
        entries: [fresh],
        activeIndex: 0,
        nextCustomerNumber: 2,
      );
      return const [];
    }
    final nextActive = state.activeIndex >= updated.length
        ? updated.length - 1
        : state.activeIndex;
    state = state.copyWith(entries: updated, activeIndex: nextActive);
    return updated[nextActive].items.map((c) => c.copyWith()).toList();
  }

  /// Resets all groups after saving the combined bill (keeps #1 ready if mode is active).
  void resetAfterSave() {
    if (state.isModeActive) {
      state = const RushGroupState(
        isModeActive: true,
        entries: [RushGroupEntry(customerNumber: 1, items: [])],
        activeIndex: 0,
        nextCustomerNumber: 2,
      );
    } else {
      state = const RushGroupState();
    }
  }
}

final rushGroupProvider =
    StateNotifierProvider<RushGroupNotifier, RushGroupState>(
  (ref) => RushGroupNotifier(),
);
