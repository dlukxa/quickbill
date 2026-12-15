import 'package:flutter/material.dart';

/// Smooth, subtle desktop hover wrapper with cursor feedback, border glow,
/// background tint, and optional micro-lift for NavBar items, POS cards, and chips.
class HoverHighlight extends StatefulWidget {
  final Widget Function(BuildContext context, bool isHovered) builder;
  final VoidCallback? onTap;
  final double hoverScale;
  final Duration duration;
  final MouseCursor cursor;

  const HoverHighlight({
    super.key,
    required this.builder,
    this.onTap,
    this.hoverScale = 1.0,
    this.duration = const Duration(milliseconds: 140),
    this.cursor = SystemMouseCursors.click,
  });

  @override
  State<HoverHighlight> createState() => _HoverHighlightState();
}

class _HoverHighlightState extends State<HoverHighlight> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    Widget child = widget.builder(context, _hovered);
    if (widget.hoverScale != 1.0) {
      child = AnimatedScale(
        scale: _hovered ? widget.hoverScale : 1.0,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
        child: child,
      );
    }
    if (widget.onTap != null) {
      child = GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: child,
      );
    }
    return MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: child,
    );
  }
}
