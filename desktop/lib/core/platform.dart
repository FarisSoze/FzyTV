import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// True on the Samsung TV build (Tizen reports itself as Linux). Windows is the only other target.
final bool isTv = !Platform.isWindows && Platform.isLinux;

/// Esc closes a screen on Windows; the TV remote's Back key arrives as browserBack.
Map<ShortcutActivator, VoidCallback> backBindings(VoidCallback onBack) => {
      const SingleActivator(LogicalKeyboardKey.escape): onBack,
      if (isTv) const SingleActivator(LogicalKeyboardKey.browserBack): onBack,
    };

/// True for the keys that mean "go back" on this platform.
bool isBackKey(LogicalKeyboardKey k) => k == LogicalKeyboardKey.escape || (isTv && k == LogicalKeyboardKey.browserBack);
