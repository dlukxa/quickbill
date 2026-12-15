import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../screens/stock/add_product_screen.dart';
import '../../services/missing_items_service.dart';
import '../../utils/formatters.dart';

/// End-of-day review dialog for unlisted custom items (`F4`) sold during rush
/// hour, allowing 1-click registration into permanent Inventory.
class MissingItemsDialog extends ConsumerStatefulWidget {
  const MissingItemsDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const MissingItemsDialog(),
    );
  }

  @override
  ConsumerState<MissingItemsDialog> createState() => _MissingItemsDialogState();
}

class _MissingItemsDialogState extends ConsumerState<MissingItemsDialog> {
  List<MissingInventoryItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final branchId = ref.read(currentBranchIdProvider);
    final list = await MissingItemsService.instance.getItems(branchId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _addToInventory(MissingInventoryItem item) async {
    final branchId = ref.read(currentBranchIdProvider);
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AddProductScreen(
          initialName: item.name,
        ),
      ),
    );
    if (saved == true) {
      await MissingItemsService.instance.removeItem(branchId, item.id);
      ref.invalidate(productsProvider);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSi = ref.watch(settingsProvider).languageCode == 'si';
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);
    final cardBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final timeFmt = DateFormat('MMM dd, HH:mm');

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: 620,
        height: 540,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.playlist_add_check_rounded,
                      color: Color(0xFFF59E0B),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isSi
                              ? 'System එකේ නැතිව විකුණපු භාණ්ඩ (${_items.length})'
                              : 'Unlisted Items Sold (${_items.length})',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                        Text(
                          isSi
                              ? 'කඩිමුඩියේ F4 (Custom Item) මගින් විකුණූ භාණ්ඩ — හවසට Inventory එකට දාගන්න'
                              : 'Items billed via F4 during rush hour — register them into Inventory here',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 11.5,
                            color: textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_items.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        final branchId = ref.read(currentBranchIdProvider);
                        await MissingItemsService.instance.clearAll(branchId);
                        await _load();
                      },
                      child: Text(
                        isSi ? 'සියල්ල Clear' : 'Clear All',
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _items.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 48,
                                  color: AppTheme.primaryGreen.withValues(alpha: 0.7),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  isSi
                                      ? 'Inventory එකට දාන්න ඉතිරි භාණ්ඩ නැත!'
                                      : 'No pending unlisted items to add!',
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final item = _items[idx];
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: border),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.name,
                                            style: GoogleFonts.notoSansSinhala(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${Formatters.currency(item.price)}  •  ${isSi ? "විකුණූ වාර" : "Sold"}: ${item.timesSold} (${Formatters.quantity(item.soldQty)})  •  ${timeFmt.format(item.lastSoldAt)}',
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              color: textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.primaryGreen,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                      ),
                                      onPressed: () => _addToInventory(item),
                                      icon: const Icon(Icons.add_rounded,
                                          size: 16),
                                      label: Text(
                                        isSi ? 'Inventory දාන්න' : 'Add to Stock',
                                        style: GoogleFonts.notoSansSinhala(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: isSi ? 'ඉවත් කරන්න' : 'Dismiss',
                                      icon: const Icon(Icons.close_rounded,
                                          size: 18, color: Colors.grey),
                                      onPressed: () async {
                                        final branchId =
                                            ref.read(currentBranchIdProvider);
                                        await MissingItemsService.instance
                                            .removeItem(branchId, item.id);
                                        await _load();
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
