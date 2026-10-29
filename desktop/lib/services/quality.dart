import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../core/platform.dart';
import 'm3u.dart';
import 'store.dart';

/// Quality of a channel, e.g. "4K · 50" or "1080i · 50".
class Quality {
  Quality({required this.width, required this.height, this.fps = 0, this.interlaced = false, this.codec = '', this.source = 'probed', DateTime? at})
      : at = at ?? DateTime.now();
  final int width, height;
  final double fps;
  final bool interlaced;
  final String codec;
  final String source; // measured / probed / guessed
  final DateTime at;

  String get label {
    String res;
    if (height >= 2000) {
      res = '4K';
    } else if (height >= 1400) {
      res = '1440p';
    } else if (height >= 1000) {
      res = interlaced ? '1080i' : '1080p';
    } else if (height >= 700) {
      res = '720p';
    } else if (height > 0) {
      res = 'SD';
    } else {
      res = '';
    }
    if (fps <= 1) return res;
    final f = interlaced ? fps * 2 : fps;
    return '$res · ${f.round()}';
  }

  int get tier => height >= 2000 ? 3 : height >= 1000 ? 2 : height >= 700 ? 1 : 0;

  Map<String, dynamic> toJson() => {'w': width, 'h': height, 'fps': fps, 'i': interlaced, 'c': codec, 's': source, 'at': at.millisecondsSinceEpoch};
  factory Quality.fromJson(Map<String, dynamic> j) => Quality(
      width: j['w'] as int, height: j['h'] as int, fps: (j['fps'] as num).toDouble(), interlaced: j['i'] as bool,
      codec: j['c'] as String, source: j['s'] as String, at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int));
}

/// Finds the resolution / frame rate of live channels without playing them: reads about a second of the
/// stream and parses it. One channel at a time, so it never piles connections on the subscription.
class QualityStore extends ChangeNotifier {
  QualityStore._();
  static final QualityStore shared = QualityStore._();

  Map<String, Quality> _map = {};
  final List<Channel> _queue = [];
  bool _busy = false;
  int _generation = 0;
  final Map<String, DateTime> _failed = {};

  File get _file => File('${AppStore.shared.dataDir.path}${Platform.pathSeparator}quality.json');

  void init() {
    try {
      if (_file.existsSync()) {
        final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
        _map = j.map((k, v) => MapEntry(k, Quality.fromJson(v as Map<String, dynamic>)));
      }
    } catch (_) {}
  }

  Quality? quality(Channel ch) => _map[ch.url] ?? guess(ch.name);

  /// Exact values from real playback (most reliable).
  void record(Channel ch, {required int width, required int height, required double fps, required String codec}) {
    if (height <= 0) return;
    final old = _map[ch.url];
    if (old != null && old.source == 'measured' && old.height == height && (fps <= 1 || (old.fps - fps).abs() < 0.5)) return;
    _map[ch.url] = Quality(width: width, height: height, fps: fps > 1 ? fps : (old?.fps ?? 0), interlaced: old?.interlaced ?? false, codec: codec, source: 'measured');
    _changed();
  }

  /// Probe the channel in the background if we don't know it yet.
  void request(Channel ch) {
    if (!AppStore.shared.settings.probeQuality) return;
    final q = _map[ch.url];
    if (q != null && q.source != 'guessed' && DateTime.now().difference(q.at).inDays < 3) return;
    final f = _failed[ch.url];
    if (f != null && DateTime.now().difference(f).inMinutes < 30) return;
    _queue.removeWhere((x) => x.id == ch.id);
    _queue.insert(0, ch);
    if (_queue.length > 3) _queue.removeRange(3, _queue.length);
    _pump();
  }

  void _pump() {
    if (_busy || _queue.isEmpty) return;
    final ch = _queue.removeAt(0);
    _busy = true;
    final generation = _generation;
    final url = ch.url;
    final fallbackUa = Net.useFallback;
    final diagnosticFile = Net.diagnosticFile;
    Isolate.run(() {
      if (isTizen) {
        Net.useFallback = fallbackUa;
        Net.diagnosticFile = diagnosticFile;
      }
      return StreamProbe.probe(url);
    }).then((q) {
      if (generation != _generation) return;
      if (q != null) {
        _map[ch.url] = q;
        _changed();
      } else {
        _failed[ch.url] = DateTime.now();
      }
    }).catchError((_) {
      if (generation != _generation) return;
      _failed[ch.url] = DateTime.now();
    }).whenComplete(() {
      if (generation != _generation) return;
      _busy = false;
      _pump();
    });
  }

  bool _savePending = false;
  void _changed() {
    notifyListeners();
    if (_savePending) return;
    _savePending = true;
    final generation = _generation;
    Future.delayed(const Duration(seconds: 2), () {
      if (generation != _generation) return;
      _savePending = false;
      try {
        _file.writeAsStringSync(jsonEncode(_map.map((k, v) => MapEntry(k, v.toJson()))));
      } catch (_) {}
    });
  }

  void clear() {
    _generation++;
    _queue.clear();
    _map.clear();
    _failed.clear();
    _busy = false;
    _savePending = false;
    notifyListeners();
  }

  static Quality? guess(String name) {
    final n = name.toUpperCase();
    Quality q(int h) => Quality(width: h * 16 ~/ 9, height: h, source: 'guessed', at: DateTime.fromMillisecondsSinceEpoch(0));
    if (n.contains('8K')) return q(4320);
    if (n.contains('4K') || n.contains('UHD') || n.contains('2160')) return q(2160);
    if (n.contains('FHD') || n.contains('1080')) return q(1080);
    if (n.contains(' HD') || n.endsWith('HD') || n.contains('720')) return q(720);
    if (n.contains(' SD') || n.endsWith('SD')) return q(576);
    return null;
  }
}

class StreamProbe {
  static Future<Quality?> probe(String url) async {
    if (url.toLowerCase().split('?').first.endsWith('.m3u8')) return probeHls(url);
    final data = await Net.head(url, maxBytes: 2400000, maxTime: const Duration(seconds: 5), enough: (b) => (TSParser.parse(b)?.fps ?? 0) > 0);
    if (data == null) return null;
    // Some panels answer a .ts URL with an HLS playlist.
    if (data.length > 7 && ascii.decode(data.sublist(0, 7), allowInvalid: true) == '#EXTM3U') return probeHls(url, playlist: data);
    return TSParser.parse(data);
  }

  static Future<Quality?> probeHls(String url, {Uint8List? playlist}) async {
    final p = playlist ?? await Net.head(url, maxBytes: 200000, maxTime: const Duration(seconds: 4));
    if (p == null) return null;
    final lines = utf8.decode(p, allowMalformed: true).split(RegExp(r'\r?\n'));
    // Master playlist: RESOLUTION / FRAME-RATE are listed directly.
    ({int bw, int w, int h, double fps, String codec})? best;
    for (final l in lines.where((l) => l.startsWith('#EXT-X-STREAM-INF'))) {
      final a = M3UParser.hlsAttributes(l);
      final bw = int.tryParse(a['BANDWIDTH'] ?? '') ?? 0;
      final res = (a['RESOLUTION'] ?? '').split('x').map(int.tryParse).whereType<int>().toList();
      final fps = double.tryParse(a['FRAME-RATE'] ?? '') ?? 0;
      final codecs = (a['CODECS'] ?? '').toLowerCase();
      final codec = codecs.contains('hvc') || codecs.contains('hev') ? 'HEVC' : codecs.contains('avc') ? 'H.264' : '';
      if (res.length == 2 && (best == null || bw > best.bw)) best = (bw: bw, w: res[0], h: res[1], fps: fps, codec: codec);
    }
    if (best != null) return Quality(width: best.w, height: best.h, fps: best.fps, codec: best.codec);
    // Media playlist: read the start of the first segment.
    final seg = lines.map((l) => l.trim()).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
    if (seg.isEmpty) return null;
    final segUrl = Uri.parse(url).resolve(seg).toString();
    final data = await Net.head(segUrl, maxBytes: 1600000, maxTime: const Duration(seconds: 4));
    return data == null ? null : TSParser.parse(data);
  }
}

/// Minimal MPEG-TS reader: finds the video stream, its sequence header (size) and PTS steps (frame rate).
class TSParser {
  static Quality? parse(Uint8List b) {
    final start = _sync(b);
    if (start == null) return null;
    var pmtPid = -1, videoPid = -1, streamType = 0;
    final es = BytesBuilder(copy: false);
    final pts = <int>[];
    ({int w, int h, bool interlaced})? size;
    var i = start;
    while (i + 188 <= b.length) {
      if (b[i] != 0x47) {
        i++;
        continue;
      }
      final pusi = b[i + 1] & 0x40 != 0;
      final pid = (b[i + 1] & 0x1f) << 8 | b[i + 2];
      final afc = (b[i + 3] >> 4) & 3;
      var p = i + 4;
      final end = i + 188;
      if (afc == 2 || afc == 0) {
        i += 188;
        continue;
      }
      if (afc == 3) p += 1 + b[p];
      if (p >= end) {
        i += 188;
        continue;
      }

      if (pid == 0 && pusi && pmtPid < 0 && p + 1 + b[p] + 8 < end) {
        // PAT
        final s = p + 1 + b[p];
        final secLen = (b[s + 1] & 0x0f) << 8 | b[s + 2];
        var k = s + 8;
        final lim = (s + 3 + secLen - 4) < end ? s + 3 + secLen - 4 : end;
        while (k + 4 <= lim) {
          final prog = b[k] << 8 | b[k + 1];
          if (prog != 0) {
            pmtPid = (b[k + 2] & 0x1f) << 8 | b[k + 3];
            break;
          }
          k += 4;
        }
      } else if (pid == pmtPid && pusi && videoPid < 0 && p + 1 + b[p] + 12 < end) {
        // PMT
        final s = p + 1 + b[p];
        final secLen = (b[s + 1] & 0x0f) << 8 | b[s + 2];
        final progInfo = (b[s + 10] & 0x0f) << 8 | b[s + 11];
        var k = s + 12 + progInfo;
        final secEnd = (s + 3 + secLen - 4) < end ? s + 3 + secLen - 4 : end;
        while (k + 5 <= secEnd && k + 4 < end) {
          final st = b[k];
          final epid = (b[k + 1] & 0x1f) << 8 | b[k + 2];
          final info = (b[k + 3] & 0x0f) << 8 | b[k + 4];
          if (st == 0x01 || st == 0x02 || st == 0x1b || st == 0x24) {
            videoPid = epid;
            streamType = st;
            break;
          }
          k += 5 + info;
        }
      } else if (pid == videoPid) {
        if (pusi && end - p >= 14 && b[p] == 0 && b[p + 1] == 0 && b[p + 2] == 1) {
          final flags = b[p + 7];
          final hlen = b[p + 8];
          if (flags & 0x80 != 0) {
            final q = p + 9;
            final v = ((b[q] & 0x0e) << 29) | (b[q + 1] << 22) | ((b[q + 2] & 0xfe) << 14) | (b[q + 3] << 7) | (b[q + 4] >> 1);
            pts.add(v);
          }
          p += 9 + hlen;
        }
        if (size == null && p < end) {
          es.add(b.sublist(p, end));
          if (es.length > 4096 || pusi) {
            size = _sequenceHeader(es.toBytes(), streamType);
          }
        }
      }
      i += 188;
    }
    size ??= _sequenceHeader(es.toBytes(), streamType);
    if (size == null) return null;
    final codec = streamType == 0x24 ? 'HEVC' : streamType == 0x1b ? 'H.264' : 'MPEG-2';
    return Quality(width: size.w, height: size.h, fps: _frameRate(pts), interlaced: size.interlaced, codec: codec);
  }

  static int? _sync(Uint8List b) {
    for (var i = 0; i + 376 < b.length; i++) {
      if (b[i] == 0x47 && b[i + 188] == 0x47 && b[i + 376] == 0x47) return i;
    }
    return null;
  }

  /// Frame duration = most common gap between sorted presentation times (90 kHz clock).
  static double _frameRate(List<int> pts) {
    if (pts.length < 6) return 0;
    final s = [...pts]..sort();
    final counts = <int, int>{};
    for (var k = 1; k < s.length; k++) {
      final d = s[k] - s[k - 1];
      if (d > 300 && d < 9000) counts[d] = (counts[d] ?? 0) + 1;
    }
    if (counts.isEmpty) return 0;
    final d = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final fps = 90000.0 / d;
    for (final c in [23.976, 24.0, 25.0, 29.97, 30.0, 48.0, 50.0, 59.94, 60.0, 100.0, 120.0]) {
      if ((fps - c).abs() < 0.6) return c;
    }
    return (fps * 10).roundToDouble() / 10;
  }

  static ({int w, int h, bool interlaced})? _sequenceHeader(Uint8List es, int type) {
    var i = 0;
    while (i + 4 < es.length) {
      if (es[i] == 0 && es[i + 1] == 0 && es[i + 2] == 1) {
        final n = i + 3;
        if (type == 0x1b && es[n] & 0x1f == 7) {
          final r = H264.sps(_rbsp(es, n + 1));
          if (r != null) return r;
        } else if (type == 0x24 && (es[n] >> 1) & 0x3f == 33) {
          final r = HEVC.sps(_rbsp(es, n + 2));
          if (r != null) return r;
        } else if ((type == 0x01 || type == 0x02) && es[n] == 0xb3 && n + 4 < es.length) {
          final w = es[n + 1] << 4 | es[n + 2] >> 4;
          final h = (es[n + 2] & 0x0f) << 8 | es[n + 3];
          if (w > 0 && h > 0) return (w: w, h: h, interlaced: h == 1080 || h == 576 || h == 480);
        }
        i = n;
      } else {
        i++;
      }
    }
    return null;
  }

  /// NAL payload with emulation-prevention bytes (00 00 03) removed.
  static Uint8List _rbsp(Uint8List b, int from) {
    final out = BytesBuilder();
    var zeros = 0;
    var i = from;
    while (i < b.length && out.length < 512) {
      final v = b[i];
      if (zeros >= 2 && v == 3) {
        zeros = 0;
        i++;
        continue;
      }
      if (zeros >= 2 && v <= 2) break;
      out.addByte(v);
      zeros = v == 0 ? zeros + 1 : 0;
      i++;
    }
    return out.toBytes();
  }
}

class BitReader {
  BitReader(this.d);
  final Uint8List d;
  int pos = 0;
  bool get ok => pos < d.length * 8;
  int bit() {
    if (pos >= d.length * 8) {
      pos++;
      return 0;
    }
    final v = (d[pos >> 3] >> (7 - (pos & 7))) & 1;
    pos++;
    return v;
  }

  int bits(int n) {
    var v = 0;
    for (var k = 0; k < n; k++) {
      v = v << 1 | bit();
    }
    return v;
  }

  void skip(int n) => pos += n;
  int ue() {
    var zeros = 0;
    while (bit() == 0 && zeros < 32 && ok) {
      zeros++;
    }
    return zeros == 0 ? 0 : (1 << zeros) - 1 + bits(zeros);
  }

  int se() {
    final k = ue();
    return k & 1 == 1 ? (k + 1) ~/ 2 : -(k ~/ 2);
  }
}

class H264 {
  static ({int w, int h, bool interlaced})? sps(Uint8List d) {
    if (d.length <= 4) return null;
    final r = BitReader(d);
    final profile = r.bits(8);
    r.skip(16);
    r.ue();
    var chroma = 1;
    if (const [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile)) {
      chroma = r.ue();
      if (chroma == 3) r.skip(1);
      r.ue();
      r.ue();
      r.skip(1);
      if (r.bit() == 1) {
        for (var k = 0; k < (chroma != 3 ? 8 : 12); k++) {
          if (r.bit() != 1) continue;
          var last = 8, next = 8;
          for (var j = 0; j < (k < 6 ? 16 : 64); j++) {
            if (next == 0) break;
            next = (last + r.se() + 256) % 256;
            last = next == 0 ? last : next;
          }
        }
      }
    }
    r.ue();
    final pocType = r.ue();
    if (pocType == 0) {
      r.ue();
    } else if (pocType == 1) {
      r.skip(1);
      r.se();
      r.se();
      final n = r.ue();
      for (var k = 0; k < (n < 255 ? n : 255); k++) {
        r.se();
      }
    }
    r.ue();
    r.skip(1);
    final wMbs = r.ue() + 1;
    final hMaps = r.ue() + 1;
    final frameMbsOnly = r.bit();
    if (frameMbsOnly == 0) r.skip(1);
    r.skip(1);
    var cl = 0, cr = 0, ct = 0, cb = 0;
    if (r.bit() == 1) {
      cl = r.ue();
      cr = r.ue();
      ct = r.ue();
      cb = r.ue();
    }
    final cropX = chroma == 0 ? 1 : 2;
    final cropY = (chroma == 1 ? 2 : 1) * (2 - frameMbsOnly);
    final w = wMbs * 16 - (cl + cr) * cropX;
    final h = (2 - frameMbsOnly) * hMaps * 16 - (ct + cb) * cropY;
    if (w <= 0 || h <= 0 || w >= 9000 || h >= 5000 || !r.ok) return null;
    return (w: w, h: h, interlaced: frameMbsOnly == 0);
  }
}

class HEVC {
  static ({int w, int h, bool interlaced})? sps(Uint8List d) {
    if (d.length <= 15) return null;
    final r = BitReader(d);
    r.skip(4);
    final maxSub = r.bits(3);
    r.skip(1);
    r.skip(88);
    r.skip(8);
    final profilePresent = <bool>[], levelPresent = <bool>[];
    for (var k = 0; k < maxSub; k++) {
      profilePresent.add(r.bit() == 1);
      levelPresent.add(r.bit() == 1);
    }
    if (maxSub > 0) {
      for (var k = maxSub; k < 8; k++) {
        r.skip(2);
      }
    }
    for (var k = 0; k < maxSub; k++) {
      if (profilePresent[k]) r.skip(88);
      if (levelPresent[k]) r.skip(8);
    }
    r.ue();
    final chroma = r.ue();
    if (chroma == 3) r.skip(1);
    var w = r.ue(), h = r.ue();
    if (r.bit() == 1) {
      final sw = (chroma == 1 || chroma == 2) ? 2 : 1, sh = chroma == 1 ? 2 : 1;
      final l = r.ue(), rr = r.ue(), t = r.ue(), bb = r.ue();
      w -= (l + rr) * sw;
      h -= (t + bb) * sh;
    }
    if (w <= 0 || h <= 0 || w >= 9000 || h >= 5000 || !r.ok) return null;
    return (w: w, h: h, interlaced: false);
  }
}
