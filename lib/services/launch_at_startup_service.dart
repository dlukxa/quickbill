import 'dart:io';

/// Zero-dependency desktop "Launch at Startup" helper for Windows and macOS.
/// - Windows: manages `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\QuickBillPOS`
/// - macOS: manages `~/Library/LaunchAgents/com.quickbill.pos.plist`
class LaunchAtStartupService {
  LaunchAtStartupService._();
  static final LaunchAtStartupService instance = LaunchAtStartupService._();

  static const String _windowsRunKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String _windowsValueName = 'QuickBillPOS';
  static const String _macLabel = 'com.quickbill.pos';

  bool get isSupported => Platform.isWindows || Platform.isMacOS;

  File? get _macPlistFile {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    return File('$home/Library/LaunchAgents/$_macLabel.plist');
  }

  Future<bool> isEnabled() async {
    try {
      if (Platform.isWindows) {
        final result = await Process.run(
          'reg',
          ['query', _windowsRunKey, '/v', _windowsValueName],
        );
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final file = _macPlistFile;
        return file != null && await file.exists();
      }
    } catch (_) {}
    return false;
  }

  Future<bool> setEnabled(bool enabled) async {
    try {
      if (Platform.isWindows) {
        if (enabled) {
          final exePath = Platform.resolvedExecutable;
          final res = await Process.run(
            'reg',
            [
              'add',
              _windowsRunKey,
              '/v',
              _windowsValueName,
              '/t',
              'REG_SZ',
              '/d',
              '"$exePath"',
              '/f',
            ],
          );
          return res.exitCode == 0;
        } else {
          final res = await Process.run(
            'reg',
            ['delete', _windowsRunKey, '/v', _windowsValueName, '/f'],
          );
          return res.exitCode == 0;
        }
      }

      if (Platform.isMacOS) {
        final file = _macPlistFile;
        if (file == null) return false;
        if (enabled) {
          await file.parent.create(recursive: true);
          // Point to the enclosing .app bundle if running from inside *.app/Contents/MacOS/
          final exe = Platform.resolvedExecutable;
          final appIdx = exe.indexOf('.app/Contents/MacOS/');
          final programArgs = appIdx != -1
              ? '''
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>${exe.substring(0, appIdx + 4)}</string>'''
              : '    <string>$exe</string>';
          final plist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$_macLabel</string>
  <key>ProgramArguments</key>
  <array>
$programArgs
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
''';
          await file.writeAsString(plist);
          return true;
        } else {
          if (await file.exists()) {
            await file.delete();
          }
          return true;
        }
      }
    } catch (_) {}
    return false;
  }
}
