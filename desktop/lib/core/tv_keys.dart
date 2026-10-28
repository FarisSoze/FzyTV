import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// TV remote: OK pressed briefly = [onTap]; OK held = [onHold] (the mouse's right click / long press,
/// e.g. favourite a channel). The Menu key also means [onHold].
/// Wraps a focusable child that has no OK shortcut of its own, so the key events reach here.
class TvHoldKeys extends StatefulWidget {
  const TvHoldKeys({super.key, required this.child, required this.onHold, this.onTap});
  final Widget child;
  final VoidCallback onHold;
  final VoidCallback? onTap;

  @override
  State<TvHoldKeys> createState() => _TvHoldKeysState();
}

class _TvHoldKeysState extends State<TvHoldKeys> {
  static const _holdTime = Duration(milliseconds: 500);
  Timer? _timer;
  bool _down = false, _held = false;

  static bool _isOk(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.contextMenu) {
      if (e is KeyDownEvent) widget.onHold();
      return KeyEventResult.handled;
    }
    if (!_isOk(k)) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _down = true;
      _held = false;
      _timer?.cancel();
      _timer = Timer(_holdTime, () {
        if (!_down) return;
        _held = true;
        widget.onHold();
      });
    } else if (e is KeyRepeatEvent) {
      // Android repeats a held key (about half a second in): that is a long press too.
      if (_down && !_held) {
        _timer?.cancel();
        _held = true;
        widget.onHold();
      }
    } else if (e is KeyUpEvent) {
      _timer?.cancel();
      if (_down && !_held) widget.onTap?.call();
      _down = false;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _onKey, child: widget.child);
}

/// Android TV: when a screen uses the remote's Back press (hides the player buttons, closes a panel),
/// Android must not also get the release of that key, or it does its own Back and closes the screen.
/// An unused Back press still goes to Android (closes the page, or leaves the app on the first one).
class TvBackKeys extends StatefulWidget {
  const TvBackKeys({super.key, required this.child, this.onUnused});
  final Widget child;

  /// Gets an unused Back press first; true = it used it (e.g. went back to the first tab).
  final bool Function()? onUnused;

  @override
  State<TvBackKeys> createState() => _TvBackKeysState();
}

class _TvBackKeysState extends State<TvBackKeys> {
  bool _unusedDown = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e.logicalKey != LogicalKeyboardKey.goBack) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      // Reaching the root means no screen used it.
      _unusedDown = !(widget.onUnused?.call() ?? false);
      return _unusedDown ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    if (e is KeyUpEvent) {
      final pass = _unusedDown;
      _unusedDown = false;
      return pass ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _onKey, child: widget.child);
}
