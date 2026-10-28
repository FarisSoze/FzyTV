/// Where a series' intro starts and ends, in seconds from the start of an episode.
/// Saved per series as settings "introMarks": {"<seriesId>": {"start": s, "end": s}} (same on every platform).
class IntroMark {
  const IntroMark(this.start, this.end);
  final double start, end;

  bool get valid => start >= 0 && end > start;

  Map<String, dynamic> toJson() => {'start': start, 'end': end};

  static IntroMark? fromJson(Object? j) {
    if (j is! Map) return null;
    final s = j['start'], e = j['end'];
    if (s is! num || e is! num) return null;
    final m = IntroMark(s.toDouble(), e.toDouble());
    return m.valid ? m : null;
  }

  static Map<String, IntroMark> mapFromJson(Object? j) {
    if (j is! Map) return {};
    return {
      for (final e in j.entries)
        if (IntroMark.fromJson(e.value) case final m?) '${e.key}': m
    };
  }

  static Map<String, dynamic> mapToJson(Map<String, IntroMark> m) => {for (final e in m.entries) e.key: e.value.toJson()};
}
