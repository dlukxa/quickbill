import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/product.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../providers/product_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';

/// Bulk Zero-Stock Cleanup (Soft-Archive) Dialog.
/// Lets shop owners safely archive unused 0-stock items in 1 click without
/// breaking historical bills/reports. Archived items can always be restored later.
class ZeroStockCleanupDialog extends ConsumerStatefulWidget {
  final List<Product> products;

  const ZeroStockCleanupDialog({super.key, required this.products});

  static Future<void> show(BuildContext context, List<Product> products) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ZeroStockCleanupDialog(products: products),
    );
  }

  @override
  ConsumerState<ZeroStockCleanupDialog> createState() =>
      _ZeroStockCleanupDialogState();
}

class _ZeroStockCleanupDialogState
    extends ConsumerState<ZeroStockCleanupDialog> {
  bool _onlyUnused30Days = false;
  bool _isLoading = true;
  bool _isArchiving = false;
  Set<int> _recentlySoldIds = {};
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _loadRecentlySold();
  }

  Future<void> _loadRecentlySold() async {
    final db = await DatabaseService.instance.database;
    final branchId = ref.read(currentBranchIdProvider);
    final cutoff = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT DISTINCT si.product_id
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      WHERE s.branch_id = ? AND s.deleted = 0 AND s.created_at >= ?
    ''', [branchId, cutoff]);

    if (!mounted) return;
    setState(() {
      _recentlySoldIds = rows
          .map((r) => (r['product_id'] as num?)?.toInt())
          .whereType<int>()
          .toSet();
      _isLoading = false;
    });
  }

  List<Product> _getCandidates() {
    return widget.products.where((p) {
      if (p.deleted || p.type != 'product' || p.id == null) return false;
      if (p.calculatedStock > 0) return false;
      if (_onlyUnused30Days && _recentlySoldIds.contains(p.id)) return false;
      return true;
    }).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<void> _archiveSelected() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _isArchiving = true);
    try {
      final actions = ref.read(productActionsProvider);
      final count = _selectedIds.length;
      for (final id in _selectedIds) {
        await actions.deleteProduct(id);
      }
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ref.read(settingsProvider).languageCode == 'si'
                  ? 'භාණ්ඩ $count ක් ආරක්ෂිතව Archive කළා (Archived Products තුළින් ඕනෑම වෙලාවක නැවත ගත හැක).'
                  : 'Archived $count zero-stock item(s). You can restore them anytime from Archived Products.',
            ),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archive error: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _isArchiving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = PosL10n.of(ref.watch(settingsProvider).languageCode);
    final candidates = _getCandidates();
    final allSelected = candidates.isNotEmpty &&
        candidates.every((p) => _selectedIds.contains(p.id));

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 720,
        height: 580,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.archive_rounded, color: Colors.orange, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.isSi
                              ? '0-තොග / භාවිතයේ නැති භාණ්ඩ Archive කරන්න'
                              : 'Clean Up Unused 0-Stock Items (Archive)',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.isSi
                              ? 'පරණ බිල් වලට කිසිම හානියක් නොවී POS හා තොග ලැයිස්තුවෙන් ඉවත් වේ — ඕනෑම වෙලාවක Restore කළ හැක'
                              : 'Safely hides 0-stock items from POS & Inventory without affecting old bills — restorable anytime',
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 11.5,
                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _isArchiving ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'සියලුම 0-තොග' : 'All 0-Stock'),
                    selected: !_onlyUnused30Days,
                    onSelected: (_) => setState(() => _onlyUnused30Days = false),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(l10n.isSi ? 'දින 30+ නොවිකිණුණු 0-තොග' : 'Unused 30+ Days (0-Stock)'),
                    selected: _onlyUnused30Days,
                    onSelected: (_) => setState(() => _onlyUnused30Days = true),
                  ),
                  const Spacer(),
                  if (candidates.isNotEmpty)
                    TextButton.icon(
                      icon: Icon(
                        allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
                        size: 16,
                      ),
                      label: Text(
                        allSelected
                            ? (l10n.isSi ? 'සියල්ල ඉවත් කරන්න' : 'Unselect All')
                            : (l10n.isSi ? 'සියල්ල තෝරන්න (${candidates.length})' : 'Select All (${candidates.length})'),
                      ),
                      onPressed: () {
                        setState(() {
                          if (allSelected) {
                            for (final p in candidates) {
                              _selectedIds.remove(p.id);
                            }
                          } else {
                            for (final p in candidates) {
                              _selectedIds.add(p.id!);
                            }
                          }
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : candidates.isEmpty
                        ? Center(
                            child: Text(
                              l10n.isSi
                                  ? 'ඉවත් කිරීමට 0-තොග භාණ්ඩ කිසිවක් නැත!'
                                  : 'No 0-stock items found matching this filter!',
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: candidates.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final p = candidates[idx];
                              final checked = _selectedIds.contains(p.id);
                              final soldRecently = _recentlySoldIds.contains(p.id);
                              return CheckboxListTile(
                                dense: true,
                                value: checked,
                                activeColor: Colors.orange,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  side: BorderSide(
                                    color: checked
                                        ? Colors.orange.withValues(alpha: 0.6)
                                        : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                                  ),
                                ),
                                tileColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                title: Text(
                                  p.name,
                                  style: GoogleFonts.notoSansSinhala(fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                subtitle: Text(
                                  '${p.category ?? 'Uncategorized'} • ${Formatters.currency(p.price)} • ${soldRecently ? (l10n.isSi ? 'මෑතකදී විකිණී ඇත' : 'Sold in last 30d') : (l10n.isSi ? 'දින 30+ විකිණී නැත' : 'No sales 30+ days')}',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                onChanged: (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedIds.add(p.id!);
                                    } else {
                                      _selectedIds.remove(p.id);
                                    }
                                  });
                                },
                              );
                            },
                          ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    l10n.isSi
                        ? 'තෝරාගත් භාණ්ඩ: ${_selectedIds.length}'
                        : 'Selected: ${_selectedIds.length} item(s)',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _isArchiving ? null : () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: (_isArchiving || _selectedIds.isEmpty) ? null : _archiveSelected,
                    icon: _isArchiving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.archive_rounded, size: 17),
                    label: Text(
                      l10n.isSi
                          ? 'තෝරාගත් (${_selectedIds.length}) Archive කරන්න'
                          : 'Archive Selected (${_selectedIds.length})',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
