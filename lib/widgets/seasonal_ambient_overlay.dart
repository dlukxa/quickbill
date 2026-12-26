import 'dart:math';
import 'package:flutter/material.dart';
import '../services/seasonal_theme_service.dart';

/// Full-screen, non-blocking (`IgnorePointer`) ambient seasonal vector overlay.
/// Renders richly detailed, season-specific artwork (no plain dots!):
/// - Christmas: Dendritic 6-branch snowflakes, ice crystals & soft top fairy-light glow
/// - New Year: Tumbling metallic confetti ribbons, streamers, diamond stars & soft firework blooms
/// - Avurudu: Soft golden dawn sunbeams, swaying top-left Erabadu branch, gliding Koha pair,
///   & iconic Sri Lankan Avurudu table vector icons (Kesel bunch, Konda Kevum, Kokis)
/// - Vesak/Poson: Glowing octagonal Vesak Kudu lanterns with radial candle halos, serene full-moon
///   glow & floating Nelum (lotus) petals
/// - Deepavali: Miniature brass Diya lamps with radial flickering glow, marigold petals & violet-gold sparks
class SeasonalAmbientOverlay extends StatefulWidget {
  final RetailSeasonTheme theme;
  final bool isDark;
  final bool active;

  const SeasonalAmbientOverlay({
    super.key,
    required this.theme,
    required this.isDark,
    this.active = true,
  });

  @override
  State<SeasonalAmbientOverlay> createState() => _SeasonalAmbientOverlayState();
}

class _SeasonalAmbientOverlayState extends State<SeasonalAmbientOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late List<_AmbientParticle> _particles;

  @override
  void initState() {
    super.initState();
    _particles = _generateParticles(widget.theme.id);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    if (widget.active && widget.theme.isActive) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant SeasonalAmbientOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.theme.id != widget.theme.id) {
      _particles = _generateParticles(widget.theme.id);
    }
    if (widget.active && widget.theme.isActive) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<_AmbientParticle> _generateParticles(RetailSeasonId id) {
    final rng = Random(108 + id.index * 31);
    final count = switch (id) {
      RetailSeasonId.christmas => 36,
      RetailSeasonId.newYear => 30,
      RetailSeasonId.avurudu => 18,
      RetailSeasonId.vesakPoson => 22,
      RetailSeasonId.deepavali => 26,
      RetailSeasonId.none => 0,
    };

    return List.generate(count, (i) {
      final depth = 0.45 + rng.nextDouble() * 0.75; // 0.45 (far) .. 1.2 (near)
      return _AmbientParticle(
        x: rng.nextDouble(),
        y: rng.nextDouble(),
        size: (5.5 + rng.nextDouble() * 6.5) * depth,
        speed: (0.28 + rng.nextDouble() * 0.65) * depth,
        swayAmp: (0.010 + rng.nextDouble() * 0.024) * depth,
        swayFreq: 1.0 + rng.nextDouble() * 2.0,
        spinSpeed: (rng.nextBool() ? 1 : -1) * (0.4 + rng.nextDouble() * 1.1),
        phase: rng.nextDouble() * pi * 2,
        opacity: (0.24 + rng.nextDouble() * 0.44) * depth.clamp(0.6, 1.0),
        rotation: rng.nextDouble() * pi * 2,
        variant: rng.nextInt(3),
        depth: depth,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.theme.isActive || _particles.isEmpty) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              size: Size.infinite,
              painter: _SeasonalAmbientPainter(
                seasonId: widget.theme.id,
                particles: _particles,
                progress: _controller.value,
                primaryAccent: widget.theme.primaryAccent,
                secondaryAccent: widget.theme.secondaryAccent,
                isDark: widget.isDark,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AmbientParticle {
  final double x;
  final double y;
  final double size;
  final double speed;
  final double swayAmp;
  final double swayFreq;
  final double spinSpeed;
  final double phase;
  final double opacity;
  final double rotation;
  final int variant;
  final double depth;

  const _AmbientParticle({
    required this.x,
    required this.y,
    required this.size,
    required this.speed,
    required this.swayAmp,
    required this.swayFreq,
    required this.spinSpeed,
    required this.phase,
    required this.opacity,
    required this.rotation,
    required this.variant,
    required this.depth,
  });
}

class _SeasonalAmbientPainter extends CustomPainter {
  final RetailSeasonId seasonId;
  final List<_AmbientParticle> particles;
  final double progress;
  final Color primaryAccent;
  final Color secondaryAccent;
  final bool isDark;

  const _SeasonalAmbientPainter({
    required this.seasonId,
    required this.particles,
    required this.progress,
    required this.primaryAccent,
    required this.secondaryAccent,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress * pi * 2;

    switch (seasonId) {
      case RetailSeasonId.christmas:
        _paintChristmas(canvas, size, t);
        break;
      case RetailSeasonId.newYear:
        _paintNewYear(canvas, size, t);
        break;
      case RetailSeasonId.avurudu:
        _paintAvurudu(canvas, size, t);
        break;
      case RetailSeasonId.vesakPoson:
        _paintVesakLanterns(canvas, size, t);
        break;
      case RetailSeasonId.deepavali:
        _paintDeepavali(canvas, size, t);
        break;
      case RetailSeasonId.none:
        break;
    }
  }

  // ─── 🎄 CHRISTMAS: Detailed Dendritic Snowflakes & Ice Crystals ───────────
  void _paintChristmas(Canvas canvas, Size size, double t) {
    final snowColor = isDark ? Colors.white : const Color(0xFF64748B);
    final tintColor = isDark ? const Color(0xFFBAE6FD) : const Color(0xFF38BDF8);

    // Feathered crimson & pine top glow wash with delicate warm fairy-light bokeh
    final topGlow = Rect.fromLTWH(0, 0, size.width, 110);
    canvas.drawRect(
      topGlow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFDC2626).withValues(alpha: isDark ? 0.055 : 0.032),
            Colors.transparent,
          ],
        ).createShader(topGlow),
    );
    const bulbColors = [
      Color(0xFFFDE047),
      Color(0xFFEF4444),
      Color(0xFF22C55E),
      Color(0xFF38BDF8),
    ];
    final bulbCount = (size.width / 110).clamp(5, 14).round();
    for (int i = 0; i < bulbCount; i++) {
      final bx = (i + 0.5) * (size.width / bulbCount);
      final by = 6.0 + sin(i * 1.15) * 4.0;
      final twinkle = 0.55 + 0.45 * sin(t * 1.8 + i * 1.3);
      final c = bulbColors[i % bulbColors.length];
      _drawRadialGlow(canvas, Offset(bx, by), 22, c.withValues(alpha: (isDark ? 0.14 : 0.09) * twinkle));
      canvas.drawCircle(Offset(bx, by), 2.1, Paint()..color = c.withValues(alpha: (isDark ? 0.48 : 0.35) * twinkle));
    }

    for (final p in particles) {
      final dy = ((p.y + progress * p.speed * 1.25) % 1.14) - 0.07;
      final dx = (p.x + sin(t * p.swayFreq + p.phase) * p.swayAmp) % 1.0;
      final cx = dx * size.width;
      final cy = dy * size.height;
      final alpha = (p.opacity * (isDark ? 0.72 : 0.48)).clamp(0.08, 0.78);

      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate(p.rotation + t * p.spinSpeed * 0.45);

      if (p.variant == 0 || p.variant == 1) {
        // Intricate 6-branch dendritic snowflake with crystal V-barbs
        final r = p.size;
        final stroke = Paint()
          ..color = (p.variant == 0 ? snowColor : tintColor).withValues(alpha: alpha)
          ..strokeWidth = (p.depth * 1.05).clamp(0.8, 1.5)
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;

        for (int k = 0; k < 6; k++) {
          final a = k * (pi / 3);
          final ex = cos(a) * r;
          final ey = sin(a) * r;
          canvas.drawLine(Offset.zero, Offset(ex, ey), stroke);

          // Secondary V-barbs at 55% and 80% along each branch
          if (r > 6.5) {
            for (final frac in [0.55, 0.80]) {
              final bx = cos(a) * r * frac;
              final by = sin(a) * r * frac;
              final barbLen = r * (frac == 0.55 ? 0.30 : 0.18);
              canvas.drawLine(
                Offset(bx, by),
                Offset(bx + cos(a + 0.75) * barbLen, by + sin(a + 0.75) * barbLen),
                stroke,
              );
              canvas.drawLine(
                Offset(bx, by),
                Offset(bx + cos(a - 0.75) * barbLen, by + sin(a - 0.75) * barbLen),
                stroke,
              );
            }
          }
        }
        // Center crystal hexagon ring
        canvas.drawCircle(Offset.zero, r * 0.18, stroke);
      } else {
        // Delicate diamond ice star with soft glow halo
        canvas.drawCircle(
          Offset.zero,
          p.size * 0.65,
          Paint()..color = snowColor.withValues(alpha: alpha * 0.22),
        );
        _drawEightPointStar(canvas, Offset.zero, p.size * 0.68, snowColor.withValues(alpha: alpha * 0.9));
      }

      canvas.restore();
    }
  }

  // ─── ✨ NEW YEAR: Confetti Ribbons, Diamond Stars & Soft Firework Blooms ──
  void _paintNewYear(Canvas canvas, Size size, double t) {
    const palette = [
      Color(0xFFFBBF24), // Champagne gold
      Color(0xFFFDE68A), // Soft gold
      Color(0xFF818CF8), // Royal indigo
    ];

    // Gentle, periodic translucent firework blooms high near the upper edges
    _drawSoftFireworkBloom(
      canvas,
      Offset(size.width * 0.18, size.height * 0.16),
      54,
      const Color(0xFFFBBF24),
      (progress * 2.0) % 1.0,
    );
    _drawSoftFireworkBloom(
      canvas,
      Offset(size.width * 0.82, size.height * 0.19),
      62,
      const Color(0xFF818CF8),
      (progress * 2.0 + 0.45) % 1.0,
    );

    for (final p in particles) {
      final dy = p.variant == 2
          ? 1.0 - (((p.y + progress * p.speed * 0.75) % 1.14) - 0.07)
          : ((p.y + progress * p.speed * 0.95) % 1.14) - 0.07;
      final dx = (p.x + sin(t * p.swayFreq + p.phase) * p.swayAmp) % 1.0;
      final color = palette[p.variant];
      final twinkle = 0.55 + 0.45 * sin(t * 2.5 + p.phase).abs();
      final alpha = (p.opacity * twinkle * (isDark ? 0.68 : 0.46)).clamp(0.1, 0.72);

      canvas.save();
      canvas.translate(dx * size.width, dy * size.height);
      canvas.rotate(p.rotation + t * p.spinSpeed);

      if (p.variant == 0) {
        // 3D tumbling metallic confetti ribbon
        final scaleY = (sin(t * 3.0 + p.phase)).abs().clamp(0.22, 1.0);
        canvas.scale(1.0, scaleY);
        final rect = Rect.fromCenter(center: Offset.zero, width: p.size * 1.15, height: p.size * 0.48);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(1.8)),
          Paint()..color = color.withValues(alpha: alpha),
        );
      } else if (p.variant == 1) {
        // Curling champagne streamer
        final path = Path()
          ..moveTo(-p.size * 0.7, 0)
          ..cubicTo(
            -p.size * 0.2, -p.size * 0.65,
            p.size * 0.2, p.size * 0.65,
            p.size * 0.7, 0,
          );
        canvas.drawPath(
          path,
          Paint()
            ..color = color.withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
      } else {
        // Crisp 8-point starburst diamond
        canvas.drawCircle(Offset.zero, p.size * 0.75, Paint()..color = color.withValues(alpha: alpha * 0.2));
        _drawEightPointStar(canvas, Offset.zero, p.size * 0.85, color.withValues(alpha: alpha));
      }

      canvas.restore();
    }
  }

  // ─── 🌞 AVURUDU: Dawn Sunbeams, Erabadu Branch, Koha Birds & Soft Petals ───
  void _paintAvurudu(Canvas canvas, Size size, double t) {
    // 1. Soft feathered Surya (dawn sun) radial glow in top-right corner
    final sunC = Offset(size.width - 36, -6);
    _drawRadialGlow(
      canvas,
      sunC,
      240,
      const Color(0xFFFB923C).withValues(alpha: isDark ? 0.085 : 0.105),
    );
    _drawRadialGlow(
      canvas,
      sunC,
      125,
      const Color(0xFFFDE047).withValues(alpha: isDark ? 0.10 : 0.12),
    );

    // 2. Feathered, softly tapered sunbeams (no hard stick lines!)
    for (int i = 0; i < 5; i++) {
      final baseAngle = pi * 0.56 + i * 0.21 + sin(t * 0.45 + i * 0.9) * 0.025;
      const spread = 0.075;
      final rayLen = 280.0 + (i % 2) * 80.0;
      final p1 = Offset(sunC.dx + cos(baseAngle - spread) * rayLen, sunC.dy + sin(baseAngle - spread) * rayLen);
      final p2 = Offset(sunC.dx + cos(baseAngle + spread) * rayLen, sunC.dy + sin(baseAngle + spread) * rayLen);
      final midEnd = Offset(sunC.dx + cos(baseAngle) * rayLen, sunC.dy + sin(baseAngle) * rayLen);
      final rayPath = Path()
        ..moveTo(sunC.dx, sunC.dy)
        ..lineTo(p1.dx, p1.dy)
        ..lineTo(p2.dx, p2.dy)
        ..close();
      final rayAlpha = (isDark ? 0.042 : 0.058) * (0.72 + 0.28 * sin(t * 0.9 + i * 1.4));
      canvas.drawPath(
        rayPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              const Color(0xFFFDE68A).withValues(alpha: rayAlpha),
              Colors.transparent,
            ],
          ).createShader(Rect.fromPoints(sunC, midEnd)),
      );
    }

    // 3. Delicate swaying top-left Erabadu branch framing the idle screen
    _drawCornerErabaduBranch(canvas, t);

    // 4. Two graceful distant Koha bird silhouettes gliding across the upper sky
    final birdAlpha = isDark ? 0.24 : 0.18;
    final birdColor = isDark ? const Color(0xFFFDE68A) : const Color(0xFF7C2D12);
    final b1x = ((progress * 0.72 + 0.15) % 1.24 - 0.12) * size.width;
    final b1y = 66.0 + sin(t * 1.2) * 8.0;
    _drawGlidingBird(canvas, Offset(b1x, b1y), 9.5, sin(t * 5.2), birdColor.withValues(alpha: birdAlpha));
    _drawGlidingBird(canvas, Offset(b1x - 24, b1y + 11), 7.2, sin(t * 5.2 - 0.9), birdColor.withValues(alpha: birdAlpha * 0.78));

    // 5. Iconic Sri Lankan Avurudu treat trio: කෙසෙල් (Kesel), කැවුම් (Kevum), කොකිස් (Kokis)
    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      final iconKind = i % 3; // 0: Kesel (bananas), 1: Kevum (konda kevum), 2: Kokis

      final dy = ((p.y + progress * p.speed * 0.36) % 1.18) - 0.09;
      final dx = (p.x + sin(t * p.swayFreq * 0.7 + p.phase) * p.swayAmp * 1.35) % 1.0;
      final alpha = (p.opacity * (isDark ? 0.70 : 0.60)).clamp(0.24, 0.76);
      final r = (p.size * 1.28).clamp(9.5, 15.5);
      final gentleTilt = sin(t * 1.2 + p.phase) * 0.14;

      canvas.save();
      canvas.translate(dx * size.width, dy * size.height);

      switch (iconKind) {
        case 0:
          // කෙසෙල් ඇවරිය (Kesel — ripe yellow banana hand)
          canvas.rotate(gentleTilt);
          _drawAvuruduKesel(canvas, r, alpha);
          break;
        case 1:
          // කොණ්ඩ කැවුම් (Konda Kevum — golden-brown oil cake with top-knot)
          canvas.rotate(gentleTilt * 0.85);
          _drawAvuruduKevum(canvas, r, alpha);
          break;
        case 2:
          // කොකිස් (Kokis — crispy 6-petal golden rosette cookie)
          canvas.rotate(t * p.spinSpeed * 0.25 + p.rotation);
          _drawAvuruduKokis(canvas, r, alpha);
          break;
      }

      canvas.restore();
    }
  }

  /// කෙසෙල් ඇවරිය (Kesel): hand of 3 ripe golden-yellow bananas with brown crown stem.
  void _drawAvuruduKesel(Canvas canvas, double r, double alpha) {
    final outline = Paint()
      ..color = const Color(0xFF92400E).withValues(alpha: alpha * 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.95
      ..strokeJoin = StrokeJoin.round;
    final tipP = Paint()..color = const Color(0xFF78350F).withValues(alpha: alpha * 0.92);

    // Draw 3 gently fanned bananas (left, right, then front-center)
    for (final spec in [
      (-0.38, -0.18, const Color(0xFFEAB308), const Color(0xFFCA8A04)),
      (0.38, 0.18, const Color(0xFFFACC15), const Color(0xFFEAB308)),
      (0.0, 0.0, const Color(0xFFFDE047), const Color(0xFFEAB308)),
    ]) {
      canvas.save();
      canvas.translate(spec.$1 * r, 0);
      canvas.rotate(spec.$2);

      final body = Path()
        ..moveTo(-r * 0.10, -r * 0.62)
        ..quadraticBezierTo(r * 0.36, -r * 0.12, r * 0.26, r * 0.56)
        ..quadraticBezierTo(r * 0.14, r * 0.76, -r * 0.02, r * 0.66)
        ..quadraticBezierTo(r * 0.02, r * 0.06, -r * 0.22, -r * 0.56)
        ..close();
      canvas.drawPath(
        body,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              spec.$3.withValues(alpha: alpha),
              spec.$4.withValues(alpha: alpha),
            ],
          ).createShader(Rect.fromCenter(center: Offset.zero, width: r * 0.8, height: r * 1.4)),
      );
      canvas.drawPath(body, outline);
      // Tiny dark brown flower tip at bottom of each banana
      canvas.drawCircle(Offset(r * 0.06, r * 0.67), (r * 0.075).clamp(0.8, 1.4), tipP);
      canvas.restore();
    }

    // Woody green-brown crown stem binding the banana hand together
    final stem = Path()
      ..moveTo(-r * 0.44, -r * 0.52)
      ..quadraticBezierTo(0, -r * 0.78, r * 0.40, -r * 0.52)
      ..lineTo(r * 0.28, -r * 0.36)
      ..quadraticBezierTo(0, -r * 0.50, -r * 0.32, -r * 0.36)
      ..close();
    canvas.drawPath(stem, Paint()..color = const Color(0xFF713F12).withValues(alpha: alpha * 0.92));
    // Short upper stem stalk
    canvas.drawRect(
      Rect.fromCenter(center: Offset(-r * 0.02, -r * 0.78), width: r * 0.22, height: r * 0.28),
      Paint()..color = const Color(0xFF65A30D).withValues(alpha: alpha * 0.85),
    );
  }

  /// කොණ්ඩ කැවුම් (Konda Kevum): iconic caramelized golden-brown oil cake with curled top-knot.
  void _drawAvuruduKevum(Canvas canvas, double r, double alpha) {
    final rimStroke = Paint()
      ..color = const Color(0xFF451A03).withValues(alpha: alpha * 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Slight warm base shadow
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, r * 0.58), width: r * 1.48, height: r * 0.42),
      Paint()..color = const Color(0xFF78350F).withValues(alpha: alpha * 0.28),
    );

    // Classic Konda Kevum silhouette: broad rounded saucer base rising into a wavy top-knot (konda)
    final kevum = Path()
      ..moveTo(0, r * 0.64)
      ..cubicTo(r * 0.92, r * 0.64, r * 0.96, r * 0.02, r * 0.40, -r * 0.14)
      ..cubicTo(r * 0.28, -r * 0.28, r * 0.32, -r * 0.58, r * 0.12, -r * 0.76)
      ..quadraticBezierTo(0, -r * 0.86, -r * 0.16, -r * 0.70)
      ..cubicTo(-r * 0.32, -r * 0.52, -r * 0.28, -r * 0.26, -r * 0.40, -r * 0.14)
      ..cubicTo(-r * 0.96, r * 0.02, -r * 0.92, r * 0.64, 0, r * 0.64)
      ..close();

    canvas.drawPath(
      kevum,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.22, -0.18),
          radius: 1.0,
          colors: [
            const Color(0xFFD97706).withValues(alpha: alpha), // Honey-amber sheen
            const Color(0xFF9A3412).withValues(alpha: alpha), // Rich caramelized brown
            const Color(0xFF7C2D12).withValues(alpha: alpha), // Crisp toasted edge
          ],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
    );
    canvas.drawPath(kevum, rimStroke);

    // Glossy fried honey highlight curve on left dome
    canvas.drawPath(
      Path()
        ..moveTo(-r * 0.52, r * 0.22)
        ..quadraticBezierTo(-r * 0.48, -r * 0.04, -r * 0.18, -r * 0.12),
      Paint()
        ..color = const Color(0xFFFDE68A).withValues(alpha: alpha * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
    // Swirl crease on the konda (top-knot)
    canvas.drawPath(
      Path()
        ..moveTo(-r * 0.12, -r * 0.40)
        ..quadraticBezierTo(r * 0.04, -r * 0.56, r * 0.16, -r * 0.36),
      Paint()
        ..color = const Color(0xFFFBBF24).withValues(alpha: alpha * 0.48)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeCap = StrokeCap.round,
    );
    // Subtle crispy fried edge speckles
    final dotP = Paint()..color = const Color(0xFFFEF3C7).withValues(alpha: alpha * 0.35);
    canvas.drawCircle(Offset(r * 0.38, r * 0.26), (r * 0.065).clamp(0.7, 1.2), dotP);
    canvas.drawCircle(Offset(r * 0.22, r * 0.40), (r * 0.055).clamp(0.6, 1.0), dotP);
    canvas.drawCircle(Offset(-r * 0.26, r * 0.38), (r * 0.055).clamp(0.6, 1.0), dotP);
  }

  /// කොකිස් (Kokis): crisp 6-petal golden rosette cookie with lacy inner rings.
  void _drawAvuruduKokis(Canvas canvas, double r, double alpha) {
    final fill = Paint()..color = const Color(0xFFF59E0B).withValues(alpha: alpha);
    final crispyEdge = Paint()
      ..color = const Color(0xFF92400E).withValues(alpha: alpha * 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final lace = Paint()
      ..color = const Color(0xFFFDE68A).withValues(alpha: alpha * 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05;

    // 6 rounded scalloped rosette petals
    for (int k = 0; k < 6; k++) {
      canvas.save();
      canvas.rotate(k * (pi / 3));
      final pRect = Rect.fromCenter(center: Offset(0, -r * 0.50), width: r * 0.52, height: r * 0.78);
      canvas.drawOval(pRect, fill);
      canvas.drawOval(pRect, crispyEdge);
      canvas.restore();
    }
    // Outer crispy lacy ring + warm golden hub
    canvas.drawCircle(Offset.zero, r * 0.52, fill);
    canvas.drawCircle(Offset.zero, r * 0.44, lace);
    // Tiny center hole (shows through subtly against dark/light themes)
    canvas.drawCircle(Offset.zero, r * 0.16, Paint()..color = (isDark ? const Color(0xFF1E293B) : const Color(0xFFFEF3C7)).withValues(alpha: alpha * 0.95));
    canvas.drawCircle(Offset.zero, r * 0.16, crispyEdge);
  }

  // ─── 🪔 VESAK / POSON: Glowing Octagonal Vesak Kudu & Full-Moon Serenity ──
  void _paintVesakLanterns(Canvas canvas, Size size, double t) {
    // Calm Poya full-moon radial glow in top-right sky
    final moonC = Offset(size.width - 78, 54);
    _drawRadialGlow(
      canvas,
      moonC,
      110,
      const Color(0xFFFEF3C7).withValues(alpha: isDark ? 0.11 : 0.14),
    );
    canvas.drawCircle(
      moonC,
      18,
      Paint()..color = const Color(0xFFFFFBEB).withValues(alpha: isDark ? 0.22 : 0.32),
    );

    for (final p in particles) {
      final dy = 1.0 - (((p.y + progress * p.speed * 0.42) % 1.18) - 0.09);
      final dx = (p.x + sin(t * p.swayFreq * 0.75 + p.phase) * p.swayAmp) % 1.0;
      final pulse = 0.72 + 0.28 * sin(t * 1.8 + p.phase);
      final alpha = (p.opacity * pulse * (isDark ? 0.56 : 0.40)).clamp(0.12, 0.65);

      canvas.save();
      canvas.translate(dx * size.width, dy * size.height);
      final sway = sin(t * 1.4 + p.phase) * 0.08;
      canvas.rotate(sway);

      if (p.variant == 0 || p.variant == 1) {
        // Miniature glowing octagonal Vesak Kudu with smooth radial candle halo
        final r = p.size * 0.9;
        _drawRadialGlow(
          canvas,
          Offset.zero,
          r * 2.2,
          const Color(0xFFF59E0B).withValues(alpha: alpha * 0.34),
        );
        final body = Path()
          ..moveTo(0, -r)
          ..lineTo(r * 0.8, -r * 0.35)
          ..lineTo(r * 0.8, r * 0.35)
          ..lineTo(0, r * 0.95)
          ..lineTo(-r * 0.8, r * 0.35)
          ..lineTo(-r * 0.8, -r * 0.35)
          ..close();
        canvas.drawPath(
          body,
          Paint()..color = (p.variant == 0 ? const Color(0xFFFDE68A) : const Color(0xFFFBBF24)).withValues(alpha: alpha * 0.85),
        );
        canvas.drawPath(
          body,
          Paint()
            ..color = const Color(0xFFD97706).withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        // Inner warm candle core
        canvas.drawCircle(Offset.zero, r * 0.28, Paint()..color = const Color(0xFFFFFBEB).withValues(alpha: (alpha * 1.2).clamp(0.0, 1.0)));
        // Thin vertical rib
        canvas.drawLine(Offset(0, -r), Offset(0, r * 0.95), Paint()..color = const Color(0xFFB45309).withValues(alpha: alpha * 0.6)..strokeWidth = 0.7);
        // Delicate swaying bottom tassels
        final tailSway = sin(t * 3.0 + p.phase) * r * 0.22;
        final tasselP = Paint()
          ..color = const Color(0xFFFEF3C7).withValues(alpha: alpha * 0.85)
          ..strokeWidth = 1.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(-r * 0.35, r * 0.68), Offset(-r * 0.42 + tailSway, r * 1.55), tasselP);
        canvas.drawLine(Offset(0, r * 0.92), Offset(tailSway, r * 1.75), tasselP);
        canvas.drawLine(Offset(r * 0.35, r * 0.68), Offset(r * 0.42 + tailSway, r * 1.55), tasselP);
      } else {
        // Serene 3-petal Nelum (lotus) bud drifting upward
        final r = p.size * 0.85;
        for (final tilt in [-0.42, 0.42, 0.0]) {
          canvas.save();
          canvas.rotate(tilt);
          final petal = Path()
            ..moveTo(0, -r * 0.72)
            ..quadraticBezierTo(r * 0.42, 0, 0, r * 0.58)
            ..quadraticBezierTo(-r * 0.42, 0, 0, -r * 0.72)
            ..close();
          canvas.drawPath(
            petal,
            Paint()
              ..color = (tilt == 0.0 ? const Color(0xFFFED7AA) : const Color(0xFFFDA4AF))
                  .withValues(alpha: alpha * (tilt == 0.0 ? 0.92 : 0.68)),
          );
          canvas.restore();
        }
      }

      canvas.restore();
    }
  }

  // ─── 🪔 DEEPAVALI: Miniature Brass Diya Lamps, Marigold Petals & Sparks ────
  void _paintDeepavali(Canvas canvas, Size size, double t) {
    // Soft royal violet & marigold glow along upper corners
    _drawRadialGlow(
      canvas,
      const Offset(40, 10),
      190,
      const Color(0xFFA855F7).withValues(alpha: isDark ? 0.075 : 0.05),
    );
    _drawRadialGlow(
      canvas,
      Offset(size.width - 40, 10),
      190,
      const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.075 : 0.055),
    );

    for (final p in particles) {
      final dy = 1.0 - (((p.y + progress * p.speed * 0.55) % 1.16) - 0.08);
      final dx = (p.x + sin(t * p.swayFreq + p.phase) * p.swayAmp) % 1.0;
      final flicker = 0.68 + 0.32 * sin(t * 4.5 + p.phase).abs();
      final alpha = (p.opacity * flicker * (isDark ? 0.62 : 0.44)).clamp(0.12, 0.72);

      canvas.save();
      canvas.translate(dx * size.width, dy * size.height);

      if (p.variant == 0) {
        // Miniature glowing brass Diya lamp with radial flickering flame halo
        final w = p.size * 1.15;
        _drawRadialGlow(
          canvas,
          Offset(0, -w * 0.35),
          w * 1.75,
          const Color(0xFFF59E0B).withValues(alpha: alpha * 0.34),
        );
        // Brass bowl
        final bowl = Path()
          ..moveTo(-w * 0.65, 0)
          ..quadraticBezierTo(0, w * 0.55, w * 0.65, 0)
          ..lineTo(w * 0.35, -w * 0.08)
          ..quadraticBezierTo(0, w * 0.16, -w * 0.35, -w * 0.08)
          ..close();
        canvas.drawPath(bowl, Paint()..color = const Color(0xFFB45309).withValues(alpha: alpha));
        // Teardrop flame
        final flame = Path()
          ..moveTo(0, -w * 0.85 * (0.9 + 0.15 * flicker))
          ..quadraticBezierTo(w * 0.30, -w * 0.35, 0, -w * 0.05)
          ..quadraticBezierTo(-w * 0.30, -w * 0.35, 0, -w * 0.85 * (0.9 + 0.15 * flicker))
          ..close();
        canvas.drawPath(flame, Paint()..color = const Color(0xFFFBBF24).withValues(alpha: (alpha * 1.15).clamp(0.0, 1.0)));
        canvas.drawCircle(Offset(0, -w * 0.26), w * 0.14, Paint()..color = const Color(0xFFFFFBEB).withValues(alpha: (alpha * 1.25).clamp(0.0, 1.0)));
      } else if (p.variant == 1) {
        // Detailed 8-point violet-gold festive spark
        _drawEightPointStar(canvas, Offset.zero, p.size * 0.82, const Color(0xFFA855F7).withValues(alpha: alpha));
        _drawEightPointStar(canvas, Offset.zero, p.size * 0.42, const Color(0xFFFDE68A).withValues(alpha: alpha));
      } else {
        // Detailed marigold petal
        canvas.rotate(p.rotation + t * p.spinSpeed * 0.6);
        final path = Path()
          ..moveTo(-p.size * 0.72, 0)
          ..quadraticBezierTo(0, -p.size * 0.42, p.size * 0.72, 0)
          ..quadraticBezierTo(0, p.size * 0.34, -p.size * 0.72, 0)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFF59E0B).withValues(alpha: alpha));
      }

      canvas.restore();
    }
  }

  void _drawRadialGlow(Canvas canvas, Offset center, double radius, Color color) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [color, Colors.transparent],
        ).createShader(rect),
    );
  }

  void _drawCornerErabaduBranch(Canvas canvas, double t) {
    final sway = sin(t * 0.9) * 0.025;
    final alpha = isDark ? 0.50 : 0.42;

    canvas.save();
    canvas.translate(-8, -6);
    canvas.rotate(sway);

    final bark = Paint()
      ..color = (isDark ? const Color(0xFF78350F) : const Color(0xFF5C2B10)).withValues(alpha: alpha * 0.85)
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Slender curving branch reaching gently into the top-left corner
    final branch = Path()
      ..moveTo(0, 12)
      ..quadraticBezierTo(48, 22, 108, 12)
      ..quadraticBezierTo(132, 8, 152, 22);
    canvas.drawPath(branch, bark);
    canvas.drawPath(
      Path()
        ..moveTo(54, 18)
        ..quadraticBezierTo(70, 38, 92, 46),
      bark..strokeWidth = 2.0,
    );

    // Subtle soft Erabadu leaf behind the blossoms
    void drawLeaf(Offset pos, double rot, double len) {
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(rot);
      final leaf = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(len * 0.45, -len * 0.36, len, 0)
        ..quadraticBezierTo(len * 0.45, len * 0.36, 0, 0)
        ..close();
      canvas.drawPath(leaf, Paint()..color = const Color(0xFF15803D).withValues(alpha: alpha * 0.58));
      canvas.restore();
    }

    drawLeaf(const Offset(40, 16), 0.72, 22);
    drawLeaf(const Offset(76, 15), -0.45, 20);
    drawLeaf(const Offset(122, 14), 0.65, 19);

    // Authentic clustered Erabadu scarlet flame blooms
    void drawErabaduCluster(Offset pos, double scale, double rot) {
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(rot);
      canvas.scale(scale);

      // Tiny dark reddish calyx base
      canvas.drawCircle(Offset.zero, 4.5, Paint()..color = const Color(0xFF7F1D1D).withValues(alpha: alpha));
      for (final p in [
        (-0.55, 17.0, const Color(0xFFDC2626)),
        (-0.18, 22.0, const Color(0xFFEF4444)),
        (0.20, 20.0, const Color(0xFFEA580C)),
        (0.58, 15.0, const Color(0xFFDC2626)),
      ]) {
        canvas.save();
        canvas.rotate(p.$1);
        final flame = Path()
          ..moveTo(0, 2)
          ..quadraticBezierTo(-5.2, -p.$2 * 0.55, 1.5, -p.$2)
          ..quadraticBezierTo(5.8, -p.$2 * 0.45, 0, 2)
          ..close();
        canvas.drawPath(flame, Paint()..color = p.$3.withValues(alpha: alpha));
        canvas.restore();
      }
      // Delicate golden stamen tips
      final stamen = Paint()..color = const Color(0xFFFDE047).withValues(alpha: alpha * 0.9);
      canvas.drawCircle(const Offset(-2, -16), 1.3, stamen);
      canvas.drawCircle(const Offset(2.5, -18), 1.3, stamen);
      canvas.restore();
    }

    drawErabaduCluster(const Offset(58, 18), 0.95, 2.35);
    drawErabaduCluster(const Offset(94, 46), 0.85, 2.0);
    drawErabaduCluster(const Offset(146, 22), 0.88, 2.15);

    canvas.restore();
  }

  void _drawGlidingBird(Canvas canvas, Offset c, double span, double flap, Color color) {
    final wingY = flap * span * 0.42;
    final path = Path()
      ..moveTo(c.dx - span, c.dy + wingY)
      ..quadraticBezierTo(c.dx - span * 0.42, c.dy - span * 0.34, c.dx, c.dy)
      ..quadraticBezierTo(c.dx + span * 0.42, c.dy - span * 0.34, c.dx + span, c.dy + wingY);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawSoftFireworkBloom(Canvas canvas, Offset c, double maxR, Color color, double phase) {
    // Expand smoothly from 0..0.75, fade out softly 0.65..1.0
    if (phase > 0.92) return;
    final expand = Curves.easeOut.transform((phase / 0.72).clamp(0.0, 1.0));
    final fade = (1.0 - ((phase - 0.35) / 0.57).clamp(0.0, 1.0));
    final alpha = fade * (isDark ? 0.34 : 0.22);
    if (alpha <= 0.01) return;

    _drawRadialGlow(canvas, c, maxR * 0.55 * expand, color.withValues(alpha: alpha * 0.35));
    final spoke = Paint()
      ..color = color.withValues(alpha: alpha)
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 12; i++) {
      final a = i * (pi / 6);
      final r1 = maxR * 0.22 * expand;
      final r2 = maxR * expand;
      canvas.drawLine(
        Offset(c.dx + cos(a) * r1, c.dy + sin(a) * r1),
        Offset(c.dx + cos(a) * r2, c.dy + sin(a) * r2),
        spoke,
      );
      canvas.drawCircle(
        Offset(c.dx + cos(a) * r2, c.dy + sin(a) * r2),
        1.5,
        Paint()..color = const Color(0xFFFFFBEB).withValues(alpha: alpha * 0.95),
      );
    }
  }

  void _drawEightPointStar(Canvas canvas, Offset c, double r, Color color) {
    final path = Path();
    for (int i = 0; i < 16; i++) {
      final a = i * (pi / 8);
      final rad = i.isEven ? r : r * 0.26;
      final px = c.dx + cos(a) * rad;
      final py = c.dy + sin(a) * rad;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SeasonalAmbientPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.seasonId != seasonId ||
      oldDelegate.isDark != isDark;
}
