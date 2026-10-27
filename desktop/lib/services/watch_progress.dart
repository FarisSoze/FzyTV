import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/models.dart';

/// Watched to the end: over 92% played, or under 3 minutes left.
bool isFinished(double position, double duration) {
  if (duration <= 0 || position <= 0) return false;
  return position >= duration * 0.92 || duration - position < 180;
}

/// Played fraction 0..1 for a poster bar (0 when the length is unknown).
double progressFraction(double position, double duration) {
  if (duration <= 0 || position <= 0) return 0;
  return (position / duration).clamp(0.0, 1.0);
}

/// The episode after [current] in season/number order, or null at the end of the series.
Episode? nextEpisode(List<Episode> all, Episode current) {
  final sorted = [...all]..sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.number.compareTo(b.number));
  final i = sorted.indexWhere((e) => e.id == current.id);
  if (i < 0 || i + 1 >= sorted.length) return null;
  return sorted[i + 1];
}

/// Played position and length of one movie or episode.
class WatchPoint {
  const WatchPoint(this.position, this.duration, this.at);
  final double position;
  final double duration;
  final int at; // ms since epoch

  double get fraction => progressFraction(position, duration);
  Map<String, dynamic> toJson() => {'p': position, 'd': duration, 't': at};
  static WatchPoint fromJson(Map j) => WatchPoint((j['p'] as num? ?? 0).toDouble(), (j['d'] as num? ?? 0).toDouble(), (j['t'] as num? ?? 0).toInt());
}

/// One card in a Continue row: a movie, or a series with the episode to play next.
class ContinueEntry {
  ContinueEntry({
    required this.kind,
    required this.id,
    required this.name,
    this.poster,
    this.url = '',
    required this.position,
    required this.duration,
    required this.at,
    this.episode,
  });
  final String kind; // "movie" | "series"
  final String id; // movie id or series id
  final String name;
  final String? poster;
  final String url; // movie stream url
  final double position;
  final double duration;
  final int at;
  final Episode? episode; // series only

  double get fraction => progressFraction(position, duration);

  Map<String, dynamic> toJson() => {
        'k': kind, 'id': id, 'n': name, 'p': poster, 'url': url, 'pos': position, 'dur': duration, 't': at,
        if (episode != null) 'ep': episode!.toJson(),
      };

  static ContinueEntry? fromJson(Map j) {
    try {
      return ContinueEntry(
        kind: j['k'] as String, id: j['id'] as String, name: j['n'] as String? ?? '', poster: j['p'] as String?,
        url: j['url'] as String? ?? '', position: (j['pos'] as num? ?? 0).toDouble(), duration: (j['dur'] as num? ?? 0).toDouble(),
        at: (j['t'] as num? ?? 0).toInt(), episode: j['ep'] is Map ? Episode.fromJson((j['ep'] as Map).cast<String, dynamic>()) : null,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Lengths, last-watched times and the Continue rows. Saved as watch_progress.json in the app data folder,
/// so erasing that folder erases this too. Keys start with the account id.
class WatchProgress extends ChangeNotifier {
  WatchProgress();
  static final WatchProgress shared = WatchProgress();

  final Map<String, WatchPoint> points = {}; // "<acc>|movie-<id>" / "<acc>|ep-<id>"
  final Map<String, ContinueEntry> entries = {}; // "<acc>|movie-<id>" / "<acc>|series-<id>"
  File? _file;
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  void load(Directory dataDir) {
    _file = File('${dataDir.path}${Platform.pathSeparator}watch_progress.json');
    try {
      if (_file!.existsSync()) applyJson(jsonDecode(_file!.readAsStringSync()) as Map);
    } catch (_) {}
  }

  void applyJson(Map j) {
    points.clear();
    entries.clear();
    final p = j['points'], e = j['entries'];
    if (p is Map) {
      for (final x in p.entries) {
        if (x.value is Map) points['${x.key}'] = WatchPoint.fromJson(x.value as Map);
      }
    }
    if (e is Map) {
      for (final x in e.entries) {
        final c = x.value is Map ? ContinueEntry.fromJson(x.value as Map) : null;
        if (c != null) entries['${x.key}'] = c;
      }
    }
  }

  /// Restore a backup and write it to the separate progress file.
  void replaceJson(Map j) {
    _saveGeneration++;
    _pending = false;
    applyJson(j);
    notifyListeners();
    _saveSoon();
  }

  Map<String, dynamic> toJson() => {
        'points': points.map((k, v) => MapEntry(k, v.toJson())),
        'entries': entries.map((k, v) => MapEntry(k, v.toJson())),
      };

  /// Forget everything (Erase all data).
  void clear() {
    _saveGeneration++;
    _pending = false;
    points.clear();
    entries.clear();
    try {
      _file?.deleteSync();
    } catch (_) {}
    notifyListeners();
  }

  WatchPoint? point(String account, String key) => points['$account|$key'];
  double fraction(String account, String key) => point(account, key)?.fraction ?? 0;

  /// Newest first.
  List<ContinueEntry> row(String account, String kind) {
    final p = '$account|$kind-';
    final list = [for (final e in entries.entries) if (e.key.startsWith(p)) e.value];
    list.sort((a, b) => b.at.compareTo(a.at));
    return list;
  }

  void remove(String account, String kind, String id) {
    if (entries.remove('$account|$kind-$id') != null) _changed();
  }

  void recordMovie(String account, Movie m, double position, double duration) {
    if (duration <= 0 || position <= 0) return;
    final t = now();
    points['$account|movie-${m.id}'] = WatchPoint(position, duration, t);
    final key = '$account|movie-${m.id}';
    if (isFinished(position, duration)) {
      entries.remove(key);
    } else if (position > 30) {
      entries[key] = ContinueEntry(kind: 'movie', id: m.id, name: m.name, poster: m.poster, url: m.url, position: position, duration: duration, at: t);
    }
    _changed();
  }

  /// [all] is every episode of the series known to the player (used to find the next one).
  void recordEpisode(String account, Series s, Episode e, List<Episode> all, double position, double duration) {
    if (duration <= 0 || position <= 0) return;
    final t = now();
    points['$account|ep-${e.id}'] = WatchPoint(position, duration, t);
    final key = '$account|series-${s.id}';
    if (isFinished(position, duration)) {
      final next = nextEpisode(all, e);
      if (next == null) {
        entries.remove(key);
      } else {
        final np = points['$account|ep-${next.id}'];
        final resumeNext = np != null && !isFinished(np.position, np.duration) ? np : null;
        entries[key] = ContinueEntry(kind: 'series', id: s.id, name: s.name, poster: s.poster,
            position: resumeNext?.position ?? 0, duration: resumeNext?.duration ?? 0, at: t, episode: next);
      }
    } else if (position > 30) {
      entries[key] = ContinueEntry(kind: 'series', id: s.id, name: s.name, poster: s.poster, position: position, duration: duration, at: t, episode: e);
    }
    _changed();
  }

  void _changed() {
    _trim();
    notifyListeners();
    _saveSoon();
  }

  void _trim() {
    if (points.length > 600) {
      final keep = points.entries.toList()..sort((a, b) => b.value.at.compareTo(a.value.at));
      points
        ..clear()
        ..addEntries(keep.take(450));
    }
    if (entries.length > 120) {
      final keep = entries.entries.toList()..sort((a, b) => b.value.at.compareTo(a.value.at));
      entries
        ..clear()
        ..addEntries(keep.take(100));
    }
  }

  bool _pending = false;
  int _saveGeneration = 0;
  void _saveSoon() {
    final f = _file;
    if (f == null || _pending) return;
    _pending = true;
    final generation = _saveGeneration;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (generation != _saveGeneration) return;
      _pending = false;
      try {
        final tmp = File('${f.path}.tmp');
        tmp.writeAsStringSync(jsonEncode(toJson()));
        tmp.renameSync(f.path);
      } catch (_) {}
    });
  }

  /// Writes a save that is still waiting, so quitting the app keeps it.
  void flushPending() {
    final f = _file;
    if (f == null || !_pending) return;
    _pending = false;
    try {
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(toJson()));
      tmp.renameSync(f.path);
    } catch (_) {}
  }
}
