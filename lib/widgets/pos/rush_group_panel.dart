import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../config/theme.dart';
import '../../models/cart_item.dart';

/// Represents one customer / cluster inside Rush Group Mode.
/// Each card lives vertically one below another and holds its own items,
/// cash given, live change due, and 1-tap settled state.
class RushGroupEntry {
  final int customerNumber;
  final List<CartItem> items;
  final double? cashGiven;
  final bool changeSettled;

  const RushGroupEntry({
    required this.customerNumber,
    required this.items,
    this.cashGiven,
    this.changeSettled = false,
  });

  double get total => items.fold<double>(0.0, (s, c) => s + c.total);

  double get changeDue {
    if (cashGiven == null) return 0.0;
    return (cashGiven! - total).clamp(0.0, double.infinity);
  }

  bool get hasCashGiven => cashGiven != null && cashGiven! > 0;

  bool get isShort => hasCashGiven && (cashGiven! + 0.009 < total);

  RushGroupEntry copyWith({
    List<CartItem>? items,
    double? cashGiven,
    bool clearCashGiven = false,
    bool? changeSettled,
  }) {
    return RushGroupEntry(
      customerNumber: customerNumber,
      items: items ?? this.items,
      cashGiven: clearCashGiven ? null : (cashGiven ?? this.cashGiven),
      changeSettled: changeSettled ?? this.changeSettled,
    );
  }
}

/// Vertical list of customer group cards (`#1`, `#2`, `#3`...) stacked top-to-bottom.
/// Tapping any card selects it as the active target for barcode scans / product taps.
/// Each card has its own inline Cash Given + Change Due + 1-Tap "බේරුවා (Settled)" toggle.
class RushGroupVerticalList extends StatelessWidget {
  final List<RushGroupEntry> entries;
  final int activeIndex;
  final List<CartItem> liveActiveCart;
  final bool isDark;
  final bool isSi;
  final ScrollController? scrollController;
  final void Function(String barcode)? onBarcodeScanned;
  final void Function(int index) onSelectGroup;
  final void Function(int index, double? cashGiven) onUpdateCashGiven;
  final void Function(int index) onToggleSettled;
  final void Function(int index) onRemoveGroup;
  final void Function(int itemIndex, double delta) onAdjustActiveItemQty;
  final void Function(int itemIndex) onRemoveActiveItem;
  final VoidCallback onAddNewGroup;

  const RushGroupVerticalList({
    super.key,
    required this.entries,
    required this.activeIndex,
    required this.liveActiveCart,
    required this.isDark,
    required this.isSi,
    this.scrollController,
    this.onBarcodeScanned,
    required this.onSelectGroup,
    required this.onUpdateCashGiven,
    required this.onToggleSettled,
    required this.onRemoveGroup,
    required this.onAdjustActiveItemQty,
    required this.onRemoveActiveItem,
    required this.onAddNewGroup,
  });

  @override
  Widget build(BuildContext context) {
    final nextNum = entries.isEmpty
        ? 1
        : entries.fold<int>(
                0, (maxN, e) => e.customerNumber > maxN ? e.customerNumber : maxN) +
            1;

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
      itemCount: entries.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OutlinedButton.icon(
              onPressed: onAddNewGroup,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFF59E0B),
                side: BorderSide(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.65),
                  width: 1.3,
                ),
                backgroundColor: const Color(0xFFF59E0B)
                    .withValues(alpha: isDark ? 0.08 : 0.06),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
              label: Text(
                isSi
                    ? '+ ඊළඟ කෙටි බිල (#$nextNum)  [Shift]'
                    : '+ Next Quick Bill (#$nextNum)  [Shift]',
                style: GoogleFonts.notoSansSinhala(
                  fontSize: 12.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          );
        }

        final entryIndex = index - 1;
        final isActive = entryIndex == activeIndex;
        final rawEntry = entries[entryIndex];
        final displayEntry = isActive
            ? rawEntry.copyWith(items: liveActiveCart)
            : rawEntry;

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _RushGroupCard(
            key: ValueKey('rush_group_${rawEntry.customerNumber}'),
            entry: displayEntry,
            isActive: isActive,
            isDark: isDark,
            isSi: isSi,
            canRemove: entries.length > 1 || displayEntry.items.isNotEmpty,
            onTapCard: () => onSelectGroup(entryIndex),
            onUpdateCashGiven: (v) => onUpdateCashGiven(entryIndex, v),
            onToggleSettled: () => onToggleSettled(entryIndex),
            onRemoveGroup: () => onRemoveGroup(entryIndex),
            onAdjustItemQty: isActive ? onAdjustActiveItemQty : null,
            onRemoveItem: isActive ? onRemoveActiveItem : null,
            onBarcodeScanned: onBarcodeScanned,
          ),
        );
      },
    );
  }
}

class _RushGroupCard extends StatefulWidget {
  final RushGroupEntry entry;
  final bool isActive;
  final bool isDark;
  final bool isSi;
  final bool canRemove;
  final VoidCallback onTapCard;
  final void Function(double? cashGiven) onUpdateCashGiven;
  final VoidCallback onToggleSettled;
  final VoidCallback onRemoveGroup;
  final void Function(int itemIndex, double delta)? onAdjustItemQty;
  final void Function(int itemIndex)? onRemoveItem;
  final void Function(String barcode)? onBarcodeScanned;

  const _RushGroupCard({
    super.key,
    required this.entry,
    required this.isActive,
    required this.isDark,
    required this.isSi,
    required this.canRemove,
    required this.onTapCard,
    required this.onUpdateCashGiven,
    required this.onToggleSettled,
    required this.onRemoveGroup,
    this.onAdjustItemQty,
    this.onRemoveItem,
    this.onBarcodeScanned,
  });

  @override
  State<_RushGroupCard> createState() => _RushGroupCardState();
}

class _RushGroupCardState extends State<_RushGroupCard> {
  late final TextEditingController _cashCtrl;
  late final FocusNode _cashFocusNode;
  final StringBuffer _burstBuf = StringBuffer();
  DateTime? _burstLastKey;
  String _textBeforeBurst = '';
  bool _burstActive = false;

  @override
  void initState() {
    super.initState();
    _cashCtrl = TextEditingController(
      text: widget.entry.cashGiven != null
          ? _fmtNum(widget.entry.cashGiven!)
          : '',
    );
    _cashFocusNode = FocusNode(onKeyEvent: _handleCashKeyEvent);
  }

  KeyEventResult _handleCashKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final isShiftKey = key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.shift;
    // Allow standalone Shift taps to bubble up to DesktopPosScreen so a new
    // Quick Bill box opens even if Cash Given is focused.
    if (isShiftKey) {
      return KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      if (_burstActive &&
          _burstBuf.length >= 6 &&
          widget.onBarcodeScanned != null) {
        final code = _burstBuf.toString().trim();
        final restoredText = _textBeforeBurst;
        _burstBuf.clear();
        _burstLastKey = null;
        _burstActive = false;
        _textBeforeBurst = '';

        _cashCtrl.text = restoredText;
        _cashCtrl.selection = TextSelection.collapsed(
          offset: restoredText.length,
        );
        widget.onUpdateCashGiven(
          double.tryParse(restoredText.replaceAll(',', '').trim()),
        );
        _cashFocusNode.unfocus();
        widget.onBarcodeScanned!(code);
        return KeyEventResult.handled;
      }
      _burstBuf.clear();
      _burstLastKey = null;
      _burstActive = false;
      return KeyEventResult.ignored;
    }

    final char = _keyToPrintable(event);
    if (char != null) {
      final now = DateTime.now();
      final gapMs = _burstLastKey != null
          ? now.difference(_burstLastKey!).inMilliseconds
          : 9999;
      if (gapMs > 70) {
        _burstBuf.clear();
        _textBeforeBurst = _cashCtrl.text;
        _burstActive = false;
      }
      _burstBuf.write(char);
      _burstLastKey = now;
      if (gapMs <= 70 && _burstBuf.length >= 3) {
        _burstActive = true;
      }
    }
    return KeyEventResult.ignored;
  }

  String? _keyToPrintable(KeyEvent event) {
    const valid =
        '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-_./+*#@';
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.numpad0) return '0';
    if (key == LogicalKeyboardKey.numpad1) return '1';
    if (key == LogicalKeyboardKey.numpad2) return '2';
    if (key == LogicalKeyboardKey.numpad3) return '3';
    if (key == LogicalKeyboardKey.numpad4) return '4';
    if (key == LogicalKeyboardKey.numpad5) return '5';
    if (key == LogicalKeyboardKey.numpad6) return '6';
    if (key == LogicalKeyboardKey.numpad7) return '7';
    if (key == LogicalKeyboardKey.numpad8) return '8';
    if (key == LogicalKeyboardKey.numpad9) return '9';
    final ch = event.character;
    if (ch != null && ch.length == 1 && valid.contains(ch)) return ch;
    final lbl = key.keyLabel;
    if (lbl.length == 1 && valid.contains(lbl)) return lbl;
    return null;
  }

  @override
  void didUpdateWidget(covariant _RushGroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newCash = widget.entry.cashGiven;
    final parsedCurrent =
        double.tryParse(_cashCtrl.text.replaceAll(',', '').trim());
    if (newCash != parsedCurrent) {
      final nextText = newCash != null ? _fmtNum(newCash) : '';
      if (_cashCtrl.text != nextText) {
        _cashCtrl.text = nextText;
      }
    }
  }

  @override
  void dispose() {
    _cashFocusNode.dispose();
    _cashCtrl.dispose();
    super.dispose();
  }

  String _fmtNum(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  String _fmtCompactPrice(double v) =>
      v == v.roundToDouble() ? 'Rs.${v.toInt()}' : 'Rs.${v.toStringAsFixed(2)}';

  String _fmtQty(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2);

  List<int> _smartDenominations(double total) {
    if (total <= 0) return const [50, 100, 200, 500];
    final t = total.ceil();
    final set = <int>{};
    final next10 = ((t + 9) ~/ 10) * 10;
    if (next10 > t) set.add(next10);
    final next50 = ((t + 49) ~/ 50) * 50;
    if (next50 > t) set.add(next50);
    const standardNotes = [50, 100, 200, 500, 1000, 2000, 5000];
    for (final note in standardNotes) {
      if (note > t) set.add(note);
    }
    final sorted = set.toList()..sort();
    return sorted.take(4).toList();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final isActive = widget.isActive;
    final isDark = widget.isDark;
    final isSi = widget.isSi;
    final total = entry.total;
    final settled = entry.changeSettled;

    final cardBg = settled
        ? (isDark
            ? AppTheme.primaryGreen.withValues(alpha: 0.08)
            : const Color(0xFFECFDF5))
        : isActive
            ? (isDark ? const Color(0xFF0F172A) : Colors.white)
            : (isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF8FAFC));

    final borderColor = settled
        ? AppTheme.primaryGreen.withValues(alpha: 0.6)
        : isActive
            ? const Color(0xFFF59E0B)
            : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1));

    final notes = _smartDenominations(total);

    return GestureDetector(
      onTap: isActive ? null : widget.onTapCard,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: borderColor,
            width: isActive ? 1.8 : 1.1,
          ),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Card Header: #N badge, active status, total, delete ──
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              decoration: BoxDecoration(
                color: settled
                    ? AppTheme.primaryGreen.withValues(alpha: 0.14)
                    : isActive
                        ? const Color(0xFFF59E0B)
                            .withValues(alpha: isDark ? 0.16 : 0.12)
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : const Color(0xFFF1F5F9)),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12.5)),
              ),
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: settled
                          ? AppTheme.primaryGreen
                          : isActive
                              ? const Color(0xFFF59E0B)
                              : (isDark
                                  ? Colors.white12
                                  : const Color(0xFFCBD5E1)),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '#${entry.customerNumber}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                        color: settled
                            ? Colors.white
                            : isActive
                                ? Colors.black87
                                : (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (settled)
                    Text(
                      isSi ? 'බේරුවා ✓' : 'Done ✓',
                      style: GoogleFonts.notoSansSinhala(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryGreen,
                      ),
                    )
                  else if (isActive)
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B)
                              .withValues(alpha: isDark ? 0.22 : 0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isSi ? '• බඩු දමන කොටුව' : '• Scanning',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFFF59E0B),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  Text(
                    _fmtCompactPrice(total),
                    maxLines: 1,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  if (widget.canRemove) ...[
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: widget.onRemoveGroup,
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(Icons.close_rounded,
                            size: 16, color: Colors.redAccent),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // ── Items List inside this Group Card ──
            if (entry.items.isEmpty)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Text(
                  isSi
                      ? 'වම් පැත්තෙන් ටොෆි / අයිස්ක්‍රීම් හෝ Rs. chips click කරන්න...'
                      : 'Tap products, scan barcode, or tap Rs. chips...',
                  style: GoogleFonts.notoSansSinhala(
                    fontSize: 11.5,
                    color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                child: Column(
                  children: List.generate(entry.items.length, (i) {
                    final item = entry.items[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.itemName,
                              style: GoogleFonts.notoSansSinhala(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                decoration: settled
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: settled
                                    ? (isDark
                                        ? Colors.white54
                                        : const Color(0xFF64748B))
                                    : (isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A)),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isActive &&
                              widget.onAdjustItemQty != null &&
                              widget.onRemoveItem != null) ...[
                            _qtyMiniBtn(
                              icon: Icons.remove_rounded,
                              isDark: isDark,
                              onTap: () => widget.onAdjustItemQty!(i, -1),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 5),
                              child: Text(
                                _fmtQty(item.quantity),
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            _qtyMiniBtn(
                              icon: Icons.add_rounded,
                              isDark: isDark,
                              onTap: () => widget.onAdjustItemQty!(i, 1),
                            ),
                            const SizedBox(width: 6),
                          ] else ...[
                            Text(
                              '×${_fmtQty(item.quantity)}',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white60
                                    : const Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          const SizedBox(width: 4),
                          Text(
                            _fmtCompactPrice(item.total),
                            maxLines: 1,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryGreen,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ),
              ),

            // ── Inline Cash Given -> Change -> Settle Row right inside THIS card ──
            if (entry.items.isNotEmpty) ...[
              Divider(
                height: 10,
                color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Cash Given input right next to this group
                        Expanded(
                          child: SizedBox(
                            height: 34,
                            child: TextField(
                              controller: _cashCtrl,
                              focusNode: _cashFocusNode,
                              onTapOutside: (_) => _cashFocusNode.unfocus(),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'^\d*\.?\d*')),
                              ],
                              onChanged: (v) {
                                final parsed = double.tryParse(
                                    v.replaceAll(',', '').trim());
                                widget.onUpdateCashGiven(parsed);
                              },
                              onSubmitted: (_) =>
                                  FocusScope.of(context).unfocus(),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 7),
                                prefixText: 'Rs. ',
                                prefixStyle: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFF59E0B),
                                ),
                                hintText: isSi ? 'දුන්න ගණන' : 'Cash given',
                                hintStyle: GoogleFonts.notoSansSinhala(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.white38
                                      : const Color(0xFF94A3B8),
                                ),
                                filled: true,
                                fillColor: isDark
                                    ? const Color(0xFF1E293B)
                                    : Colors.white,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: isDark
                                        ? const Color(0xFF334155)
                                        : const Color(0xFFCBD5E1),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: isDark
                                        ? const Color(0xFF334155)
                                        : const Color(0xFFCBD5E1),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: Color(0xFFF59E0B),
                                    width: 1.4,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        // Live Change box
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: !entry.hasCashGiven
                                ? (isDark
                                    ? Colors.white10
                                    : const Color(0xFFE2E8F0))
                                : entry.isShort
                                    ? Colors.redAccent.withValues(alpha: 0.16)
                                    : AppTheme.primaryGreen
                                        .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: !entry.hasCashGiven
                                  ? Colors.transparent
                                  : entry.isShort
                                      ? Colors.redAccent.withValues(alpha: 0.6)
                                      : AppTheme.primaryGreen
                                          .withValues(alpha: 0.55),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                entry.isShort
                                    ? (isSi ? 'මදි' : 'Short')
                                    : (isSi ? 'ඉතිරි' : 'Change'),
                                style: GoogleFonts.notoSansSinhala(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  color: !entry.hasCashGiven
                                      ? (isDark
                                          ? Colors.white54
                                          : Colors.black54)
                                      : entry.isShort
                                          ? Colors.redAccent
                                          : AppTheme.primaryGreen,
                                ),
                              ),
                              Text(
                                !entry.hasCashGiven
                                    ? 'Rs.0'
                                    : entry.isShort
                                        ? _fmtCompactPrice(
                                            (total - entry.cashGiven!).abs())
                                        : _fmtCompactPrice(entry.changeDue),
                                maxLines: 1,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.8,
                                  fontWeight: FontWeight.w900,
                                  color: !entry.hasCashGiven
                                      ? (isDark
                                          ? Colors.white70
                                          : Colors.black87)
                                      : entry.isShort
                                          ? Colors.redAccent
                                          : AppTheme.primaryGreen,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        // 1-Tap Settle / "බේරුවා" toggle button
                        InkWell(
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            widget.onToggleSettled();
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            decoration: BoxDecoration(
                              color: settled
                                  ? AppTheme.primaryGreen
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : const Color(0xFFE2E8F0)),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: settled
                                    ? AppTheme.primaryGreen
                                    : AppTheme.primaryGreen
                                        .withValues(alpha: 0.55),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  settled
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 15,
                                  color: settled
                                      ? Colors.white
                                      : AppTheme.primaryGreen,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  isSi ? 'බේරුවා' : 'Done',
                                  style: GoogleFonts.notoSansSinhala(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: settled
                                        ? Colors.white
                                        : AppTheme.primaryGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // Closest 1-tap note chips right under this group's cash field
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        _noteChip(
                          label: isSi ? 'හරියටම' : 'Exact',
                          isDark: isDark,
                          highlight: true,
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            _cashCtrl.text = _fmtNum(total);
                            widget.onUpdateCashGiven(total);
                          },
                        ),
                        for (final note in notes)
                          _noteChip(
                            label: 'Rs.$note',
                            isDark: isDark,
                            onTap: () {
                              FocusScope.of(context).unfocus();
                              _cashCtrl.text = note.toString();
                              widget.onUpdateCashGiven(note.toDouble());
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _qtyMiniBtn({
    required IconData icon,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Icon(icon, size: 13, color: isDark ? Colors.white : Colors.black87),
      ),
    );
  }

  Widget _noteChip({
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
        decoration: BoxDecoration(
          color: highlight
              ? AppTheme.primaryGreen.withValues(alpha: isDark ? 0.18 : 0.14)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : const Color(0xFFE2E8F0)),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: highlight
                ? AppTheme.primaryGreen.withValues(alpha: 0.5)
                : (isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.notoSansSinhala(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: highlight
                ? AppTheme.primaryGreen
                : (isDark ? Colors.white : const Color(0xFF1E293B)),
          ),
        ),
      ),
    );
  }
}
