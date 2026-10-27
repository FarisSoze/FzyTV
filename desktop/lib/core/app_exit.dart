import 'dart:async';
import 'dart:io';

import 'package:window_manager/window_manager.dart';

import '../player/controller.dart';
import '../services/store.dart';
import '../services/watch_progress.dart';
import 'net.dart';

/// Closing the window ends the app for sure: every player and HTTP connection is shut first, so the
/// IPTV server sees the connection drop at once, then the process exits even if a step hangs.
class AppExit with WindowListener {
  AppExit({
    this.timeout = const Duration(milliseconds: 1500),
    Future<void> Function()? cleanup,
    Future<void> Function()? hideWindow,
    Future<void> Function()? destroyWindow,
    void Function(int code)? exitProcess,
  })  : _cleanup = cleanup ?? closeConnections,
        _hide = hideWindow ?? windowManager.hide,
        _destroy = destroyWindow ?? windowManager.destroy,
        _exit = exitProcess ?? exit;

  static final shared = AppExit();

  final Duration timeout;
  final Future<void> Function() _cleanup;
  final Future<void> Function() _hide;
  final Future<void> Function() _destroy;
  final void Function(int code) _exit;
  bool _closing = false;

  /// Takes over the window close button (and Alt+F4).
  Future<void> install() async {
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
  }

  @override
  void onWindowClose() => quit();

  /// Stops the players and network, then exits. Never takes much longer than [timeout].
  Future<void> quit() async {
    if (_closing) return;
    _closing = true;
    final deadline = Stopwatch()..start();
    Duration left() {
      final l = timeout - deadline.elapsed;
      return l.isNegative ? Duration.zero : l;
    }

    await _guard(_hide, const Duration(milliseconds: 300));
    await _guard(_cleanup, left());
    await _guard(_destroy, left() + const Duration(milliseconds: 200));
    _exit(0);
  }

  static Future<void> _guard(Future<void> Function() step, Duration limit) async {
    try {
      await step().timeout(limit);
    } catch (_) {}
  }

  /// Every HTTP socket in this isolate and every mpv player (they hold the live stream). Downloads in
  /// background isolates end with the process. Waiting saves are written.
  static Future<void> closeConnections() async {
    Net.closeForExit();
    final players = PlayerController.closeAll();
    AppStore.shared.flushPending();
    WatchProgress.shared.flushPending();
    await players;
  }
}
