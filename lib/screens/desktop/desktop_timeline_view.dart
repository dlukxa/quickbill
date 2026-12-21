import 'dart:async';
import 'package:flutter/material.dart';
import '../../config/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../providers/branch_provider.dart';
import '../../providers/preference_provider.dart';
import '../../services/database_service.dart';
import '../../utils/formatters.dart';
import '../../utils/pos_l10n.dart';
import '../../widgets/sinhala_transliteration_input.dart';
import '../returns/sales_history_screen.dart';

/// Unified chronological vertical Timeline of all business events in QuickBill:
/// Sales, Purchases/GRNs, Stock/Batch movements, Distributor Returns,
/// Expired/Damaged Wastage, Customer Returns, Expenses, and Credit Payments.
/// Loads incrementally in pages as the user scrolls down.
class DesktopTimelineView extends ConsumerStatefulWidget {
  const DesktopTimelineView({super.key});

  @override
  ConsumerState<DesktopTimelineView> createState() =>
      _DesktopTimelineViewState();
}

class _DesktopTimelineViewState extends ConsumerState<DesktopTimelineView> {
  static const int _pageSize = 15;

  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  Timer? _searchDebounce;

  String _selectedFilter = 'all';
  int _activeBranchId = 1;
  int _loadGeneration = 0;

  final List<Map<String, dynamic>> _events = [];
  bool _isInitialLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _activeBranchId = ref.read(currentBranchIdProvider);
      _resetAndLoad();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _isLoadingMore || _isInitialLoading || !_hasMore) {
      return;
    }
    final pos = _scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 180) {
      _loadMore();
    }
  }

  Future<void> _resetAndLoad() async {
    final gen = ++_loadGeneration;
    setState(() {
      _events.clear();
      _isInitialLoading = true;
      _isLoadingMore = false;
      _hasMore = true;
      _error = null;
    });

    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }

    try {
      final page = await DatabaseService.instance.getActivityTimeline(
        branchId: _activeBranchId,
        limit: _pageSize,
        offset: 0,
        ascending: false,
        filter: _selectedFilter,
        searchQuery: _searchCtrl.text,
      );
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _events.addAll(page);
        _hasMore = page.length == _pageSize;
        _isInitialLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _error = e.toString();
        _isInitialLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || _isInitialLoading || !_hasMore) return;
    final gen = _loadGeneration;
    setState(() => _isLoadingMore = true);

    try {
      final page = await DatabaseService.instance.getActivityTimeline(
        branchId: _activeBranchId,
        limit: _pageSize,
        offset: _events.length,
        ascending: false,
        filter: _selectedFilter,
        searchQuery: _searchCtrl.text,
      );
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _events.addAll(page);
        _hasMore = page.length == _pageSize;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _error = e.toString();
        _isLoadingMore = false;
      });
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _resetAndLoad();
    });
  }

  (String label, IconData icon, Color color) _metaForType(
    String type,
    PosL10n posL10n,
  ) {
    final label = posL10n.timelineEventTypeLabel(type);
    return switch (type) {
      'sale' => (label, Icons.point_of_sale_rounded, const Color(0xFF10B981)),
      'purchase' => (label, Icons.local_shipping_rounded, const Color(0xFF2563EB)),
      'supplier_return' => (label, Icons.assignment_return_rounded, Colors.orange),
      'wastage' => (label, Icons.delete_sweep_rounded, Colors.redAccent),
      'customer_return' => (label, Icons.replay_rounded, Colors.deepOrange),
      'expense' => (label, Icons.payments_rounded, const Color(0xFF8B5CF6)),
      'customer_payment' => (label, Icons.account_balance_wallet_rounded, Colors.teal),
      _ => (label, Icons.inventory_2_rounded, Colors.blueGrey),
    };
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final branchId = ref.watch(currentBranchIdProvider);
    final settings = ref.watch(settingsProvider);
    final posL10n = PosL10n.of(settings.languageCode);
    if (branchId != _activeBranchId) {
      _activeBranchId = branchId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _resetAndLoad();
      });
    }

    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white60 : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: bg,
      body: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(bottom: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                const Icon(Icons.timeline_rounded, color: Color(0xFF10B981), size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        posL10n.timelineTitle,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                      Text(
                        posL10n.timelineSubtitle,
                        style: GoogleFonts.inter(fontSize: 12.5, color: textSecondary),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFF10B981).withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.arrow_downward_rounded,
                          size: 14, color: Color(0xFF10B981)),
                      const SizedBox(width: 5),
                      Text(
                        posL10n.newestFirstLabel,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                IconButton(
                  tooltip: 'Refresh Timeline',
                  onPressed: _resetAndLoad,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),

          // Filter & Search bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(bottom: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 40,
                    child: SinglishTextField(
                      controller: _searchCtrl,
                      showSuggestionBanner: false,
                      onChanged: _onSearchChanged,
                      decoration: InputDecoration(
                        hintText: posL10n.timelineSearchHint,
                        prefixIcon: const Icon(Icons.search, size: 18),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        isDense: true,
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _resetAndLoad();
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 4,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final key in const [
                          'all',
                          'sale',
                          'purchase',
                          'stock_all',
                          'returns',
                          'expense',
                          'customer_payment',
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(posL10n.timelineFilterLabel(key)),
                              selected: _selectedFilter == key,
                              onSelected: (_) {
                                if (_selectedFilter == key) return;
                                setState(() => _selectedFilter = key);
                                _resetAndLoad();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Incremental Chronological Timeline List
          Expanded(
            child: _buildBody(
              posL10n: posL10n,
              cardBg: cardBg,
              borderColor: borderColor,
              textPrimary: textPrimary,
              textSecondary: textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody({
    required PosL10n posL10n,
    required Color cardBg,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    if (_isInitialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _events.isEmpty) {
      return Center(child: Text('Error loading timeline: $_error'));
    }
    if (_events.isEmpty) {
      return Center(
        child: Text(
          posL10n.timelineEmpty,
          style: TextStyle(color: textSecondary),
        ),
      );
    }

    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      itemCount: _events.length + 1,
      itemBuilder: (context, idx) {
        if (idx == _events.length) {
          return _buildFooter(posL10n, textSecondary);
        }

        final ev = _events[idx];
        final type = (ev['event_type'] as String?) ?? 'stock';
        final title = (ev['title'] as String?) ?? '';
        final subtitle = (ev['subtitle'] as String?) ?? '';
        final amount = (ev['amount'] as num?)?.toDouble() ?? 0.0;
        final refCode = (ev['ref_code'] ?? '').toString();
        final isSaleClickable = type == 'sale' && refCode.isNotEmpty;
        final timeStr = (ev['event_time'] as String?) ?? '';
        final dt = DateTime.tryParse(timeStr);
        final formattedTime = dt != null
            ? DateFormat('yyyy-MM-dd  hh:mm a').format(dt)
            : timeStr;
        final (label, icon, color) = _metaForType(type, posL10n);
        final isLast = idx == _events.length - 1 && !_hasMore;
        final curBucket = dt != null ? _sixHourBucketKey(dt) : '';
        final prevDt = idx > 0
            ? DateTime.tryParse((_events[idx - 1]['event_time'] as String?) ?? '')
            : null;
        final prevBucket = prevDt != null ? _sixHourBucketKey(prevDt) : '';
        final showBucketHeader = dt != null && (idx == 0 || curBucket != prevBucket);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showBucketHeader)
              _buildSixHourHeader(
                dt,
                posL10n.isSi,
                Theme.of(context).brightness == Brightness.dark,
                textSecondary,
              ),
            IntrinsicHeight(
              child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Timeline vertical line & node
              SizedBox(
                width: 44,
                child: Column(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Icon(icon, size: 17, color: color),
                    ),
                    if (!isLast)
                      Expanded(
                        child: Container(
                          width: 2,
                          color: borderColor,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Event card
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: InkWell(
                    onTap: isSaleClickable
                        ? () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => SalesHistoryScreen(
                                  initialSearchQuery: refCode,
                                ),
                              ),
                            );
                          }
                        : null,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSaleClickable
                              ? color.withValues(alpha: 0.35)
                              : borderColor,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: color.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: color,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      formattedTime,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: textSecondary,
                                      ),
                                    ),
                                    if (isSaleClickable) ...[
                                      const SizedBox(width: 8),
                                      Text(
                                        posL10n.isSi
                                            ? 'බිල බලන්න →'
                                            : 'View Bill →',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: color,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  title,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    color: textPrimary,
                                  ),
                                ),
                                if (subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (amount > 0)
                            Text(
                              Formatters.currency(amount),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 14.5,
                                fontWeight: FontWeight.bold,
                                color: color,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
          ],
        );
      },
    );
  }

  String _sixHourBucketKey(DateTime dt) {
    final slot = dt.hour ~/ 6; // 0: 0-6, 1: 6-12, 2: 12-18, 3: 18-24
    return '${dt.year}-${dt.month}-${dt.day}#$slot';
  }

  Widget _buildSixHourHeader(
    DateTime dt,
    bool isSi,
    bool isDark,
    Color textSecondary,
  ) {
    final dateStr = DateFormat('yyyy-MM-dd (EEE)').format(dt);
    final slot = dt.hour ~/ 6;
    final String windowLabel;
    if (isSi) {
      windowLabel = switch (slot) {
        0 => 'අලුයම (12 AM – 6 AM)',
        1 => 'උදෑසන (6 AM – 12 PM)',
        2 => 'දහවල් / සවස (12 PM – 6 PM)',
        _ => 'රාත්‍රී (6 PM – 12 AM)',
      };
    } else {
      windowLabel = switch (slot) {
        0 => 'Night / Early (12 AM – 6 AM)',
        1 => 'Morning (6 AM – 12 PM)',
        2 => 'Afternoon / Evening (12 PM – 6 PM)',
        _ => 'Night (6 PM – 12 AM)',
      };
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreen.withValues(alpha: isDark ? 0.14 : 0.10),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppTheme.primaryGreen.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.schedule_rounded, size: 14, color: AppTheme.primaryGreen),
                const SizedBox(width: 6),
                Text(
                  '$dateStr  •  $windowLabel',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Divider(
              height: 1,
              color: textSecondary.withValues(alpha: 0.2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(PosL10n posL10n, Color textSecondary) {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }
    if (_hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: _loadMore,
            icon: const Icon(Icons.expand_more_rounded, size: 18),
            label: Text(posL10n.timelineLoadMore),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: Text(
          posL10n.timelineShowingAll(_events.length),
          style: TextStyle(fontSize: 12, color: textSecondary),
        ),
      ),
    );
  }
}
