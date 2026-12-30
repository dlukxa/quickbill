import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'config/theme.dart';
import 'services/auth_service.dart';
import 'providers/preference_provider.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'generated/l10n/app_localizations.dart';
import 'screens/auth/auth_wrapper.dart';
import 'screens/startup/startup_loading_screen.dart';
import 'screens/startup/language_selection_screen.dart';
import 'utils/fallback_localizations.dart';
import 'screens/desktop/desktop_wrapper.dart';
import 'services/startup_logger.dart';
import 'widgets/developer_diagnostic_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';
import 'dart:ffi';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep decoded image RAM lean for low-memory PCs & phones (images stay cached on disk).
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024; // 32 MB
  StartupLogger.logSystemInfo(version: '1.1.13');
  StartupLogger.log('QuickBill POS engine entry: main() initialized');

  // Protect against fatal crashes from uncaught errors
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    StartupLogger.logError('FlutterRuntime', details.exception, details.stack);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    StartupLogger.logError('UncaughtAsync', error, stack);
    return true; // Prevents process termination
  };

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    if (Platform.isWindows) {
      try {
        open.overrideFor(OperatingSystem.windows, () {
          try {
            final exeDir = File(Platform.resolvedExecutable).parent.path;
            final localDll = File('$exeDir\\sqlite3.dll');
            if (localDll.existsSync()) {
              return DynamicLibrary.open(localDll.path);
            }
          } catch (e) {
            debugPrint('⚠️ Error opening local sqlite3.dll: $e');
          }
          return DynamicLibrary.open('sqlite3.dll');
        });
      } catch (e) {
        debugPrint('⚠️ open.overrideFor notice: $e');
      }
    }
    databaseFactory = databaseFactoryFfi;
    try {
      sqfliteFfiInit();
    } catch (e, stack) {
      debugPrint('⚠️ sqfliteFfiInit initialization notice: $e\n$stack');
    }
  }

    // ZEN ERROR SHIELD & DEVELOPER DIAGNOSTICS - Replaces the 'Red Screen' with technical details
    ErrorWidget.builder = (FlutterErrorDetails details) {
      StartupLogger.logError('WidgetBuild', details.exception, details.stack);
      return DeveloperDiagnosticScreen(details: details);
    };

  runApp(
    const RestartWidget(
      child: ProviderScope(
        child: QuickBillLoaderApp(),
      ),
    ),
  );
}

/// A wrapper widget that allows programmatic restarting of the entire app.
/// It works by providing a new UniqueKey to its child, forcing a complete rebuild
/// from the root, effectively wiping out all State and ProviderScope instances.
class RestartWidget extends StatefulWidget {
  final Widget child;

  const RestartWidget({super.key, required this.child});

  static void restartApp(BuildContext context) {
    context.findAncestorStateOfType<_RestartWidgetState>()?.restartApp();
  }

  @override
  State<RestartWidget> createState() => _RestartWidgetState();
}

class _RestartWidgetState extends State<RestartWidget> {
  Key key = UniqueKey();

  void restartApp() {
    setState(() {
      key = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: key,
      child: widget.child,
    );
  }
}

class QuickBillLoaderApp extends StatefulWidget {
  const QuickBillLoaderApp({super.key});

  @override
  State<QuickBillLoaderApp> createState() => _QuickBillLoaderAppState();
}

class _QuickBillLoaderAppState extends State<QuickBillLoaderApp> {
  bool _isInitialized = false;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 380),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: !_isInitialized
          ? MaterialApp(
              key: const ValueKey('loader_app'),
              title: 'QuickBill POS',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.system,
              home: StartupLoadingScreen(
                onInitializationComplete: () {
                  StartupLogger.log('QuickBillLoaderApp: onInitializationComplete fired -> transitioning to QuickBillApp');
                  setState(() {
                    _isInitialized = true;
                  });
                },
              ),
            )
          : const QuickBillApp(key: ValueKey('main_app')),
    );
  }
}

class QuickBillApp extends ConsumerWidget {
  const QuickBillApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final authState = ref.watch(authStateProvider);
    final isDark = settings.isDarkMode;

    // ─── Windows / macOS / Linux Desktop ─────────────────────────────────────
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      StartupLogger.log('QuickBillApp.build() -> Mounting DesktopWrapper');
      return MaterialApp(
        title: 'QuickBill POS — Desktop',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const DesktopMouseScrollBehavior(),
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
        themeAnimationDuration: settings.enableAnimations
            ? const Duration(milliseconds: 350)
            : Duration.zero,
        themeAnimationCurve: Curves.easeInOutCubic,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          FallbackMaterialLocalizationDelegate(),
          FallbackCupertinoLocalizationDelegate(),
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('en'), // English
          Locale('si'), // Sinhala
          Locale('ta'), // Tamil
          Locale('hi'), // Hindi (India)
          Locale('bn'), // Bengali (Bangladesh)
          Locale('dv'), // Dhivehi (Maldives)
        ],
        locale: Locale(settings.languageCode),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: !settings.enableAnimations,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const DesktopWrapper(),
      );
    }

    // ─── Mobile / Other Platforms ─────────────────────────────────────────────
    return MaterialApp(
      title: 'QuickBill POS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: (authState.value == null)
          ? ThemeMode.dark
          : (isDark ? ThemeMode.dark : ThemeMode.light),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        FallbackMaterialLocalizationDelegate(),
        FallbackCupertinoLocalizationDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('en'), // English
        Locale('si'), // Sinhala
        Locale('ta'), // Tamil
        Locale('hi'), // Hindi (India)
        Locale('bn'), // Bengali (Bangladesh)
        Locale('dv'), // Dhivehi (Maldives)
      ],
      locale: Locale(settings.languageCode),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: !settings.enableAnimations,
        ),
        child: child ?? const SizedBox.shrink(),
      ),
      home: settings.hasSelectedLanguage ? const AuthWrapper() : const LanguageSelectionScreen(),
      onUnknownRoute: (routeSettings) => MaterialPageRoute(
        builder: (_) => settings.hasSelectedLanguage ? const AuthWrapper() : const LanguageSelectionScreen(),
      ),
    );
  }
}

/// Enables mouse click-and-drag scrolling (especially horizontal scrollviews &
/// tables) across Windows/macOS/Linux Desktop so standard mouse users can scroll
/// sideways effortlessly everywhere in the app.
class DesktopMouseScrollBehavior extends MaterialScrollBehavior {
  const DesktopMouseScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}
