import '../models/product.dart';
import '../models/product_batch.dart';

enum AllocationPolicy {
  fefo, // First Expiry, First Out (NULL expiry last)
  fifo, // First In, First Out (createdAt ASC)
}

class BatchAllocationLine {
  final ProductBatch batch;
  final double quantity; // In product base unit
  final double unitPrice; // Selling price per base unit

  const BatchAllocationLine({
    required this.batch,
    required this.quantity,
    required this.unitPrice,
  });

  double get lineTotal => quantity * unitPrice;
}

class BatchAllocationResult {
  final List<BatchAllocationLine> allocations;
  final double requestedQuantity;
  final double totalAllocated;
  final double shortfall;
  final bool hasMixedPrices;

  const BatchAllocationResult({
    required this.allocations,
    required this.requestedQuantity,
    required this.totalAllocated,
    required this.shortfall,
    required this.hasMixedPrices,
  });

  bool get isSufficient => shortfall <= 0.0001;
}

/// Shared FEFO/FIFO batch allocation engine used by POS, Cart, and Checkout.
class BatchAllocationService {
  BatchAllocationService._();

  /// Returns true if [batch] is expired relative to [now] (date-level check).
  static bool isBatchExpired(ProductBatch batch, {DateTime? now}) {
    if (batch.expiryDate == null) return false;
    final ref = now ?? DateTime.now();
    final todayMidnight = DateTime(ref.year, ref.month, ref.day);
    final expDate = DateTime(
      batch.expiryDate!.year,
      batch.expiryDate!.month,
      batch.expiryDate!.day,
    );
    return expDate.isBefore(todayMidnight);
  }

  /// Filters to active, non-deleted, non-expired batches with stock > 0,
  /// sorted according to [policy].
  static List<ProductBatch> getEligibleBatches(
    List<ProductBatch> batches, {
    AllocationPolicy policy = AllocationPolicy.fefo,
    DateTime? now,
  }) {
    final eligible = batches
        .where((b) => !b.deleted && b.stock > 0 && !isBatchExpired(b, now: now))
        .toList();

    eligible.sort((a, b) {
      if (policy == AllocationPolicy.fefo) {
        if (a.expiryDate == null && b.expiryDate != null) return 1;
        if (a.expiryDate != null && b.expiryDate == null) return -1;
        if (a.expiryDate != null && b.expiryDate != null) {
          final cmp = a.expiryDate!.compareTo(b.expiryDate!);
          if (cmp != 0) return cmp;
        }
      }
      final createdCmp = a.createdAt.compareTo(b.createdAt);
      if (createdCmp != 0) return createdCmp;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });

    return eligible;
  }

  /// Returns true if eligible batches have more than one distinct selling price.
  static bool hasDistinctSellingPrices(
    Product product,
    List<ProductBatch> eligibleBatches,
  ) {
    if (eligibleBatches.length <= 1) return false;
    final prices = eligibleBatches
        .map((b) => b.sellingPrice ?? product.price)
        .toSet();
    return prices.length > 1;
  }

  /// Allocates [requestedBaseQuantity] across [batches] using [policy].
  static BatchAllocationResult allocate({
    required Product product,
    required List<ProductBatch> batches,
    required double requestedBaseQuantity,
    AllocationPolicy policy = AllocationPolicy.fefo,
    DateTime? now,
  }) {
    if (requestedBaseQuantity <= 0) {
      return BatchAllocationResult(
        allocations: const [],
        requestedQuantity: requestedBaseQuantity,
        totalAllocated: 0.0,
        shortfall: 0.0,
        hasMixedPrices: false,
      );
    }

    final eligible = getEligibleBatches(batches, policy: policy, now: now);
    final allocations = <BatchAllocationLine>[];
    double remaining = requestedBaseQuantity;
    double allocated = 0.0;

    for (final batch in eligible) {
      if (remaining <= 0.0001) break;
      final take = remaining > batch.stock ? batch.stock : remaining;
      if (take <= 0) continue;

      allocations.add(
        BatchAllocationLine(
          batch: batch,
          quantity: take,
          unitPrice: batch.sellingPrice ?? product.price,
        ),
      );
      allocated += take;
      remaining -= take;
    }

    final distinctPrices = allocations.map((a) => a.unitPrice).toSet();
    return BatchAllocationResult(
      allocations: allocations,
      requestedQuantity: requestedBaseQuantity,
      totalAllocated: allocated,
      shortfall: remaining > 0.0001 ? remaining : 0.0,
      hasMixedPrices: distinctPrices.length > 1,
    );
  }
}
