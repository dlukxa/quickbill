import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/product.dart';
import 'product_provider.dart';
import 'branch_provider.dart';

class StockForecast {
  final int productId;
  final double dailyVelocity;
  final double daysRemaining;
  final double recommendedReorder;

  StockForecast({
    required this.productId,
    required this.dailyVelocity,
    required this.daysRemaining,
    required this.recommendedReorder,
  });

  bool get isCritical => daysRemaining < 3;
}

/// Provider for all products' sales velocities in a single batch query
final allProductsVelocityProvider = FutureProvider.autoDispose<Map<int, double>>((ref) async {
  final db = ref.watch(databaseServiceProvider);
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 0;
  return await db.getAllProductsSalesVelocity(branchId);
});

/// O(1) lookup map from product ID to Product (built once per catalog update)
final _productsByIdMapProvider = Provider.autoDispose<Map<int, Product>>((ref) {
  final products = ref.watch(productsProvider).value ?? const <Product>[];
  return {
    for (final p in products)
      if (p.id != null) p.id!: p,
  };
});

/// Provider for a specific product's stock forecast (O(1) in-memory lookup)
final productForecastProvider = Provider.autoDispose.family<StockForecast?, int>((ref, productId) {
  final productsMap = ref.watch(_productsByIdMapProvider);
  final velocitiesAsync = ref.watch(allProductsVelocityProvider);

  final product = productsMap[productId];
  final velocities = velocitiesAsync.value;
  if (product == null || velocities == null) return null;

  final double velocity = velocities[productId] ?? 0.0;
  if (velocity <= 0) {
    return StockForecast(
      productId: productId,
      dailyVelocity: 0,
      daysRemaining: double.infinity,
      recommendedReorder: 0,
    );
  }

  final double currentStock = product.calculatedStock;
  final double daysRemaining = currentStock / velocity;
  final double recommendedReorder = (velocity * 14) - currentStock;

  return StockForecast(
    productId: productId,
    dailyVelocity: velocity,
    daysRemaining: daysRemaining,
    recommendedReorder: recommendedReorder > 0 ? recommendedReorder : 0,
  );
});

/// Provider for all critical forecasts (stockout in < 3 days) computed in a single O(N) pass
final criticalForecastsProvider = FutureProvider.autoDispose<List<StockForecast>>((ref) async {
  final products = await ref.watch(productsProvider.future);
  final velocities = await ref.watch(allProductsVelocityProvider.future);

  final List<StockForecast> criticals = [];
  for (final product in products) {
    final pid = product.id;
    if (pid == null) continue;
    final velocity = velocities[pid] ?? 0.0;
    if (velocity <= 0) continue;

    final currentStock = product.calculatedStock;
    final daysRemaining = currentStock / velocity;
    if (daysRemaining < 3) {
      final recommendedReorder = (velocity * 14) - currentStock;
      criticals.add(
        StockForecast(
          productId: pid,
          dailyVelocity: velocity,
          daysRemaining: daysRemaining,
          recommendedReorder: recommendedReorder > 0 ? recommendedReorder : 0,
        ),
      );
    }
  }

  criticals.sort((a, b) => a.daysRemaining.compareTo(b.daysRemaining));
  return criticals;
});
