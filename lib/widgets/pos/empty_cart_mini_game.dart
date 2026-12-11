import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';

/// Seamless animated & adventurous empty-cart mini runner game ("QuickBill Dash").
/// Features: double jump, collectible bonus coins (+5), scrolling clouds,
/// ground boxes & flying QR obstacles, and progressive speed levels.
class EmptyCartMiniGame extends StatefulWidget {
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
  State<EmptyCartMiniGame> createState() => _EmptyCartMiniGameState();
}

class _EmptyCartMiniGameState extends State<EmptyCartMiniGame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _idleCtrl;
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

  double _coinX = 0.7;
  double _coinY = 48;
  bool _coinActive = true;

  double _cloudX = 0.8;
  int _score = 0;
  int _bestScore = 0;
  int _coinsCollected = 0;

  @override
  void initState() {
    super.initState();
    // Do NOT call `..repeat()` while idle — running a 60fps ticker continuously
    // inside the desktop IndexedStack causes 10–30% idle CPU & "Very high" power usage.
    _idleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
      value: 0.25,
    );
  }

  @override
  void dispose() {
    _idleCtrl.dispose();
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
        _score = 0;
        _coinsCollected = 0;
      });
      _loop = Timer.periodic(const Duration(milliseconds: 16), (_) => _tick());
      return;
    }

    // Support Double Jump!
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

      // Parallax cloud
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

      // Move collectible coin
      _coinX -= speed * 0.9;
      if (_coinX < -0.1) {
        _coinX = 1.15 + _rng.nextDouble() * 0.4;
        _coinY = 24 + _rng.nextDouble() * 48;
        _coinActive = true;
      }

      // Coin pickup
      if (_coinActive &&
          (_coinX - 0.16).abs() < 0.08 &&
          (_playerY - _coinY).abs() < 24) {
        _coinActive = false;
        _coinsCollected++;
        _score += 5;
        if (_score > _bestScore) _bestScore = _score;
      }

      // Collision check
      final obsBottom = _isFlyingObstacle ? 42.0 : 0.0;
      final obsTop = _isFlyingObstacle ? 62.0 : (_isTallObstacle ? 30.0 : 20.0);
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
    final textPrimary =
        widget.isDark ? Colors.white70 : const Color(0xFF475569);
    final textMuted =
        widget.isDark ? Colors.white38 : const Color(0xFF94A3B8);
    final groundColor = widget.isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFCBD5E1);
    final level = 1 + (_score ~/ 25);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _startOrJump,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 250,
              height: 155,
              child: AnimatedBuilder(
                animation: _idleCtrl,
                builder: (context, _) {
                  final bob = _running
                      ? 0.0
                      : sin(_idleCtrl.value * 2 * pi).abs() * 6.0;
                  final floatX = _running
                      ? 0.0
                      : sin(_idleCtrl.value * 2 * pi) * 4.0;
                  final sparkleAlpha =
                      0.35 + 0.45 * sin(_idleCtrl.value * 2 * pi).abs();

                  return Stack(
                    children: [
                      if (_running || _gameOver)
                        Positioned(
                          top: 0,
                          left: 4,
                          right: 4,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'LV $level  •  ★ $_coinsCollected',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                              ),
                              Text(
                                '$_score  •  HI $_bestScore',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      // Scrolling cloud
                      if (_running)
                        Positioned(
                          left: (_cloudX * 220).clamp(-30.0, 240.0),
                          top: 24,
                          child: Icon(
                            Icons.cloud_rounded,
                            size: 22,
                            color: textMuted.withValues(alpha: 0.35),
                          ),
                        ),
                      // Idle floating stars
                      if (!_running && !_gameOver) ...[
                        Positioned(
                          left: 68 + floatX,
                          top: 32 - bob * 0.5,
                          child: Icon(
                            Icons.auto_awesome,
                            size: 14,
                            color: const Color(0xFF10B981)
                                .withValues(alpha: sparkleAlpha),
                          ),
                        ),
                        Positioned(
                          right: 64 - floatX,
                          top: 40 + bob * 0.4,
                          child: Icon(
                            Icons.stars_rounded,
                            size: 14,
                            color: Colors.amber
                                .withValues(alpha: sparkleAlpha * 0.9),
                          ),
                        ),
                      ],
                      // Ground track
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 14,
                        child: Container(
                          height: 1.5,
                          decoration: BoxDecoration(
                            color: groundColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      // Collectible Star Coin (+5)
                      if (_running && _coinActive)
                        Positioned(
                          left: (_coinX * 210).clamp(-20.0, 230.0),
                          bottom: 18 + _coinY,
                          child: const Icon(
                            Icons.monetization_on_rounded,
                            size: 16,
                            color: Colors.amber,
                          ),
                        ),
                      // Player Cart (tilts slightly during double jump)
                      Positioned(
                        left: _running || _gameOver ? 28 : 106 + floatX,
                        bottom: 16 + (_running ? _playerY : bob),
                        child: Transform.rotate(
                          angle: _jumpsUsed == 2 ? -0.18 : 0.0,
                          child: Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: (_gameOver
                                      ? Colors.redAccent
                                      : _jumpsUsed == 2
                                          ? Colors.amber
                                          : const Color(0xFF10B981))
                                  .withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.shopping_cart_rounded,
                              size: _running || _gameOver ? 22 : 28,
                              color: _gameOver
                                  ? Colors.redAccent
                                  : _jumpsUsed == 2
                                      ? Colors.amber.shade700
                                      : const Color(0xFF10B981),
                            ),
                          ),
                        ),
                      ),
                      // Hazard (Ground box, Tall box, or Flying drone)
                      if (_running || _gameOver)
                        Positioned(
                          left: (_obstacleX * 210).clamp(-20.0, 230.0),
                          bottom: _isFlyingObstacle ? 58 : 16,
                          child: Icon(
                            _isFlyingObstacle
                                ? Icons.qr_code_2_rounded
                                : _isTallObstacle
                                    ? Icons.all_inbox_rounded
                                    : Icons.inventory_2_rounded,
                            size: _isTallObstacle ? 24 : 20,
                            color: _isFlyingObstacle
                                ? Colors.deepPurpleAccent
                                : Colors.orange,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _gameOver
                  ? 'Game Over • Score $_score (★ $_coinsCollected)'
                  : widget.emptyTitle,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _running
                  ? 'Tap to Jump (x2 Double Jump!) • Grab ★ Coins'
                  : _gameOver
                      ? 'Tap to play again or scan a product'
                      : '${widget.emptySubtitle} • Tap cart for Adventure!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
