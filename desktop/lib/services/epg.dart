import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:xml/xml_events.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../core/platform.dart';
import 'fold.dart';
import 'store.dart';
import 'xtream.dart';

/// Program guide: "now / next" for each channel, and the full guide used to find a match's channels.
/// - Full guide (XMLTV): Xtream `xmltv.php` or the M3U guide. Saved to a file in the app's data folder,
///   downloaded again once a day (or on "refresh lists"), parsed from the file as a stream in a background
///   isolate. Keeps programmes from 3 hours ago to 36 hours ahead for channels in the playlist.
/// - Xtream short EPG: asked per channel, cached 15 minutes. Used only for channels the full guide lacks.
class EpgService extends ChangeNotifier {
  EpgService._();
  static final EpgService shared = EpgService._();

  /// How long a downloaded guide file is used before it is downloaded again.
  static const guideLife = Duration(hours: 24);

  Account? _account;
  final Map<int, ({DateTime at, List<EpgItem> items})> _xtream = {};
  final Set<int> _inflight = {};
  String? _guideFor;

  /// Full guide by XMLTV channel id, and its word index (folded title / sub-title word -> channel ids).
  GuideData guide = GuideData.empty;

  /// Bumps every time [guide] is replaced.
  int guideGen = 0;

  /// The guide being loaded, if any.
  Future<void>? guideLoading;
  final Set<Future<void>> _guideJobs = {};
  int _resetGeneration = 0;

  /// Folder for guide files. Tests set it; the app uses its data folder.
  String? guideDir;

  void prepare(Catalog catalog, Account account, {bool force = false}) {
    if (_account?.id != account.id) {
      _xtream.clear();
      guide = GuideData.empty;
      guideGen++;
      _guideFor = null;
    }
    _account = account;
    final url = guideUrl(catalog, account);
    if (url.isEmpty) return;
    final key = '${account.id}|$url';
    if (!force && _guideFor == key) return;
    _guideFor = key;
    final wanted = catalog.live.map((c) => c.epgId).whereType<String>().toSet();
    final job = _loadGuide(account, url, wanted, force);
    guideLoading = job;
    _guideJobs.add(job);
    job.whenComplete(() => _guideJobs.remove(job));
  }

  /// Where the full guide comes from: the account's own guide link, else the playlist's
  /// (M3U `url-tvg`, Xtream `xmltv.php`).
  static String guideUrl(Catalog catalog, Account account) {
    if (account.epgUrl.isNotEmpty) return account.epgUrl;
    if (catalog.epgUrl.isNotEmpty) return catalog.epgUrl;
    if (account.kind == AccountKind.xtream) return XtreamClient(account).xmltvUrl;
    return '';
  }

  String _dir() {
    final d = guideDir ?? '${AppStore.shared.dataDir.path}${Platform.pathSeparator}guides';
    final dir = Directory(d);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return d;
  }

  Future<void> _loadGuide(Account account, String url, Set<String> wanted, bool force) async {
    if (wanted.isEmpty) return;
    final generation = _resetGeneration;
    try {
      final path = '${_dir()}${Platform.pathSeparator}${account.id}.xml';
      final resetMarker = '${AppStore.shared.dataDir.path}${Platform.pathSeparator}.resetting';
      final maxAge = force ? Duration.zero : guideLife;
      final fallbackUa = Net.useFallback;
      final diagnosticFile = Net.diagnosticFile;
      final result = await Isolate.run(() {
        Net.cancelMarkerPath = resetMarker;
        if (isTizen) {
          Net.useFallback = fallbackUa;
          Net.diagnosticFile = diagnosticFile;
        }
        return loadGuideFile(url, path, wanted, maxAge: maxAge);
      });
      if (_account?.id != account.id || generation != _resetGeneration) return;
      if (result.items.isEmpty && guide.items.isNotEmpty) return; // keep what we have
      guide = result;
      guideGen++;
      notifyListeners();
    } catch (_) {}
  }

  /// Prevent new guide work and wait for file-writing isolates before data deletion.
  Future<void> stopAndClear() async {
    _resetGeneration++;
    _account = null;
    _guideFor = null;
    _queue.clear();
    _running = 0;
    await Future.wait(_guideJobs.toList().map((job) => job.catchError((_) {})));
    _xtream.clear();
    _inflight.clear();
    guide = GuideData.empty;
    guideGen++;
    guideLoading = null;
    notifyListeners();
  }

  /// Current and upcoming programmes (empty until loaded).
  List<EpgItem> items(Channel ch) {
    final now = DateTime.now();
    final sid = ch.streamId;
    if (sid != null) {
      final c = _xtream[sid];
      if (c != null) return c.items.where((e) => e.end.isAfter(now)).toList();
    }
    final e = ch.epgId;
    if (e != null) {
      final list = guide.items[e];
      if (list != null) return list.where((x) => x.end.isAfter(now)).toList();
    }
    return const [];
  }

  EpgItem? now(Channel ch) {
    final n = DateTime.now();
    for (final i in items(ch)) {
      if (!i.start.isAfter(n)) return i;
    }
    return null;
  }

  /// The full guide has programmes for this channel.
  bool inGuide(Channel ch) => ch.epgId != null && guide.items.containsKey(ch.epgId);

  final List<Channel> _queue = [];
  int _running = 0;
  bool _bumpPending = false;

  /// Fetch the guide for a channel if needed (Xtream, not in the full guide). Queued, 4 at a time, newest first.
  void request(Channel ch) {
    final sid = ch.streamId, acc = _account;
    if (sid == null || acc == null || acc.kind != AccountKind.xtream || inGuide(ch)) return;
    final c = _xtream[sid];
    if (c != null && DateTime.now().difference(c.at).inSeconds < 900) return;
    if (_inflight.contains(sid)) return;
    _queue.removeWhere((x) => x.streamId == sid);
    _queue.add(ch);
    if (_queue.length > 40) _queue.removeRange(0, _queue.length - 40);
    _pump();
  }

  void _pump() {
    final acc = _account;
    if (acc == null) return;
    while (_running < 4 && _queue.isNotEmpty) {
      final ch = _queue.removeLast();
      final sid = ch.streamId!;
      if (_inflight.contains(sid)) continue;
      _inflight.add(sid);
      _running++;
      final generation = _resetGeneration;
      XtreamClient(acc, liveFormat: AppStore.shared.settings.liveFormat).shortEpg(sid).then((items) {
        if (generation != _resetGeneration) return;
        _inflight.remove(sid);
        _running--;
        if (_account?.id != acc.id) return;
        _xtream[sid] = (at: DateTime.now(), items: items);
        _bump();
        _pump();
      }).catchError((_) {
        if (generation != _resetGeneration) return;
        _inflight.remove(sid);
        _running--;
      });
    }
  }

  /// Many arrivals -> one redraw.
  void _bump() {
    if (_bumpPending) return;
    _bumpPending = true;
    Timer(const Duration(milliseconds: 300), () {
      _bumpPending = false;
      notifyListeners();
    });
  }

  /// Guide for one channel, asking the server if needed (used to find which channels show a match).
  Future<List<EpgItem>> fetch(Channel ch) async {
    final sid = ch.streamId, acc = _account;
    if (sid != null) {
      final c = _xtream[sid];
      if (c != null && DateTime.now().difference(c.at).inSeconds < 900) return c.items;
    }
    if (sid == null || acc == null || acc.kind != AccountKind.xtream) return items(ch);
    final list = await XtreamClient(acc, liveFormat: AppStore.shared.settings.liveFormat).shortEpg(sid);
    if (_account?.id != acc.id) return [];
    _xtream[sid] = (at: DateTime.now(), items: list);
    _bump();
    return list;
  }
}

/// The parsed full guide.
class GuideData {
  const GuideData(this.items, this.words, {this.downloadMs = 0, this.parseMs = 0, this.fileBytes = 0, this.fromCache = false});
  static const empty = GuideData({}, {});

  /// XMLTV channel id -> programmes, sorted by start.
  final Map<String, List<EpgItem>> items;

  /// Folded word of a title or sub-title -> XMLTV channel ids having it (each id once).
  final Map<String, List<String>> words;

  final int downloadMs, parseMs, fileBytes;

  /// The file was recent enough; nothing was downloaded.
  final bool fromCache;
}

/// Runs in a background isolate: download [url] to [path] unless the file is newer than [maxAge],
/// then parse it. A failed download falls back to the old file.
Future<GuideData> loadGuideFile(String url, String path, Set<String> wanted, {Duration maxAge = EpgService.guideLife, DateTime? now}) async {
  final f = File(path);
  final sw = Stopwatch()..start();
  var fromCache = true;
  if (!f.existsSync() || DateTime.now().difference(f.lastModifiedSync()) >= maxAge) {
    try {
      await Net.download(url, f);
      fromCache = false;
    } catch (_) {
      if (!f.existsSync()) return GuideData.empty;
    }
  }
  final dl = sw.elapsedMilliseconds;
  sw.reset();
  final items = await parseXmltvFile(path, wanted, now: now);
  final words = indexGuide(items);
  return GuideData(items, words, downloadMs: dl, parseMs: sw.elapsedMilliseconds, fileBytes: f.lengthSync(), fromCache: fromCache);
}

/// Streams an XMLTV file (plain or gzip) without reading it whole. Keeps programmes for [wanted] channels
/// that end after now − 3 h and start before now + 36 h: title, sub-title and the first 300 description characters.
Future<Map<String, List<EpgItem>>> parseXmltvFile(String path, Set<String> wanted, {DateTime? now}) async {
  final out = <String, List<EpgItem>>{};
  final t = now ?? DateTime.now();
  final from = t.subtract(const Duration(hours: 3)), to = t.add(const Duration(hours: 36));
  final head = await File(path).openRead(0, 2).fold<List<int>>([], (a, b) => a..addAll(b));
  Stream<List<int>> bytes = File(path).openRead();
  if (head.length == 2 && head[0] == 0x1f && head[1] == 0x8b) bytes = bytes.transform(gzip.decoder);

  String? ch;
  DateTime? st, en;
  String field = '';
  final title = StringBuffer(), sub = StringBuffer(), desc = StringBuffer();
  final ids = <String, String>{}; // one String object per channel id

  await for (final events in bytes.transform(const Utf8Decoder(allowMalformed: true)).toXmlEvents()) {
    for (final e in events) {
      if (e is XmlStartElementEvent) {
        if (e.name == 'programme') {
          String? a(String n) {
            for (final x in e.attributes) {
              if (x.name == n) return x.value;
            }
            return null;
          }

          final c = a('channel');
          final s = xmlDate(a('start')), z = xmlDate(a('stop'));
          if (c != null && wanted.contains(c) && s != null && z != null && z.isAfter(from) && s.isBefore(to)) {
            ch = ids.putIfAbsent(c, () => c);
            st = s;
            en = z;
            title.clear();
            sub.clear();
            desc.clear();
          } else {
            ch = null;
          }
          if (e.isSelfClosing) ch = null;
        } else if (ch != null && (e.name == 'title' || e.name == 'sub-title' || e.name == 'desc')) {
          field = e.name;
        }
      } else if (e is XmlTextEvent || e is XmlCDATAEvent) {
        if (ch == null || field.isEmpty) continue;
        final v = e is XmlTextEvent ? e.value : (e as XmlCDATAEvent).value;
        if (field == 'title') title.write(v);
        if (field == 'sub-title') sub.write(v);
        if (field == 'desc' && desc.length < 300) desc.write(v);
      } else if (e is XmlEndElementEvent) {
        if (e.name == 'title' || e.name == 'sub-title' || e.name == 'desc') {
          field = '';
        } else if (e.name == 'programme' && ch != null) {
          var d = desc.toString().trim();
          if (d.length > 300) d = d.substring(0, 300);
          (out[ch] ??= []).add(EpgItem(title: title.toString().trim(), sub: sub.toString().trim(), start: st!, end: en!, desc: d));
          ch = null;
        }
      }
    }
  }
  for (final l in out.values) {
    l.sort((a, b) => a.start.compareTo(b.start));
  }
  return out;
}

/// Word index of the guide: folded words of every title and sub-title -> channel ids.
/// Descriptions are not indexed (they would make the index several times bigger); they are still
/// read when a channel found another way is scored.
Map<String, List<String>> indexGuide(Map<String, List<EpgItem>> items) {
  final words = <String, List<String>>{};
  items.forEach((id, progs) {
    for (final p in progs) {
      for (final w in foldedWords(fold('${p.title} ${p.sub}'))) {
        final l = words[w] ??= [];
        if (l.isEmpty || !identical(l.last, id)) l.add(id);
      }
    }
  });
  return words;
}

/// "20261027183000 +0300"
DateTime? xmlDate(String? s) {
  if (s == null) return null;
  final t = s.trim();
  if (t.length < 14) return null;
  final y = int.tryParse(t.substring(0, 4)), mo = int.tryParse(t.substring(4, 6)), d = int.tryParse(t.substring(6, 8));
  final h = int.tryParse(t.substring(8, 10)), mi = int.tryParse(t.substring(10, 12)), se = int.tryParse(t.substring(12, 14));
  if (y == null || mo == null || d == null || h == null || mi == null || se == null) return null;
  var dt = DateTime.utc(y, mo, d, h, mi, se);
  final z = t.substring(14).trim();
  if (z.length >= 5 && (z[0] == '+' || z[0] == '-')) {
    final zh = int.tryParse(z.substring(1, 3)) ?? 0, zm = int.tryParse(z.substring(3, 5)) ?? 0;
    final off = Duration(hours: zh, minutes: zm);
    dt = z[0] == '+' ? dt.subtract(off) : dt.add(off);
  }
  return dt.toLocal();
}
