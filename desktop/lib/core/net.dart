import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'platform.dart';

/// The name this app gives IPTV servers. Some panels refuse unknown names with 403 or 511, so on those the
/// request is tried once more with [Net.fallbackUserAgent] and the one that worked is kept (see [Net]).
String get userAgent => Net.userAgent;

/// This app's own name per platform. Windows keeps the name it always sent.
String platformUserAgent({String? os, bool? tizen}) {
  final o = os ?? Platform.operatingSystem;
  final tv = tizen ?? (o == 'linux'); // the Samsung build reports Linux
  if (o == 'windows') return 'FzyTV/1.1 (Windows)';
  if (o == 'android') return 'FzyTV/1.3 (Linux; Android)';
  if (o == 'ios') return 'FzyTV/1.3 (iOS)';
  if (o == 'macos') return 'FzyTV/1.3 (Macintosh)';
  if (tv) return 'FzyTV/1.3 (SMART-TV; Linux; Tizen)';
  return 'FzyTV/1.3';
}

class NetError implements Exception {
  NetError(this.message, {this.code});
  final String message;

  /// HTTP status code when the server answered with an error.
  final int? code;
  @override
  String toString() => message;

  static NetError http(int code) => NetError(
        isTizen ? httpMessage(code) : 'السيرفر رد بخطأ ($code)',
        code: code,
      );

  /// A 511 with the cause known: [networkLogin] true = the viewer's own network wants a sign-in (hotel,
  /// cafe, ISP page), false = the internet is open and the IPTV server itself refused, null = unknown.
  static NetError http511({bool? networkLogin}) =>
      NetError(switch (networkLogin) {
        true => msg511Network,
        false => msg511Server,
        null => httpMessage(511),
      }, code: 511);

  static const msg511Network =
      'الشبكة اللي أنت عليها تطلب تسجيل دخول (فندق، مقهى، أو صفحة مزوّد الإنترنت). افتح المتصفح على نفس الشبكة وسجّل دخول، ثم ارجع للتطبيق.';
  static const msg511Server =
      'السيرفر رفض هذا الجهاز أو هذه الشبكة (511). أوقف الـVPN إن كان شغّال، وإذا استمر كلّم مزوّد الاشتراك يفك القفل عن جهازك أو عنوانك.';

  /// What the viewer reads for an HTTP error from the server.
  static String httpMessage(int code) => switch (code) {
    403 => 'السيرفر رفض الطلب: الاشتراك منتهي أو مقفل على جهاز أو عنوان ثاني',
    511 => 'الشبكة أو السيرفر يطلب تسجيل دخول (511). إذا أنت على شبكة فندق أو مقهى افتح المتصفح وسجّل دخول، وإلا أوقف الـVPN أو كلّم مزوّد الاشتراك.',
    _ => 'السيرفر رد بخطأ ($code)',
  };
  static final parse = NetError('ما قدرت أقرأ رد السيرفر');
  static final auth = NetError(
    'اسم المستخدم أو كلمة السر غلط، أو الاشتراك منتهي',
  );
  static final badUrl = NetError('الرابط غير صحيح');
}

class Net {
  /// Recent network events, with paths and query strings omitted because IPTV URLs contain credentials.
  static final List<String> diagnostics = <String>[];
  static String? diagnosticFile;
  static String appVersion = 'unknown';
  static String tvModel = 'unknown';

  /// Keep the origin for troubleshooting, but never export IPTV paths, query values or URL userinfo.
  static String redactUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '[invalid URL]';
    return '${uri.scheme}://${uri.host}:${uri.port}/[path redacted]';
  }

  /// Exceptions can contain the URL. Mask it before adding the error text to the report.
  static String redactText(String value) => value
      .replaceAllMapped(RegExp(r'https?://[^\s]+', caseSensitive: false), (m) => redactUrl(m[0]!))
      .replaceAll(RegExp(r'(password|username|token|authorization)\s*[:=]\s*[^\s,;]+', caseSensitive: false), '[credential redacted]');

  static void recordDiagnostic(String event) {
    if (!isTizen) return;
    final line = '${DateTime.now().toUtc().toIso8601String()} $event';
    diagnostics.add(line);
    if (diagnostics.length > 100) diagnostics.removeAt(0);
    final path = diagnosticFile;
    if (path != null) {
      try {
        final file = File(path);
        final lines = file.existsSync() ? file.readAsLinesSync() : <String>[];
        file.writeAsStringSync(
          '${[...lines, line].skip(lines.length >= 100 ? lines.length - 99 : 0).join('\n')}\n',
        );
      } catch (_) {}
    }
  }

  static String diagnosticReport() {
    List<String> events = diagnostics;
    try {
      if (diagnosticFile != null && File(diagnosticFile!).existsSync()) {
        events = File(diagnosticFile!).readAsLinesSync();
      }
    } catch (_) {}
    return [
      'FzyTV network diagnostics',
      'version=$appVersion platform=${Platform.operatingSystem} model=$tvModel',
      'userAgent=${userAgent == fallbackUserAgent ? 'fallback' : 'app'}',
      ...events,
    ].join('\n');
  }

  /// A reset marker shared with background isolates while they download files.
  static String? cancelMarkerPath;

  static void _checkCancelled() {
    final path = cancelMarkerPath;
    if (path != null && File(path).existsSync())
      throw NetError('تم إيقاف التحميل');
  }

  /// Answers that mean "not this client": worth one more try with the other name.
  /// 511 (Network Authentication Required) comes from a sign-in page on the viewer's network, or from a
  /// panel or its CDN that refuses the client, the address or a VPN.
  static bool isRefusal(int code) => code == 403 || code == 511;

  /// A page that answers 204 when the internet is open. A sign-in page on the network answers anything
  /// else (a redirect, its own page, 511). Settable for tests.
  static String connectivityCheckUrl =
      'http://connectivitycheck.gstatic.com/generate_204';

  /// True when the viewer's network wants a sign-in, false when the internet is open, null when the
  /// check itself could not run (no internet, blocked check).
  static Future<bool?> networkNeedsLogin() async {
    final uri = Uri.tryParse(connectivityCheckUrl);
    if (uri == null) return null;
    final timer = Stopwatch()..start();
    try {
      final req = await _client.getUrl(uri).timeout(const Duration(seconds: 6));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final res = await req.close().timeout(const Duration(seconds: 6));
      recordDiagnostic('GET ${redactUrl(uri.toString())} connectivity status=${res.statusCode} ms=${timer.elapsedMilliseconds}');
      await res.drain<void>().catchError((_) {});
      return res.statusCode != 204;
    } catch (e) {
      recordDiagnostic('GET ${redactUrl(uri.toString())} connectivity error=${redactText(e.toString())} ms=${timer.elapsedMilliseconds}');
      return null;
    }
  }

  /// The error the viewer reads for [code]; a 511 first finds out whose sign-in it is.
  static Future<NetError> httpError(int code) async => isTizen && code == 511
      ? NetError.http511(networkLogin: await networkNeedsLogin())
      : NetError.http(code);

  /// A common player's name, tried once when the server refuses ours with 403 or 511.
  static const fallbackUserAgent = 'VLC/3.0.20 LibVLC/3.0.20';

  /// True once the fallback name worked where ours got 403. Kept in [stateFile] across restarts and
  /// copied into background isolates by their callers.
  static bool useFallback = false;

  /// Where [useFallback] is remembered (set at start-up; null in tests and isolates).
  static String? stateFile;

  static String get userAgent => !isTizen
      ? 'FzyTV/1.1 (Windows)'
      : (useFallback ? fallbackUserAgent : platformUserAgent());
  static String get _otherUserAgent =>
      useFallback ? platformUserAgent() : fallbackUserAgent;

  /// Reads the remembered choice from [path].
  static void loadState(String path) {
    if (!isTizen) return;
    stateFile = path;
    try {
      useFallback =
          File(path).existsSync() &&
          File(path).readAsStringSync().trim() == 'fallback';
    } catch (_) {}
  }

  static void _remember(bool fallback) {
    if (useFallback == fallback) return;
    useFallback = fallback;
    final path = stateFile;
    if (path == null) return;
    try {
      File(path).writeAsStringSync(fallback ? 'fallback' : 'own');
    } catch (_) {}
  }

  /// Opens [uri]; on a 403 or 511 tries once more with the other name and keeps it if that one gets through.
  static Future<HttpClientResponse> _open(
    Uri uri, {
    required Duration connect,
    required Duration answer,
  }) async {
    if (!isTizen) {
      final req = await _client.getUrl(uri).timeout(connect);
      return req.close().timeout(answer);
    }
    Future<HttpClientResponse> go(String ua) async {
      final timer = Stopwatch()..start();
      try {
        final req = await _client.getUrl(uri).timeout(connect);
        req.headers.set(HttpHeaders.userAgentHeader, ua);
        req.headers.set(HttpHeaders.acceptHeader, '*/*');
        final response = await req.close().timeout(answer);
        for (final redirect in response.redirects) {
          recordDiagnostic('REDIRECT ${redirect.statusCode} ${redactUrl(redirect.location.toString())}');
        }
        recordDiagnostic(
          'GET ${redactUrl(uri.toString())} agent=${ua == fallbackUserAgent ? 'fallback' : 'app'} accept=*/* status=${response.statusCode} content-type=${response.headers.contentType?.mimeType ?? 'unknown'} redirects=${response.redirects.length} ms=${timer.elapsedMilliseconds}',
        );
        return response;
      } catch (e) {
        recordDiagnostic(
          'GET ${redactUrl(uri.toString())} agent=${ua == fallbackUserAgent ? 'fallback' : 'app'} error=${redactText(e.toString())} ms=${timer.elapsedMilliseconds}',
        );
        rethrow;
      }
    }

    final res = await go(userAgent);
    if (!isRefusal(res.statusCode)) return res;
    await res.drain<void>().catchError((_) {});
    final other = _otherUserAgent;
    final retry = await go(other);
    if (retry.statusCode >= 200 && retry.statusCode < 300)
      _remember(other == fallbackUserAgent);
    return retry;
  }

  /// For the players: when [url] gives 403/511 with the current name but plays with the other one, switches
  /// to that one and returns true (so the player opens the stream again). Reads only the reply headers.
  /// When both names are refused, [onRefused] gets the message for the viewer.
  static Future<bool> tryOtherUserAgent(
    String url, {
    void Function(NetError e)? onRefused,
  }) async {
    if (!isTizen) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    Future<int?> status(String ua) async {
      final timer = Stopwatch()..start();
      try {
        final req = await _client
            .getUrl(uri)
            .timeout(const Duration(seconds: 8));
        req.headers.set(HttpHeaders.userAgentHeader, ua);
        req.headers.set(HttpHeaders.acceptHeader, '*/*');
        final res = await req.close().timeout(const Duration(seconds: 8));
        recordDiagnostic('GET ${redactUrl(uri.toString())} player-probe agent=${ua == fallbackUserAgent ? 'fallback' : 'app'} status=${res.statusCode} ms=${timer.elapsedMilliseconds}');
        res.detachSocket().then((s) => s.destroy()).ignore();
        return res.statusCode;
      } catch (e) {
        recordDiagnostic('GET ${redactUrl(uri.toString())} player-probe error=${redactText(e.toString())} ms=${timer.elapsedMilliseconds}');
        return null;
      }
    }

    final first = await status(userAgent);
    if (first == null || !isRefusal(first)) return false;
    final other = _otherUserAgent;
    final code = await status(other);
    if (code == null || code < 200 || code >= 300) {
      if (onRefused != null)
        onRefused(
          await httpError(code != null && isRefusal(code) ? code : first),
        );
      return false;
    }
    _remember(other == fallbackUserAgent);
    return true;
  }

  static HttpClient _client = _newClient();
  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 15)
    ..maxConnectionsPerHost = 6
    ..userAgent = userAgent
    ..badCertificateCallback = (_, __, ___) =>
        true; // many IPTV panels use self-signed certificates

  /// Abort requests in this isolate, then leave networking ready for new onboarding.
  static void cancelAll() {
    _client.close(force: true);
    _client = _newClient();
  }

  /// Drops every open socket at once when the app quits.
  static void closeForExit() => _client.close(force: true);

  static Future<Uint8List> bytes(
    String url, {
    Duration timeout = const Duration(seconds: 180),
  }) async {
    _checkCancelled();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) throw NetError.badUrl;
    final res = await _open(
      uri,
      connect: const Duration(seconds: 25),
      answer: const Duration(seconds: 30),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>();
      throw await httpError(res.statusCode);
    }
    final b = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(timeout)) {
      _checkCancelled();
      b.add(chunk);
    }
    return b.takeBytes();
  }

  /// Saves [url] to [to] without holding it in memory. Writes a ".part" file first, so a cut download
  /// never replaces a good file.
  static Future<void> download(
    String url,
    File to, {
    Duration timeout = const Duration(minutes: 5),
  }) async {
    _checkCancelled();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) throw NetError.badUrl;
    final res = await _open(
      uri,
      connect: const Duration(seconds: 25),
      answer: const Duration(seconds: 60),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>();
      throw await httpError(res.statusCode);
    }
    final part = File('${to.path}.part');
    final sink = part.openWrite();
    try {
      await for (final chunk in res.timeout(timeout)) {
        _checkCancelled();
        sink.add(chunk);
      }
      await sink.close();
    } catch (_) {
      await sink.close().catchError((_) {});
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
    if (part.lengthSync() == 0) {
      part.deleteSync();
      throw NetError.parse;
    }
    part.renameSync(to.path);
  }

  static Future<String> text(String url) async {
    final data = await bytes(url);
    try {
      return utf8.decode(data);
    } catch (_) {
      return latin1.decode(data);
    }
  }

  static Future<dynamic> json(String url) async {
    final t = await text(url);
    try {
      return jsonDecode(t);
    } catch (_) {
      throw NetError.parse;
    }
  }

  /// Reads the start of a (live) stream, then hangs up.
  static Future<Uint8List?> head(
    String url, {
    int maxBytes = 2400000,
    Duration maxTime = const Duration(seconds: 5),
    bool Function(Uint8List)? enough,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    HttpClientResponse? res;
    try {
      res = await _open(
        uri,
        connect: const Duration(seconds: 6),
        answer: const Duration(seconds: 6),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        res.detachSocket().then((s) => s.destroy()).ignore();
        return null;
      }
      final b = BytesBuilder(copy: false);
      final start = DateTime.now();
      final sub = res.timeout(const Duration(seconds: 6));
      var lastCheck = 0;
      await for (final chunk in sub) {
        b.add(chunk);
        if (b.length >= maxBytes || DateTime.now().difference(start) > maxTime)
          break;
        if (enough != null && b.length - lastCheck > 200000) {
          lastCheck = b.length;
          if (enough(b.toBytes())) break;
        }
      }
      return b.isEmpty ? null : b.takeBytes();
    } catch (_) {
      return null;
    }
  }
}

/// Xtream fields come back as strings or numbers depending on the panel.
extension JsonGet on Map<String, dynamic> {
  String? s(String k) {
    final v = this[k];
    if (v == null) return null;
    if (v is String) return v.isEmpty ? null : v;
    if (v is num || v is bool) return v.toString();
    return null;
  }

  int? i(String k) {
    final v = this[k];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }
}
