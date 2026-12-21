import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../config/theme.dart';

/// Motion-driven desktop skeleton loader that mirrors the QuickBill POS shell
/// (Sidebar + Topbar + Product Grid + Cart Panel) with a single lightweight
/// shimmer sweep. Respects `MediaQuery.disableAnimations`.
class DesktopSkeletonLoader extends StatefulWidget {
  final String statusText;

  const DesktopSkeletonLoader({
    super.key,
    this.statusText = 'QuickBill POS සූදානම් කරමින්…',
  });

  @override
  State<DesktopSkeletonLoader> createState() => _DesktopSkeletonLoaderState();
}

class _DesktopSkeletonLoaderState extends State<DesktopSkeletonLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnim && _controller.isAnimating) {
      _controller.stop();
    } else if (!disableAnim && !_controller.isAnimating) {
      _controller.repeat();
    }

    final bg = isDark ? const Color(0xFF0B1120) : const Color(0xFFF1F5F9);
    final panel = isDark ? const Color(0xFF131B2E) : Colors.white;
    final border = isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0);
    final baseBlock = isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final highlightBlock = isDark ? const Color(0xFF2B3A55) : const Color(0xFFF8FAFC);

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final shimmer = disableAnim ? 0.5 : _controller.value;
              Color blockColor(double phase) {
                final t = ((shimmer + phase) % 1.0);
                final wave = t < 0.5 ? (t * 2) : ((1.0 - t) * 2);
                return Color.lerp(baseBlock, highlightBlock, wave) ?? baseBlock;
              }

              return Row(
                children: [
                  // ── Sidebar Skeleton ────────────────────────────────────
                  Container(
                    width: 220,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: panel,
                      border: Border(right: BorderSide(color: border)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _box(36, 36, blockColor(0.0), radius: 10),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _box(double.infinity, 13, blockColor(0.05)),
                                  const SizedBox(height: 6),
                                  _box(80, 9, blockColor(0.10)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        for (int i = 0; i < 8; i++) ...[
                          _box(double.infinity, 36, blockColor(i * 0.08), radius: 9),
                          const SizedBox(height: 10),
                        ],
                        const Spacer(),
                        _box(double.infinity, 44, blockColor(0.75), radius: 10),
                      ],
                    ),
                  ),

                  // ── Main POS Area Skeleton ──────────────────────────────
                  Expanded(
                    child: Column(
                      children: [
                        // Top bar
                        Container(
                          height: 60,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          decoration: BoxDecoration(
                            color: panel,
                            border: Border(bottom: BorderSide(color: border)),
                          ),
                          child: Row(
                            children: [
                              _box(160, 14, blockColor(0.1)),
                              const Spacer(),
                              _box(92, 32, blockColor(0.2), radius: 8),
                              const SizedBox(width: 10),
                              _box(92, 32, blockColor(0.28), radius: 8),
                              const SizedBox(width: 10),
                              _box(34, 34, blockColor(0.35), radius: 9),
                            ],
                          ),
                        ),
                        // Search bar & category chips
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                          child: Row(
                            children: [
                              Expanded(child: _box(double.infinity, 44, blockColor(0.15), radius: 12)),
                              const SizedBox(width: 10),
                              _box(96, 44, blockColor(0.25), radius: 12),
                              const SizedBox(width: 10),
                              _box(96, 44, blockColor(0.35), radius: 12),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              for (int i = 0; i < 4; i++) ...[
                                _box(94, 28, blockColor(0.12 * i), radius: 14),
                                const SizedBox(width: 8),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        // Product cards grid skeleton
                        Expanded(
                          child: GridView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 210,
                              childAspectRatio: 1.05,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                            ),
                            itemCount: 12,
                            itemBuilder: (_, idx) => Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: panel,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _box(double.infinity, double.infinity, blockColor(idx * 0.06), radius: 10),
                                  ),
                                  const SizedBox(height: 10),
                                  _box(double.infinity, 12, blockColor(idx * 0.06 + 0.1)),
                                  const SizedBox(height: 6),
                                  _box(76, 11, blockColor(idx * 0.06 + 0.18)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── Cart Panel Skeleton ─────────────────────────────────
                  Container(
                    width: 310,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: panel,
                      border: Border(left: BorderSide(color: border)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _box(130, 18, blockColor(0.2)),
                        const SizedBox(height: 16),
                        _box(double.infinity, 40, blockColor(0.25), radius: 10),
                        const SizedBox(height: 16),
                        for (int i = 0; i < 4; i++) ...[
                          _box(double.infinity, 58, blockColor(0.3 + i * 0.1), radius: 12),
                          const SizedBox(height: 10),
                        ],
                        const Spacer(),
                        _box(double.infinity, 20, blockColor(0.65)),
                        const SizedBox(height: 12),
                        _box(double.infinity, 48, AppTheme.primaryGreen.withValues(alpha: 0.25), radius: 12),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),

          // ── Centered Interactive Status Pill ────────────────────────────
          if (widget.statusText.isNotEmpty)
            Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  color: (isDark ? const Color(0xFF0F172A) : Colors.white)
                      .withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.45),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      widget.statusText,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _box(double width, double height, Color color, {double radius = 6}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
