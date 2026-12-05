import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// True on the Samsung TV build (Tizen reports itself as Linux).
final bool isTizen = !Platform.isWindows && Platform.isLinux;

/// The Windows app (a window, mouse and keyboard).
final bool isDesktop = Platform.isWindows;

// Android TV / Google TV. Asked from the Android side in [initPlatform];
// --dart-define=FZY_ANDROID_TV=true forces it.
bool _androidTv = const bool.fromEnvironment('FZY_ANDROID_TV');

/// Any Android device: phone, tablet or TV. Look-and-feel changes that must not reach the Samsung TV
/// or Windows builds are gated on this.
bool get isAndroid => debugAndroid ?? Platform.isAndroid;

/// Tests only: pretend to be (or not be) an Android device. With [debugTv] true it is an Android TV.
@visibleForTesting
bool? debugAndroid;

/// True on Android TV / Google TV (set by [initPlatform]).
bool get isAndroidTv => isAndroid && (debugAndroid != null ? (debugTv ?? false) : _androidTv);

/// An Android phone or tablet (not a TV): touch screen, landscape, full screen.
bool get isAndroidPhone => isAndroid && !isAndroidTv;

/// A TV with a remote: no mouse, no window, full screen, a Back key.
bool get isTv => debugTv ?? (isTizen || (Platform.isAndroid && _androidTv));

/// Tests only: pretend to be (or not be) a TV.
@visibleForTesting
bool? debugTv;

/// Call once in main() before the first frame.
Future<void> initPlatform() async {
  // The remote needs the focus ring from the start.
  if (isTizen) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  if (!Platform.isAndroid) return;
  // Test builds: --dart-define=FZY_ANDROID_PHONE=true forces phone mode (e.g. on a TV emulator image).
  if (!_androidTv && !const bool.fromEnvironment('FZY_ANDROID_PHONE')) {
    try {
      _androidTv = await const MethodChannel('fzytv/platform').invokeMethod<bool>('isTv') ?? false;
    } catch (_) {}
  }
  // Android starts in touch mode, which hides the focus ring the remote needs.
  if (_androidTv) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  if (!_androidTv) {
    // Phone: landscape only, full screen (a swipe from the edge shows the system bars for a moment).
    await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
}

/// Esc closes a screen on Windows; the TV remote's Back key arrives as browserBack (Samsung) or goBack (Android).
Map<ShortcutActivator, VoidCallback> backBindings(VoidCallback onBack) => {
      const SingleActivator(LogicalKeyboardKey.escape): onBack,
      if (isTv) const SingleActivator(LogicalKeyboardKey.browserBack): onBack,
      if (isTv) const SingleActivator(LogicalKeyboardKey.goBack): onBack,
    };

/// True for the keys that mean "go back" on this platform.
bool isBackKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.escape || (isTv && (k == LogicalKeyboardKey.browserBack || k == LogicalKeyboardKey.goBack));
