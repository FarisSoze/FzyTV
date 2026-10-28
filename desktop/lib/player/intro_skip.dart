import 'package:media_kit/media_kit.dart';

import '../services/intro_marks.dart';
import '../services/store.dart';
import 'controller.dart';
import 'mpv_controller.dart';

/// "Skip intro" for series episodes. Where the intro is comes from, in this order:
/// 1. a chapter in the file named like an intro (mpv only; AVPlay has no chapter list),
/// 2. the series' saved mark (settings introMarks),
/// 3. learning: one forward seek of 30-180 s in the first 5 minutes saves start/end for the series.
/// The button shows while the playhead is in the intro and hides 3 s after the intro ends.
class IntroSkip {
  IntroSkip({required this.seriesId, required bool fromStart, Map<String, IntroMark>? marks})
      : _marks = marks ?? AppStore.shared.settings.introMarks {
    mark = _marks[seriesId];
    // A resumed episode starts with a jump to the resume point: don't learn from it.
    _learning = mark == null && fromStart;
  }

  final String seriesId;
  final Map<String, IntroMark> _marks;

  /// Called after a mark is learned (save the settings).
  void Function()? onLearned;

  IntroMark? mark;
  bool _learning = false, _dismissed = false, _fromChapters = false;

  /// The button is on screen.
  bool visible = false;

  static const learnWindow = 300.0, minSkip = 30.0, maxSkip = 180.0, linger = 3.0;
  // A position change this much off the clock is a seek; seeks this close together are one seek
  // (ten presses of the 10 s key count as one 100 s skip).
  static const _jump = 4.0, _burstGap = 2.0;

  double? _lastT, _lastWall;
  double? _burstFrom, _burstTo, _burstAt;

  /// Chapters found in the file win over a saved or learned mark.
  void setChapters(List<(double, String)> chapters) {
    final m = introFromChapters(chapters);
    if (m == null) return;
    mark = m;
    _fromChapters = true;
    _learning = false;
  }

  bool get fromChapters => _fromChapters;

  /// Feed the playhead [t] (s) and a wall clock [wall] (s), a few times a second. Returns true when
  /// [visible] changed.
  bool tick(double t, double wall, {required bool playing}) {
    final lt = _lastT, lw = _lastWall;
    _lastT = t;
    _lastWall = wall;
    if (lt != null && lw != null && _learning) {
      final drift = (t - lt) - (playing ? wall - lw : 0);
      if (drift.abs() > _jump) {
        if (_burstFrom == null) {
          // only forward seeks start a skip
          if (drift > 0) _burstFrom = lt;
        }
        if (_burstFrom != null) {
          _burstTo = t;
          _burstAt = wall;
        }
      }
      final at = _burstAt;
      if (_burstFrom != null && at != null && wall - at > _burstGap) _endBurst();
    }
    final m = mark;
    final show = m != null && !_dismissed && t >= m.start - 0.5 && t < m.end + linger;
    if (show == visible) return false;
    visible = show;
    return true;
  }

  void _endBurst() {
    final from = _burstFrom!, to = _burstTo!;
    _burstFrom = _burstTo = _burstAt = null;
    final d = to - from;
    if (from > learnWindow || d < minSkip || d > maxSkip) return;
    _learning = false; // once per episode
    final m = IntroMark(from, to);
    _marks[seriesId] = m;
    mark = m;
    _dismissed = true; // the viewer already skipped this one
    onLearned?.call();
  }

  /// The button was pressed: where to seek, or null when the intro is already over.
  double? skip(double t) {
    final m = mark;
    _dismissed = true;
    visible = false;
    if (m == null || t >= m.end) return null;
    return m.end;
  }

  static final _introTitle = RegExp(r'\b(intro|opening|op|title sequence|g[ée]n[ée]rique)\b|مقدم|شارة|الشاره', caseSensitive: false);

  static bool looksLikeIntro(String title) => _introTitle.hasMatch(title);

  /// The first intro-named chapter, ending where the next chapter starts. [chapters] = (start s, title).
  static IntroMark? introFromChapters(List<(double, String)> chapters) {
    final c = [...chapters]..sort((a, b) => a.$1.compareTo(b.$1));
    for (var i = 0; i + 1 < c.length; i++) {
      if (!looksLikeIntro(c[i].$2)) continue;
      final m = IntroMark(c[i].$1, c[i + 1].$1);
      if (m.valid && m.end - m.start <= 600) return m;
    }
    return null;
  }
}

/// The chapters of the open file as (start s, title). Only mpv exposes them; empty elsewhere.
Future<List<(double, String)>> readChapters(PlayerController pc) async {
  if (pc is! MpvController) return const [];
  final n = pc.player.platform;
  if (n is! NativePlayer) return const [];
  try {
    final count = int.tryParse(await n.getProperty('chapter-list/count')) ?? 0;
    final out = <(double, String)>[];
    for (var i = 0; i < count && i < 100; i++) {
      final t = double.tryParse(await n.getProperty('chapter-list/$i/time'));
      if (t == null) continue;
      out.add((t, await n.getProperty('chapter-list/$i/title')));
    }
    return out;
  } catch (_) {
    return const [];
  }
}
