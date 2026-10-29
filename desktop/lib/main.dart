import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'core/app_exit.dart';
import 'core/net.dart';
import 'core/platform.dart';
import 'core/tv_keys.dart';
import 'core/tv_scale.dart';
import 'core/tv_theme.dart';
import 'core/ui.dart';
import 'screens/root.dart';
import 'services/quality.dart';
import 'services/store.dart';
import 'services/watch_progress.dart';

/// Shown in Settings; set at build time (--dart-define=APP_VERSION=1.1).
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.1');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initPlatform();
  if (!isTizen) MediaKit.ensureInitialized(); // mpv on Windows and Android
  if (isDesktop) {
    await windowManager.ensureInitialized();
    await AppExit.shared.install();
  }
  await AppStore.shared.init();
  WatchProgress.shared.load(AppStore.shared.dataDir);
  if (isTizen) {
    Net.appVersion = appVersion;
    try {
      Net.tvModel = await const MethodChannel('fzytv/diagnostics').invokeMethod<String>('model') ?? 'unknown';
    } catch (_) {}
    Net.loadState('${AppStore.shared.dataDir.path}${Platform.pathSeparator}user-agent.txt');
    Net.diagnosticFile = '${AppStore.shared.dataDir.path}${Platform.pathSeparator}network-diagnostics.txt';
  }
  QualityStore.shared.init();
  if (!isDesktop) {
    // TV and Android apps are full screen from the start; closing them is the system's job.
    runApp(const FzyApp());
    return;
  }
  const options = WindowOptions(
    size: Size(1440, 860),
    minimumSize: Size(1100, 680),
    center: true,
    title: 'FzyTV',
    backgroundColor: Colors.black,
  );
  windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
  runApp(const FzyApp());
}

final navKey = GlobalKey<NavigatorState>();

class FzyApp extends StatelessWidget {
  const FzyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      fontFamily: 'Thmanyah',
      colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark, primary: AppColors.accent),
      scaffoldBackgroundColor: AppColors.bg,
      scrollbarTheme: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.25))),
      textSelectionTheme: TextSelectionThemeData(cursorColor: AppColors.accent),
    );
    return MaterialApp(
      title: 'FzyTV',
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      theme: isTv ? tvTheme(base) : base,
      builder: (context, child) {
        final app = Directionality(textDirection: TextDirection.rtl, child: child!);
        if (isAndroidPhone) {
          // Keep clear of the camera cutout at the side of the screen in landscape.
          return ColoredBox(color: Colors.black, child: SafeArea(top: false, bottom: false, child: TvScale(child: app)));
        }
        if (!isAndroidTv) return app;
        // Back on another tab of the main screen goes to Home first; Back on Home leaves the app.
        return TvScale(child: TvBackKeys(child: app, onUnused: () {
          if (navKey.currentState?.canPop() ?? true) return false;
          if (Shell.tab.value == 0) return false;
          Shell.tab.value = 0;
          return true;
        }));
      },
      home: const RootView(),
    );
  }
}
