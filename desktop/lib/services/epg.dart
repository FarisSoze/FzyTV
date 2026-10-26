import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:xml/xml_events.dart';

import '../core/models.dart';
import '../core/net.dart';
import 'store.dart';
import 'xtream.dart';

/// Program guide: "now / next" for each channel.
/// - Xtream: asks the server per channel (short EPG), cached for 15 minutes.
/// - M3U: reads the XMLTV guide (plain or .gz) once, keeping only the next 12 hours.
class EpgService extends ChangeNotifier {
  EpgService._();
  static final EpgService shared = EpgService._();

  Account? _account;
  final Map<int, ({DateTime at, List<EpgItem> items})> _xtream = {};
  Map<String, List<EpgItem>> _xmltv = {};
  final Set<int> _inflight = {};
  String? _xmltvLoadedFor;

  void prepare(Catalog catalog, Account account) {
    if (_account?.id != account.id) {
      _xtream.clear();
      _xmltv = {};
      _xmltvLoadedFor = null;
    }
    _account = account;
    if (account.kind == AccountKind.m3u && catalog.epgUrl.isNotEmpty && _xmltvLoadedFor != catalog.epgUrl) {
      _xmltvLoadedFor = catalog.epgUrl;
      _loadXmltv(catalog.epgUrl, catalog.live.map((c) => c.epgId).whereType<String>().toSet());
    }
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
      final list = _xmltv[e];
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

  final List<Channel> _queue = [];
  int _running = 0;
  bool _bumpPending = false;

  /// Fetch the guide for a channel if needed (Xtream). Queued, 4 at a time, newest first.
  void request(Channel ch) {
    final sid = ch.streamId, acc = _account;
    if (sid == null || acc == null || acc.kind != AccountKind.xtream) return;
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
      XtreamClient(acc, liveFormat: AppStore.shared.settings.liveFormat).shortEpg(sid).then((items) {
        _inflight.remove(sid);
        _running--;
        _xtream[sid] = (at: DateTime.now(), items: items);
        _bump();
        _pump();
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

  /// Guide for one channel, loading it if needed (used to find which channels show a match).
  Future<List<EpgItem>> fetch(Channel ch) async {
    final sid = ch.streamId, acc = _account;
    if (sid != null) {
      final c = _xtream[sid];
      if (c != null && DateTime.now().difference(c.at).inSeconds < 900) return c.items;
    }
    if (sid == null || acc == null || acc.kind != AccountKind.xtream) return items(ch);
    final list = await XtreamClient(acc, liveFormat: AppStore.shared.settings.liveFormat).shortEpg(sid);
    _xtream[sid] = (at: DateTime.now(), items: list);
    _bump();
    return list;
  }

  Future<void> _loadXmltv(String url, Set<String> wanted) async {
    if (wanted.isEmpty) return;
    try {
      final result = await Isolate.run(() async {
        var data = await Net.bytes(url);
        if (data.length > 2 && data[0] == 0x1f && data[1] == 0x8b) data = Uint8List.fromList(gzip.decode(data));
        return _parseXmltv(utf8.decode(data, allowMalformed: true), wanted);
      });
      _xmltv = result;
      notifyListeners();
    } catch (_) {}
  }
}

/// Streams the XMLTV text, keeping programmes for known channels from -3h to +12h.
Map<String, List<EpgItem>> _parseXmltv(String text, Set<String> wanted) {
  final out = <String, List<EpgItem>>{};
  final from = DateTime.now().subtract(const Duration(hours: 3));
  final to = DateTime.now().add(const Duration(hours: 12));
  String? ch;
  DateTime? st, en;
  String field = '';
  final title = StringBuffer(), desc = StringBuffer();

  for (final e in parseEvents(text)) {
    if (e is XmlStartElementEvent) {
      if (e.name == 'programme') {
        String? a(String n) {
          for (final x in e.attributes) {
            if (x.name == n) return x.value;
          }
          return null;
        }

        final c = a('channel');
        final s = _xmlDate(a('start')), t = _xmlDate(a('stop'));
        if (c != null && wanted.contains(c) && s != null && t != null && t.isAfter(from) && s.isBefore(to)) {
          ch = c;
          st = s;
          en = t;
          title.clear();
          desc.clear();
        } else {
          ch = null;
        }
        if (e.isSelfClosing) ch = null;
      } else if (ch != null && (e.name == 'title' || e.name == 'desc')) {
        field = e.name;
      }
    } else if (e is XmlTextEvent || e is XmlCDATAEvent) {
      if (ch == null) continue;
      final t = e is XmlTextEvent ? e.value : (e as XmlCDATAEvent).value;
      if (field == 'title') title.write(t);
      if (field == 'desc') desc.write(t);
    } else if (e is XmlEndElementEvent) {
      if (e.name == 'title' || e.name == 'desc') {
        field = '';
      } else if (e.name == 'programme' && ch != null) {
        (out[ch] ??= []).add(EpgItem(title: title.toString().trim(), start: st!, end: en!, desc: desc.toString().trim()));
        ch = null;
      }
    }
  }
  for (final l in out.values) {
    l.sort((a, b) => a.start.compareTo(b.start));
  }
  return out;
}

/// "20261027183000 +0300"
DateTime? _xmlDate(String? s) {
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
