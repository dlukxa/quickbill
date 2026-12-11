import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/smart_intelligence_service.dart';
import 'branch_provider.dart';

/// Combined Smart Dashboard bundle (Briefing, Run-Out, Expiry, Watchdog, Credit Risk)
final smartDashboardBundleProvider =
    FutureProvider.autoDispose<SmartDashboardBundle>((ref) async {
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return SmartIntelligenceService.instance.loadDashboardBundle(branchId);
});

/// Customer Credit Risk lookup map by customerId (used in POS & Customers views)
final customerCreditRiskMapProvider =
    FutureProvider.autoDispose<Map<int, CustomerCreditRisk>>((ref) async {
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  return SmartIntelligenceService.instance.getCustomerCreditRisks(branchId);
});

/// POS Frequently Bought Together suggestions keyed by sorted cart product IDs
final cartUpsellSuggestionsProvider =
    FutureProvider.autoDispose.family<List<SmartUpsellSuggestion>, String>((ref, key) async {
  if (key.isEmpty) return const [];
  final branchId = ref.watch(branchProvider).selectedBranch?.id ?? 1;
  final ids = key
      .split(',')
      .map((s) => int.tryParse(s))
      .whereType<int>()
      .toList();
  if (ids.isEmpty) return const [];
  return SmartIntelligenceService.instance.getUpsellSuggestionsForCart(
    branchId: branchId,
    cartProductIds: ids,
    limit: 3,
  );
});
