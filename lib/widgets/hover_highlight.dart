import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/preference_provider.dart';

/// Smooth, subtle desktop hover wrapper with cursor feedback, border glow,
/// background tint, and optional micro-lift for NavBar items, POS cards, and chips.
/// Respects both `enableHoverEffects` and `disableAnimations` settings.
class HoverHighlight extends ConsumerStatefulWidget {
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
  ConsumerState<HoverHighlight> createState() => _HoverHighlightState();
}

class _HoverHighlightState extends ConsumerState<HoverHighlight> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enableHoverEffects = ref.watch(
      settingsProvider.select((s) => s.enableHoverEffects),
    );
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final effectiveHovered = enableHoverEffects && _hovered;

    Widget child = widget.builder(context, effectiveHovered);
    if (widget.hoverScale != 1.0 &&
        enableHoverEffects &&
        !disableAnimations) {
      child = AnimatedScale(
        scale: effectiveHovered ? widget.hoverScale : 1.0,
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
      onEnter: enableHoverEffects
          ? (_) => setState(() => _hovered = true)
          : null,
      onExit: enableHoverEffects
          ? (_) => setState(() => _hovered = false)
          : null,
      child: child,
    );
  }
}
