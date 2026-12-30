import 'dart:math';
import 'package:flutter/material.dart';
import '../../services/seasonal_theme_service.dart';

/// Hand-crafted CustomPainter vector scenes & sprites for [EmptyCartMiniGame].
/// Zero emojis — every season features a cohesive sky gradient, parallax hills/silhouettes,
/// textured ground, dynamic hero sprite, crafted collectibles, and thematic obstacles.
class SeasonalGameArtPainter extends CustomPainter {
  final RetailSeasonId seasonId;
  final bool isDark;
  final bool isRunning;
  final bool isGameOver;
  final double playerY;
  final double velocityY;
  final double obstacleX;
  final bool isFlyingObstacle;
  final bool isTallObstacle;
  final double coinX;
  final double coinY;
  final bool coinActive;
  final double cloudX;
  final double scrollPhase;

  const SeasonalGameArtPainter({
    required this.seasonId,
    required this.isDark,
    required this.isRunning,
    required this.isGameOver,
    required this.playerY,
    required this.velocityY,
    required this.obstacleX,
    required this.isFlyingObstacle,
    required this.isTallObstacle,
    required this.coinX,
    required this.coinY,
    required this.coinActive,
    required this.cloudX,
    required this.scrollPhase,
  });

  static const double groundOffset = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    final groundY = size.height - groundOffset;

    // Seamless transparent canvas — blends directly into the app's Dark/Light theme!
    // 1. Subtle distant accents / sparkles (no opaque sky rectangle)
    _paintBackdrop(canvas, size, groundY);

    // 2. Delicate fading horizon ground line
    _paintGround(canvas, size, groundY);

    // 4. Collectible sprite (+5 bonus)
    if (isRunning && coinActive) {
      final cx = coinX * (size.width - 36) + 18;
      final cy = groundY - coinY - sin(scrollPhase * 4) * 3.0;
      _paintCollectible(canvas, Offset(cx, cy));
    }

    // 5. Obstacle sprite
    if (isRunning || isGameOver) {
      final ox = obstacleX * (size.width - 36) + 18;
      final oy = isFlyingObstacle ? groundY - 56 : groundY;
      _paintObstacle(canvas, Offset(ox, oy));
    }

    // 6. Player dynamic shadow + crafted hero sprite
    final px = (isRunning || isGameOver) ? 46.0 : size.width * 0.5;
    final py = groundY - playerY;
    final shadowScale = (1.0 - (playerY / 110.0)).clamp(0.32, 1.0);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(px, groundY + 1.5),
        width: 28 * shadowScale,
        height: 5.5 * shadowScale,
      ),
      Paint()..color = Colors.black.withValues(alpha: (isDark ? 0.42 : 0.22) * shadowScale),
    );

    final tilt = isRunning ? (-velocityY * 0.032).clamp(-0.34, 0.28) : 0.0;
    canvas.save();
    canvas.translate(px, py - 15);
    canvas.rotate(tilt);
    _paintHero(canvas);
    canvas.restore();
  }

  void _paintBackdrop(Canvas canvas, Size size, double groundY) {
    final shift = (cloudX * size.width) % (size.width + 60);
    final softInk = isDark ? Colors.white : const Color(0xFF64748B);

    switch (seasonId) {
      case RetailSeasonId.christmas:
        // Soft twinkling stars & subtle crescent moon blended on theme surface
        for (int i = 0; i < 8; i++) {
          final sx = ((i * 41.0 + shift * 0.08) % size.width);
          final sy = 16.0 + (i % 3) * 16.0;
          final tw = 0.6 + 0.4 * sin(scrollPhase * 3 + i);
          canvas.drawCircle(
            Offset(sx, sy),
            (i % 2 == 0 ? 1.5 : 1.0) * tw,
            Paint()..color = softInk.withValues(alpha: (isDark ? 0.4 : 0.25) * tw),
          );
        }
        final moonC = Offset(size.width - 38, 28);
        canvas.drawCircle(moonC, 12, Paint()..color = const Color(0xFFFDE68A).withValues(alpha: isDark ? 0.2 : 0.35));
        break;
      case RetailSeasonId.newYear:
        _drawFirework(canvas, Offset(size.width * 0.24, 34), 16, const Color(0xFFFBBF24), scrollPhase);
        _drawFirework(canvas, Offset(size.width * 0.78, 28), 18, const Color(0xFF6366F1), scrollPhase + 1.4);
        break;
      case RetailSeasonId.avurudu:
        // Soft radial golden dawn sun + subtle gliding Koha bird pair
        final sunC = Offset(size.width * 0.74, groundY - 28);
        canvas.drawCircle(
          sunC,
          44,
          Paint()
            ..shader = RadialGradient(
              colors: [
                const Color(0xFFFBBF24).withValues(alpha: isDark ? 0.28 : 0.34),
                const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.10 : 0.14),
                Colors.transparent,
              ],
            ).createShader(Rect.fromCircle(center: sunC, radius: 44)),
        );
        final birdP = Paint()
          ..color = (isDark ? const Color(0xFFFDE68A) : const Color(0xFF9A3412)).withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round;
        final bx = ((shift * 0.35) % (size.width + 20)) - 10;
        final flap = sin(scrollPhase * 5.0) * 2.5;
        canvas.drawPath(
          Path()
            ..moveTo(bx - 6, 28 + flap)
            ..quadraticBezierTo(bx - 3, 25, bx, 28)
            ..quadraticBezierTo(bx + 3, 25, bx + 6, 28 + flap),
          birdP,
        );
        break;
      case RetailSeasonId.vesakPoson:
        final moonC = Offset(size.width * 0.76, 30);
        canvas.drawCircle(moonC, 22, Paint()..color = const Color(0xFFFEF3C7).withValues(alpha: isDark ? 0.14 : 0.25));
        canvas.drawCircle(moonC, 10, Paint()..color = const Color(0xFFFDE68A).withValues(alpha: isDark ? 0.45 : 0.55));
        break;
      case RetailSeasonId.deepavali:
        _drawFirework(canvas, Offset(size.width * 0.72, 32), 16, const Color(0xFFF59E0B), scrollPhase * 0.8);
        canvas.drawCircle(Offset(size.width * 0.26, 36), 14, Paint()..color = const Color(0xFFA855F7).withValues(alpha: 0.14));
        break;
      case RetailSeasonId.none:
        final cloudColor = isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFF94A3B8).withValues(alpha: 0.18);
        _drawCloud(canvas, Offset(shift - 20, 30), 0.9, cloudColor);
        break;
    }
  }

  void _paintGround(Canvas canvas, Size size, double groundY) {
    final rimColor = switch (seasonId) {
      RetailSeasonId.christmas => isDark ? Colors.white : const Color(0xFF94A3B8),
      RetailSeasonId.newYear => const Color(0xFFFBBF24),
      RetailSeasonId.avurudu => const Color(0xFFEA580C),
      RetailSeasonId.vesakPoson => const Color(0xFFF59E0B),
      RetailSeasonId.deepavali => const Color(0xFFA855F7),
      RetailSeasonId.none => isDark ? Colors.white : const Color(0xFF94A3B8),
    };

    // Delicate fading gradient ground line (blends seamlessly at both edges!)
    final lineRect = Rect.fromLTWH(0, groundY - 1, size.width, 2);
    canvas.drawLine(
      Offset(0, groundY),
      Offset(size.width, groundY),
      Paint()
        ..strokeWidth = 1.6
        ..shader = LinearGradient(
          colors: [
            rimColor.withValues(alpha: 0.0),
            rimColor.withValues(alpha: isDark ? 0.35 : 0.45),
            rimColor.withValues(alpha: isDark ? 0.35 : 0.45),
            rimColor.withValues(alpha: 0.0),
          ],
        ).createShader(lineRect),
    );

    if (isRunning) {
      final dashPaint = Paint()..color = rimColor.withValues(alpha: 0.28);
      for (int i = 0; i < 6; i++) {
        final dx = ((i * 46.0 - scrollPhase * 120) % (size.width + 46));
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(dx, groundY + 6, 12, 1.8), const Radius.circular(2)),
          dashPaint,
        );
      }
    }
  }

  /// Crafted hero vector sprite (centered around (0, 0), ~28px wide).
  void _paintHero(Canvas canvas) {
    final primary = isGameOver
        ? Colors.redAccent
        : switch (seasonId) {
            RetailSeasonId.christmas => const Color(0xFFDC2626),
            RetailSeasonId.newYear => const Color(0xFFF59E0B),
            RetailSeasonId.avurudu => const Color(0xFFEA580C),
            RetailSeasonId.vesakPoson => const Color(0xFFFBBF24),
            RetailSeasonId.deepavali => const Color(0xFF9333EA),
            RetailSeasonId.none => const Color(0xFF10B981),
          };

    if (seasonId == RetailSeasonId.christmas && !isGameOver) {
      // Crafted red festive sleigh with gold runners & gift sack
      final runner = Paint()
        ..color = const Color(0xFFFBBF24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(-14, 13), const Offset(11, 13), runner);
      canvas.drawArc(Rect.fromLTWH(8, 5, 10, 8), 0, pi / 2, false, runner);

      // Sleigh body
      final body = Path()
        ..moveTo(-13, 10)
        ..lineTo(10, 10)
        ..quadraticBezierTo(14, 4, 11, 1)
        ..lineTo(3, 1)
        ..lineTo(1, 5)
        ..lineTo(-8, 5)
        ..lineTo(-10, -2)
        ..lineTo(-14, -2)
        ..close();
      canvas.drawPath(body, Paint()..color = primary);
      // Gold trim
      canvas.drawLine(const Offset(-12, 9), const Offset(10, 9), Paint()..color = const Color(0xFFFDE047)..strokeWidth = 1.6);
      // Wrapped gift inside sleigh
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-7, -3, 9, 8), const Radius.circular(1.5)), Paint()..color = const Color(0xFF15803D));
      canvas.drawLine(const Offset(-2.5, -3), const Offset(-2.5, 5), Paint()..color = const Color(0xFFFBBF24)..strokeWidth = 1.4);
      // Little white Santa hat bobbing on front
      canvas.drawCircle(const Offset(6, -1), 4.5, Paint()..color = const Color(0xFFFEE2E2));
      final hat = Path()
        ..moveTo(2, -4)
        ..lineTo(6, -12)
        ..lineTo(10, -4)
        ..close();
      canvas.drawPath(hat, Paint()..color = primary);
      canvas.drawCircle(const Offset(6, -12.5), 1.8, Paint()..color = Colors.white);
      return;
    }

    if (seasonId == RetailSeasonId.vesakPoson && !isGameOver) {
      // Glowing octagonal Vesak Kudu lantern with delicate paper tassels
      canvas.drawCircle(Offset.zero, 16, Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.25));
      final octagon = Path()
        ..moveTo(0, -12)
        ..lineTo(10, -4)
        ..lineTo(10, 4)
        ..lineTo(0, 11)
        ..lineTo(-10, 4)
        ..lineTo(-10, -4)
        ..close();
      canvas.drawPath(
        octagon,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0xFFFFFBEB), Color(0xFFFBBF24), Color(0xFFD97706)],
          ).createShader(const Rect.fromLTWH(-12, -12, 24, 24)),
      );
      canvas.drawPath(octagon, Paint()..color = const Color(0xFFB45309)..style = PaintingStyle.stroke..strokeWidth = 1.2);
      // Swaying paper tassels
      final tasselP = Paint()..color = const Color(0xFFFEF3C7)..strokeWidth = 1.5;
      final sway = sin(scrollPhase * 6) * 2.0;
      canvas.drawLine(const Offset(-4, 8), Offset(-6 - sway, 15), tasselP);
      canvas.drawLine(const Offset(0, 11), Offset(-sway, 16), tasselP);
      canvas.drawLine(const Offset(4, 8), Offset(6 - sway, 15), tasselP);
      return;
    }

    // Crafted sleek QuickBill POS Cart (themed for Avurudu / New Year / Deepavali / Normal)
    final body = Path()
      ..moveTo(-12, -5)
      ..lineTo(11, -5)
      ..lineTo(8, 6)
      ..lineTo(-9, 6)
      ..close();
    canvas.drawPath(body, Paint()..color = primary);
    canvas.drawPath(body, Paint()..color = Colors.white.withValues(alpha: 0.35)..style = PaintingStyle.stroke..strokeWidth = 1.2);
    // Handle
    canvas.drawLine(
      const Offset(-12, -5),
      const Offset(-15, -9),
      Paint()..color = primary..strokeWidth = 2.4..strokeCap = StrokeCap.round,
    );
    // Speed glow wheels
    final wheelP = Paint()..color = isDark ? Colors.white : const Color(0xFF0F172A);
    canvas.drawCircle(const Offset(-6, 11), 3.2, wheelP);
    canvas.drawCircle(const Offset(6, 11), 3.2, wheelP);
    canvas.drawCircle(const Offset(-6, 11), 1.3, Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(6, 11), 1.3, Paint()..color = Colors.white);

    // Subtle seasonal crest on top of cart
    if (!isGameOver && seasonId == RetailSeasonId.newYear) {
      _drawStar(canvas, const Offset(0, -10), 4.5, const Color(0xFFFDE047));
    } else if (!isGameOver && seasonId == RetailSeasonId.avurudu) {
      // Crafted crimson-and-gold Erabadu blossom crest
      for (final a in [-0.45, 0.0, 0.45]) {
        canvas.save();
        canvas.translate(0, -6);
        canvas.rotate(a);
        final blade = Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(-2.8, -5.5, 0, -9.5)
          ..quadraticBezierTo(2.8, -5.5, 0, 0)
          ..close();
        canvas.drawPath(blade, Paint()..color = a == 0.0 ? const Color(0xFFDC2626) : const Color(0xFFF59E0B));
        canvas.restore();
      }
      canvas.drawCircle(const Offset(0, -6.5), 1.8, Paint()..color = const Color(0xFFFDE047));
    } else if (!isGameOver && seasonId == RetailSeasonId.deepavali) {
      final flame = Path()
        ..moveTo(0, -14)
        ..quadraticBezierTo(4, -9, 0, -6)
        ..quadraticBezierTo(-4, -9, 0, -14)
        ..close();
      canvas.drawPath(flame, Paint()..color = const Color(0xFFFBBF24));
    }
  }

  /// Crafted collectible sprite (+5 bonus).
  void _paintCollectible(Canvas canvas, Offset c) {
    if (seasonId == RetailSeasonId.christmas) {
      // Wrapped ribbon gift box
      canvas.drawCircle(c, 12, Paint()..color = const Color(0xFF22C55E).withValues(alpha: 0.22));
      final box = Rect.fromCenter(center: c, width: 14, height: 12);
      canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(2.5)), Paint()..color = const Color(0xFFDC2626));
      canvas.drawRect(Rect.fromCenter(center: c, width: 3, height: 12), Paint()..color = const Color(0xFFFDE047));
      canvas.drawRect(Rect.fromCenter(center: c, width: 14, height: 2.6), Paint()..color = const Color(0xFFFDE047));
      return;
    }

    if (seasonId == RetailSeasonId.vesakPoson || seasonId == RetailSeasonId.deepavali) {
      // Warm glowing lotus/diya flame orb
      canvas.drawCircle(c, 13, Paint()..color = const Color(0xFFFBBF24).withValues(alpha: 0.26));
      final flame = Path()
        ..moveTo(c.dx, c.dy - 9)
        ..quadraticBezierTo(c.dx + 6, c.dy, c.dx, c.dy + 6)
        ..quadraticBezierTo(c.dx - 6, c.dy, c.dx, c.dy - 9)
        ..close();
      canvas.drawPath(flame, Paint()..color = const Color(0xFFF59E0B));
      canvas.drawCircle(c + const Offset(0, 1), 2.8, Paint()..color = const Color(0xFFFFFBEB));
      return;
    }

    // Gleaming gold star coin
    canvas.drawCircle(c, 11, Paint()..color = const Color(0xFFFBBF24).withValues(alpha: 0.22));
    canvas.drawCircle(c, 7.5, Paint()..color = const Color(0xFFF59E0B));
    canvas.drawCircle(c, 5.5, Paint()..color = const Color(0xFFFDE047));
    _drawStar(canvas, c, 3.6, const Color(0xFFB45309));
  }

  /// Crafted thematic obstacle sprite.
  void _paintObstacle(Canvas canvas, Offset base) {
    if (seasonId == RetailSeasonId.christmas && !isFlyingObstacle) {
      // Layered pine Christmas tree with glowing baubles & golden star
      final h = isTallObstacle ? 34.0 : 25.0;
      canvas.drawRect(Rect.fromLTWH(base.dx - 2.5, base.dy - 5, 5, 5), Paint()..color = const Color(0xFF78350F));
      final t1 = Path()
        ..moveTo(base.dx, base.dy - h)
        ..lineTo(base.dx - 11, base.dy - 5)
        ..lineTo(base.dx + 11, base.dy - 5)
        ..close();
      canvas.drawPath(t1, Paint()..color = const Color(0xFF15803D));
      final t2 = Path()
        ..moveTo(base.dx, base.dy - h)
        ..lineTo(base.dx - 8, base.dy - h * 0.48)
        ..lineTo(base.dx + 8, base.dy - h * 0.48)
        ..close();
      canvas.drawPath(t2, Paint()..color = const Color(0xFF22C55E));
      canvas.drawCircle(base + Offset(-4, -h * 0.35), 1.8, Paint()..color = const Color(0xFFEF4444));
      canvas.drawCircle(base + Offset(3.5, -h * 0.52), 1.8, Paint()..color = const Color(0xFFFDE047));
      _drawStar(canvas, base + Offset(0, -h - 1.5), 4.0, const Color(0xFFFDE047));
      return;
    }

    if (isFlyingObstacle) {
      // Crafted glowing flying drone / star / QR badge
      final color = seasonId == RetailSeasonId.christmas
          ? const Color(0xFF38BDF8)
          : seasonId == RetailSeasonId.newYear
              ? const Color(0xFFFBBF24)
              : const Color(0xFFA855F7);
      canvas.drawCircle(base, 12, Paint()..color = color.withValues(alpha: 0.24));
      _drawStar(canvas, base, 8.5, color);
      canvas.drawCircle(base, 3.0, Paint()..color = Colors.white);
      return;
    }

    // Crafted shipping crate / festive drum box
    final w = isTallObstacle ? 18.0 : 19.0;
    final h = isTallObstacle ? 29.0 : 20.0;
    final boxColor = switch (seasonId) {
      RetailSeasonId.avurudu => const Color(0xFFEA580C),
      RetailSeasonId.newYear => const Color(0xFF6366F1),
      RetailSeasonId.vesakPoson => const Color(0xFFD97706),
      RetailSeasonId.deepavali => const Color(0xFF9333EA),
      _ => const Color(0xFFF59E0B),
    };
    final rect = Rect.fromLTWH(base.dx - w / 2, base.dy - h, w, h);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3.5)), Paint()..color = boxColor);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3.5)),
      Paint()..color = Colors.white.withValues(alpha: 0.35)..style = PaintingStyle.stroke..strokeWidth = 1.2,
    );
    // Tape stripe
    canvas.drawRect(Rect.fromLTWH(base.dx - 2.2, base.dy - h, 4.4, h), Paint()..color = Colors.white.withValues(alpha: 0.35));
  }

  void _drawCloud(Canvas canvas, Offset c, double s, Color color) {
    final p = Paint()..color = color;
    canvas.drawCircle(c, 9 * s, p);
    canvas.drawCircle(c + Offset(10 * s, -3 * s), 11 * s, p);
    canvas.drawCircle(c + Offset(21 * s, 0), 8 * s, p);
  }

  void _drawFirework(Canvas canvas, Offset c, double r, Color color, double phase) {
    final pulse = 0.55 + 0.45 * sin(phase * 1.8).abs();
    final p = Paint()
      ..color = color.withValues(alpha: 0.55 * pulse)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 8; i++) {
      final a = i * (pi / 4);
      final r1 = r * 0.3 * pulse;
      final r2 = r * pulse;
      canvas.drawLine(
        Offset(c.dx + cos(a) * r1, c.dy + sin(a) * r1),
        Offset(c.dx + cos(a) * r2, c.dy + sin(a) * r2),
        p,
      );
    }
  }

  void _drawStar(Canvas canvas, Offset c, double r, Color color) {
    final path = Path()
      ..moveTo(c.dx, c.dy - r)
      ..lineTo(c.dx + r * 0.30, c.dy - r * 0.30)
      ..lineTo(c.dx + r, c.dy)
      ..lineTo(c.dx + r * 0.30, c.dy + r * 0.30)
      ..lineTo(c.dx, c.dy + r)
      ..lineTo(c.dx - r * 0.30, c.dy + r * 0.30)
      ..lineTo(c.dx - r, c.dy)
      ..lineTo(c.dx - r * 0.30, c.dy - r * 0.30)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant SeasonalGameArtPainter oldDelegate) =>
      isRunning ||
      oldDelegate.isRunning != isRunning ||
      oldDelegate.isGameOver != isGameOver ||
      oldDelegate.seasonId != seasonId ||
      oldDelegate.isDark != isDark ||
      oldDelegate.playerY != playerY ||
      oldDelegate.obstacleX != obstacleX ||
      oldDelegate.coinX != coinX ||
      oldDelegate.scrollPhase != scrollPhase;
}
