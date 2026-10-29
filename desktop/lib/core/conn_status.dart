import 'package:flutter/material.dart';

import 'platform.dart';

/// How the connection count on the home greeting looks.
enum ConnTone { normal, busy, denied }

/// "N اتصال من M" on the home greeting (Xtream accounts only).
class ConnStatus {
  const ConnStatus(this.text, this.tone, {this.hint});
  final String text;
  final String? hint;
  final ConnTone tone;

  Color get color => switch (tone) {
        ConnTone.normal => Colors.white,
        ConnTone.busy => Colors.amberAccent,
        ConnTone.denied => Colors.redAccent,
      };

  /// [active] and [max] come from player_api user_info; [httpError] is the status code of the last failed call.
  /// When this app is playing, its own stream is one of the [active] connections and is not "another device".
  /// Returns null when nothing should be shown (M3U, or the server does not report the fields).
  static ConnStatus? make({required bool xtream, int? active, int? max, int? httpError, bool playing = false}) {
    if (!xtream) return null;
    if (httpError == 401 || httpError == 403) return ConnStatus('الاشتراك مرفوض ($httpError)', ConnTone.denied);
    if (isTizen && httpError == 511) return ConnStatus('الشبكة مرفوضة (511)', ConnTone.denied, hint: 'سجّل دخول الشبكة أو أوقف الـVPN');
    if (active == null || max == null || max <= 0) return null;
    final others = active - (playing ? 1 : 0);
    if (others >= max) return ConnStatus('$active اتصال من $max', ConnTone.busy, hint: 'مشغول في جهاز ثاني');
    return ConnStatus('$active اتصال من $max', ConnTone.normal);
  }
}
