import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/seasonal_theme_service.dart';

/// Slim, professional, dismissible seasonal theme strip for the POS catalog.
/// Adapts colors and subtle vector motifs to Sri Lankan peak retail seasons:
/// Christmas, New Year, Avurudu, Vesak/Poson, and Deepavali.
/// Zero network calls and zero animation loops (lightweight for all shop PCs).
class SeasonalPosBanner extends StatelessWidget {
  final RetailSeasonTheme theme;
  final bool isDark;
  final bool isSi;
  final VoidCallback onDismiss;

  const SeasonalPosBanner({
    super.key,
    required this.theme,
    required this.isDark,
    required this.isSi,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    if (!theme.isActive) return const SizedBox.shrink();

    final title = isSi ? theme.titleSi : theme.titleEn;
    final subtitle = isSi ? theme.subtitleSi : theme.subtitleEn;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: isDark
              ? [
                  theme.secondaryAccent.withValues(alpha: 0.28),
                  theme.primaryAccent.withValues(alpha: 0.24),
                ]
              : [
                  theme.secondaryAccent.withValues(alpha: 0.14),
                  theme.primaryAccent.withValues(alpha: 0.11),
                ],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        border: Border.all(
          color: theme.primaryAccent.withValues(alpha: isDark ? 0.45 : 0.32),
        ),
        boxShadow: [
          BoxShadow(
            color: theme.primaryAccent.withValues(alpha: isDark ? 0.12 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          painter: _SeasonalMotifPainter(
            seasonId: theme.id,
            accentColor: theme.primaryAccent,
            secondaryColor: theme.secondaryAccent,
            isDark: isDark,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.primaryAccent.withValues(alpha: isDark ? 0.26 : 0.16),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: theme.secondaryAccent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    theme.emoji,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '• $subtitle',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.notoSansSinhala(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white70 : const Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: onDismiss,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: isDark ? Colors.white54 : const Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lightweight, season-specific vector motifs painted cleanly behind banner content.
class _SeasonalMotifPainter extends CustomPainter {
  final RetailSeasonId seasonId;
  final Color accentColor;
  final Color secondaryColor;
  final bool isDark;

  const _SeasonalMotifPainter({
    required this.seasonId,
    required this.accentColor,
    required this.secondaryColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final baseAlpha = isDark ? 0.22 : 0.13;
    final p1 = Paint()..color = accentColor.withValues(alpha: baseAlpha);
    final p2 = Paint()..color = secondaryColor.withValues(alpha: baseAlpha);
    final stroke = Paint()
      ..color = accentColor.withValues(alpha: baseAlpha + 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    switch (seasonId) {
      case RetailSeasonId.christmas:
        // Subtle snowflakes & festive pine glow
        _drawSnowflake(canvas, Offset(size.width - 42, size.height * 0.5), 11, stroke);
        _drawSnowflake(canvas, Offset(size.width - 96, size.height * 0.35), 7, stroke);
        canvas.drawCircle(Offset(size.width - 140, size.height * 0.7), 6, p2);
        canvas.drawCircle(Offset(size.width - 18, size.height * 0.2), 4, p1);
        break;
      case RetailSeasonId.newYear:
        // Champagne starburst & bokeh circles
        _drawStar(canvas, Offset(size.width - 48, size.height * 0.45), 10, p1);
        _drawStar(canvas, Offset(size.width - 102, size.height * 0.65), 6, p2);
        canvas.drawCircle(Offset(size.width - 146, size.height * 0.32), 7, p1);
        break;
      case RetailSeasonId.avurudu:
        // Warm rising sun arc & gentle rays
        final sunCenter = Offset(size.width - 56, size.height + 6);
        canvas.drawCircle(sunCenter, 24, p2);
        canvas.drawCircle(sunCenter, 34, p1);
        break;
      case RetailSeasonId.vesakPoson:
        // Calm octagonal lantern glow
        final cx = size.width - 52;
        final cy = size.height * 0.5;
        canvas.drawCircle(Offset(cx, cy), 18, p1);
        canvas.drawRect(Rect.fromCenter(center: Offset(cx, cy), width: 12, height: 12), stroke);
        canvas.drawCircle(Offset(size.width - 108, cy + 4), 10, p2);
        break;
      case RetailSeasonId.deepavali:
        // Soft diya flame radiance arcs
        final fx = size.width - 48;
        final fy = size.height * 0.55;
        canvas.drawCircle(Offset(fx, fy), 20, p2);
        canvas.drawCircle(Offset(fx - 38, fy - 4), 10, p1);
        _drawStar(canvas, Offset(size.width - 118, size.height * 0.36), 7, p2);
        break;
      case RetailSeasonId.none:
        break;
    }
  }

  void _drawSnowflake(Canvas canvas, Offset c, double r, Paint paint) {
    canvas.drawLine(Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy), paint);
    canvas.drawLine(Offset(c.dx, c.dy - r), Offset(c.dx, c.dy + r), paint);
    final d = r * 0.7;
    canvas.drawLine(Offset(c.dx - d, c.dy - d), Offset(c.dx + d, c.dy + d), paint);
    canvas.drawLine(Offset(c.dx - d, c.dy + d), Offset(c.dx + d, c.dy - d), paint);
  }

  void _drawStar(Canvas canvas, Offset c, double r, Paint paint) {
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..lineTo(c.dx + r * 0.28, c.dy - r * 0.28)
      ..lineTo(c.dx + r, c.dy)
      ..lineTo(c.dx + r * 0.28, c.dy + r * 0.28)
      ..lineTo(c.dx, c.dy + r)
      ..lineTo(c.dx - r * 0.28, c.dy + r * 0.28)
      ..lineTo(c.dx - r, c.dy)
      ..lineTo(c.dx - r * 0.28, c.dy - r * 0.28)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SeasonalMotifPainter oldDelegate) =>
      oldDelegate.seasonId != seasonId ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.secondaryColor != secondaryColor ||
      oldDelegate.isDark != isDark;
}
