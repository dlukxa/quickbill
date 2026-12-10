import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lightweight POS audio feedback for barcode scans (success click & error alert).
class PosSoundService {
  PosSoundService._();
  static final PosSoundService instance = PosSoundService._();

  static const String _prefKey = 'pos_scan_sounds_enabled';
  bool _enabled = true;
  bool _loaded = false;

  bool get isEnabled => _enabled;

  Future<void> init() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_prefKey) ?? true;
    _loaded = true;
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, value);
  }

  Future<void> playSuccess() async {
    if (!_loaded) await init();
    if (!_enabled) return;
    try {
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {}
  }

  Future<void> playError() async {
    if (!_loaded) await init();
    if (!_enabled) return;
    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {}
  }
}
