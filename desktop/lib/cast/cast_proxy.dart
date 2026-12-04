import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/net.dart' show userAgent;
import 'cast_media.dart';

/// A small HTTP relay on the phone that the TV fetches the stream through.
///
/// The TV cannot send the player's User-Agent, and Chromecast needs CORS headers the IPTV server does not send.
/// The relay fetches the stream with the same User-Agent the player uses, adds CORS and DLNA headers, and
/// rewrites HLS playlists so every segment and key also goes through it. Only URLs under a random token are
/// served, and only for as long as a cast is running.
class CastProxy {
  CastProxy({this.headers = const {'User-Agent': userAgent}});

  /// Sent with every request to the IPTV server: the same as the player.
  final Map<String, String> headers;

  HttpServer? _server;
  final HttpClient _client = HttpClient()
    ..userAgent = userAgent
    ..connectionTimeout = const Duration(seconds: 12);
  final String _token = _randomToken();
  String? _base;

  /// `http://<lan ip>:<port>/<token>/` while running.
  String? get base => _base;

  bool get running => _server != null;

  /// Starts on [host] (the phone's Wi-Fi address). Returns false when the port cannot be opened.
  Future<bool> start(String host) async {
    if (_server != null) return true;
    try {
      final s = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = s;
      _base = 'http://$host:${s.port}/$_token/';
      s.listen(_handle, onError: (_) {});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _base = null;
    await s?.close(force: true);
  }

  /// The URL the TV should fetch for [url].
  String wrap(String url) {
    final b = _base;
    if (b == null) return url;
    return proxiedUrl(b, url);
  }

  /// `<base><base64url of the upstream url>/<file name>`; the file name keeps the extension visible to the TV.
  static String proxiedUrl(String base, String url) {
    final name = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'stream';
    final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return '$base${base64Url.encode(utf8.encode(url)).replaceAll('=', '')}/${safeName.isEmpty ? 'stream' : safeName}';
  }

  /// The upstream URL from a request path `/<token>/<b64>/<name>`, or null when the path is not ours.
  static String? upstreamFromPath(String path, String token) {
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    if (seg.length < 2 || seg[0] != token) return null;
    try {
      final b = seg[1];
      final padded = b.padRight(b.length + (4 - b.length % 4) % 4, '=');
      final url = utf8.decode(base64Url.decode(padded));
      final u = Uri.parse(url);
      if (u.scheme != 'http' && u.scheme != 'https') return null;
      return url;
    } catch (_) {
      return null;
    }
  }

  /// Rewrites every URI in an HLS playlist (segment lines and `URI="..."` attributes) to go through [wrapUrl].
  /// Relative URIs are resolved against [playlistUrl] first.
  static String rewritePlaylist(String body, String playlistUrl, String Function(String) wrapUrl) {
    final base = Uri.parse(playlistUrl);
    String abs(String ref) => base.resolve(ref.trim()).toString();
    final out = StringBuffer();
    for (final raw in const LineSplitter().convert(body)) {
      final line = raw.trimRight();
      if (line.isEmpty) {
        out.writeln();
      } else if (line.startsWith('#')) {
        out.writeln(line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) => 'URI="${wrapUrl(abs(m[1]!))}"'));
      } else {
        out.writeln(wrapUrl(abs(line)));
      }
    }
    return out.toString();
  }

  static bool _isPlaylist(String url, ContentType? type) {
    final mime = type?.mimeType.toLowerCase() ?? '';
    if (mime.contains('mpegurl')) return true;
    final ext = extensionOf(url);
    return ext == 'm3u8' || ext == 'm3u';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Headers', '*')
      ..set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS')
      ..set('Access-Control-Expose-Headers', 'Content-Length, Content-Range, Content-Type');
    if (req.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }
    final upstream = upstreamFromPath(req.uri.path, _token);
    if (upstream == null || (req.method != 'GET' && req.method != 'HEAD')) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    HttpClientResponse? up;
    try {
      final r = await _client.getUrl(Uri.parse(upstream));
      headers.forEach(r.headers.set);
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null) r.headers.set(HttpHeaders.rangeHeader, range);
      up = await r.close().timeout(const Duration(seconds: 20));
      // Relative URIs in a playlist resolve against where the server redirected us.
      var finalUrl = Uri.parse(upstream);
      for (final rd in up.redirects) {
        finalUrl = finalUrl.resolveUri(rd.location);
      }
      res.statusCode = up.statusCode;
      if (_isPlaylist(finalUrl.toString(), up.headers.contentType) && up.statusCode < 300) {
        final body = await utf8.decodeStream(up).timeout(const Duration(seconds: 20));
        final text = rewritePlaylist(body, finalUrl.toString(), wrap);
        res.headers
          ..contentType = ContentType('application', 'vnd.apple.mpegurl', charset: 'utf-8')
          ..set('Cache-Control', 'no-cache');
        final bytes = utf8.encode(text);
        res.contentLength = bytes.length;
        if (req.method == 'GET') res.add(bytes);
        await res.close();
        return;
      }
      final type = up.headers.contentType;
      final mime = (type == null || type.mimeType == 'application/octet-stream' || type.mimeType == 'text/plain')
          ? contentTypeFor(finalUrl.toString())
          : type.mimeType;
      res.headers.set(HttpHeaders.contentTypeHeader, mime);
      for (final h in [HttpHeaders.contentRangeHeader, HttpHeaders.acceptRangesHeader]) {
        final v = up.headers.value(h);
        if (v != null) res.headers.set(h, v);
      }
      if (up.contentLength >= 0) res.contentLength = up.contentLength;
      // DLNA TVs ask for these; harmless for Chromecast.
      final seekable = up.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes';
      res.headers
        ..set('transferMode.dlna.org', 'Streaming')
        ..set('contentFeatures.dlna.org',
            'DLNA.ORG_OP=${seekable ? '01' : '00'};DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000');
      if (req.method == 'HEAD') {
        await res.close();
        _drop(up);
        return;
      }
      // Pipe until either side ends; when the TV goes away, stop reading from the IPTV server.
      final done = Completer<void>();
      late StreamSubscription<List<int>> sub;
      sub = up.listen(
        (chunk) {
          try {
            res.add(chunk);
          } catch (_) {
            sub.cancel();
            if (!done.isCompleted) done.complete();
          }
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      unawaited(res.done.then((_) {}, onError: (_) {}).whenComplete(() {
        sub.cancel();
        if (!done.isCompleted) done.complete();
      }));
      await done.future;
      try {
        await res.close();
      } catch (_) {}
    } catch (_) {
      if (up != null) _drop(up);
      try {
        res.statusCode = HttpStatus.badGateway;
      } catch (_) {}
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static void _drop(HttpClientResponse r) {
    r.detachSocket().then((s) => s.destroy(), onError: (_) {});
  }

  static String _randomToken() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
