import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/seasonal_theme_service.dart';
import 'seasonal_game_painters.dart';

/// Hand-crafted animated empty-cart mini runner game ("QuickBill Dash").
/// Uses custom vector artwork via [SeasonalGameArtPainter] (zero emojis!)
/// adapting sky gradients, parallax hills/silhouettes, ground terrain, hero sprite,
/// collectibles, and obstacles across all 5 Sri Lankan retail seasons.
class EmptyCartMiniGame extends ConsumerStatefulWidget {
  final bool isDark;
  final String emptyTitle;
  final String emptySubtitle;

  const EmptyCartMiniGame({
    super.key,
    this.isDark = false,
    required this.emptyTitle,
    required this.emptySubtitle,
  });

  @override
  ConsumerState<EmptyCartMiniGame> createState() => _EmptyCartMiniGameState();
}

class _EmptyCartMiniGameState extends ConsumerState<EmptyCartMiniGame> {
  final Random _rng = Random();
  Timer? _loop;

  bool _running = false;
  bool _gameOver = false;
  double _playerY = 0;
  double _velocityY = 0;
  int _jumpsUsed = 0;

  double _obstacleX = 1.1;
  bool _isFlyingObstacle = false;
  bool _isTallObstacle = false;

  double _coinX = 0.72;
  double _coinY = 48;
  bool _coinActive = true;

  double _cloudX = 0.8;
  double _scrollPhase = 0.0;
  int _score = 0;
  int _bestScore = 0;
  int _coinsCollected = 0;

  @override
  void dispose() {
    _loop?.cancel();
    super.dispose();
  }

  void _startOrJump() {
    if (!_running || _gameOver) {
      _loop?.cancel();
      setState(() {
        _running = true;
        _gameOver = false;
        _playerY = 0;
        _velocityY = 0;
        _jumpsUsed = 0;
        _obstacleX = 1.1;
        _isFlyingObstacle = false;
        _isTallObstacle = false;
        _coinX = 0.75;
        _coinY = 50;
        _coinActive = true;
        _scrollPhase = 0.0;
        _score = 0;
        _coinsCollected = 0;
      });
      _loop = Timer.periodic(const Duration(milliseconds: 16), (_) => _tick());
      return;
    }

    // Double Jump!
    if (_jumpsUsed < 2) {
      setState(() {
        _velocityY = _jumpsUsed == 0 ? 9.5 : 8.2;
        _jumpsUsed++;
      });
    }
  }

  void _tick() {
    if (!mounted || !_running) return;
    setState(() {
      _playerY = (_playerY + _velocityY).clamp(0.0, 82.0);
      if (_playerY > 0) {
        _velocityY -= 0.70;
        if (_playerY >= 82.0 && _velocityY > 0) _velocityY = 0;
      } else {
        _velocityY = 0;
        _jumpsUsed = 0;
      }

      final level = 1 + (_score ~/ 25);
      final speed = 0.017 + min(0.016, level * 0.0022);
      _scrollPhase += speed * 1.4;

      // Parallax drift
      _cloudX -= speed * 0.35;
      if (_cloudX < -0.2) _cloudX = 1.15;

      // Move obstacle
      _obstacleX -= speed;
      if (_obstacleX < -0.12) {
        _obstacleX = 1.08 + _rng.nextDouble() * 0.2;
        _score += 2;
        if (_score > _bestScore) _bestScore = _score;
        _isFlyingObstacle = _score >= 10 && _rng.nextInt(3) == 0;
        _isTallObstacle = !_isFlyingObstacle && _score >= 6 && _rng.nextInt(3) == 0;
      }

      // Move collectible bonus
      _coinX -= speed * 0.9;
      if (_coinX < -0.1) {
        _coinX = 1.15 + _rng.nextDouble() * 0.4;
        _coinY = 24 + _rng.nextDouble() * 48;
        _coinActive = true;
      }

      // Pickup collision
      if (_coinActive &&
          (_coinX - 0.16).abs() < 0.09 &&
          (_playerY - _coinY).abs() < 26) {
        _coinActive = false;
        _coinsCollected++;
        _score += 5;
        if (_score > _bestScore) _bestScore = _score;
      }

      // Hazard collision
      final obsBottom = _isFlyingObstacle ? 44.0 : 0.0;
      final obsTop = _isFlyingObstacle ? 64.0 : (_isTallObstacle ? 30.0 : 20.0);
      if ((_obstacleX - 0.16).abs() < 0.065 &&
          _playerY + 18 > obsBottom &&
          _playerY < obsTop) {
        _gameOver = true;
        _running = false;
        _loop?.cancel();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final seasonOverride = ref.watch(seasonalThemeOverrideProvider);
    final season = SeasonalThemeService.resolve(override: seasonOverride);
    final accent = season.isActive ? season.primaryAccent : const Color(0xFF10B981);

    final textPrimary = widget.isDark ? Colors.white70 : const Color(0xFF475569);
    final textMuted = widget.isDark ? Colors.white38 : const Color(0xFF94A3B8);
    final level = 1 + (_score ~/ 25);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _startOrJump,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Seamless borderless vector scene blended directly into the POS theme
                SizedBox(
                  width: 268,
                  height: 148,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: SeasonalGameArtPainter(
                              seasonId: season.id,
                              isDark: widget.isDark,
                              isRunning: _running,
                              isGameOver: _gameOver,
                              playerY: _playerY,
                              velocityY: _velocityY,
                              obstacleX: _obstacleX,
                              isFlyingObstacle: _isFlyingObstacle,
                              isTallObstacle: _isTallObstacle,
                              coinX: _coinX,
                              coinY: _coinY,
                              coinActive: _coinActive,
                              cloudX: _cloudX,
                              scrollPhase: _scrollPhase,
                            ),
                          ),
                        ),
                      ),
                      // Minimal floating HUD shown only while playing or after game over
                      if (_running || _gameOver)
                        Positioned(
                          top: 2,
                          left: 8,
                          right: 8,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: widget.isDark ? 0.2 : 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'LV $level  •  +${_coinsCollected * 5}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
                                ),
                              ),
                              Text(
                                '$_score  •  HI $_bestScore',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _gameOver
                      ? 'Game Over • Score $_score'
                      : widget.emptyTitle,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _running
                      ? 'Tap to Jump (x2 Double Jump)'
                      : _gameOver
                          ? 'Tap to play again or scan a product'
                          : widget.emptySubtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: textMuted,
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
