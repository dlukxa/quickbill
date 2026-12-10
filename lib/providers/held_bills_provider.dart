import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/cart_item.dart';
import '../models/customer.dart';

/// Represents a temporarily parked (held) POS bill so the cashier can serve
/// the next customer in line and resume this cart later in one click.
class HeldBill {
  final String id;
  final String label;
  final List<CartItem> items;
  final Customer? customer;
  final double total;
  final DateTime parkedAt;

  const HeldBill({
    required this.id,
    required this.label,
    required this.items,
    this.customer,
    required this.total,
    required this.parkedAt,
  });

  int get itemCount => items.length;
}

class HeldBillsNotifier extends StateNotifier<List<HeldBill>> {
  HeldBillsNotifier() : super(const []);

  int _seq = 1;

  HeldBill holdBill({
    required List<CartItem> items,
    Customer? customer,
    String? customLabel,
  }) {
    final total = items.fold<double>(0.0, (sum, i) => sum + i.total);
    final bill = HeldBill(
      id: 'HOLD-${DateTime.now().millisecondsSinceEpoch}-${_seq++}',
      label: (customLabel != null && customLabel.trim().isNotEmpty)
          ? customLabel.trim()
          : (customer?.name ?? 'Bill #${_seq - 1}'),
      items: List<CartItem>.from(items),
      customer: customer,
      total: total,
      parkedAt: DateTime.now(),
    );
    state = [bill, ...state];
    return bill;
  }

  HeldBill? takeBill(String id) {
    final idx = state.indexWhere((b) => b.id == id);
    if (idx < 0) return null;
    final taken = state[idx];
    final next = List<HeldBill>.from(state)..removeAt(idx);
    state = next;
    return taken;
  }

  void removeBill(String id) {
    state = state.where((b) => b.id != id).toList();
  }

  void clearAll() {
    state = const [];
  }
}

final heldBillsProvider =
    StateNotifierProvider<HeldBillsNotifier, List<HeldBill>>(
  (ref) => HeldBillsNotifier(),
);
