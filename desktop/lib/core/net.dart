import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const userAgent = 'FzyTV/1.1 (Windows)';

class NetError implements Exception {
  NetError(this.message, {this.code});
  final String message;

  /// HTTP status code when the server answered with an error.
  final int? code;
  @override
  String toString() => message;

  static NetError http(int code) => NetError('السيرفر رد بخطأ ($code)', code: code);
  static final parse = NetError('ما قدرت أقرأ رد السيرفر');
  static final auth = NetError('اسم المستخدم أو كلمة السر غلط، أو الاشتراك منتهي');
  static final badUrl = NetError('الرابط غير صحيح');
}

class Net {
  /// A reset marker shared with background isolates while they download files.
  static String? cancelMarkerPath;

  static void _checkCancelled() {
    final path = cancelMarkerPath;
    if (path != null && File(path).existsSync()) throw NetError('تم إيقاف التحميل');
  }

  static HttpClient _client = _newClient();
  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 15)
    ..maxConnectionsPerHost = 6
    ..userAgent = userAgent
    ..badCertificateCallback = (_, __, ___) => true; // many IPTV panels use self-signed certificates

  /// Abort requests in this isolate, then leave networking ready for new onboarding.
  static void cancelAll() {
    _client.close(force: true);
    _client = _newClient();
  }

  /// Drops every open socket at once when the app quits.
  static void closeForExit() => _client.close(force: true);

  static Future<Uint8List> bytes(String url, {Duration timeout = const Duration(seconds: 180)}) async {
    _checkCancelled();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) throw NetError.badUrl;
    final req = await _client.getUrl(uri).timeout(const Duration(seconds: 25));
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>();
      throw NetError.http(res.statusCode);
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
  static Future<void> download(String url, File to, {Duration timeout = const Duration(minutes: 5)}) async {
    _checkCancelled();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) throw NetError.badUrl;
    final req = await _client.getUrl(uri).timeout(const Duration(seconds: 25));
    final res = await req.close().timeout(const Duration(seconds: 60));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>();
      throw NetError.http(res.statusCode);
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
  static Future<Uint8List?> head(String url, {int maxBytes = 2400000, Duration maxTime = const Duration(seconds: 5), bool Function(Uint8List)? enough}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    HttpClientResponse? res;
    try {
      final req = await _client.getUrl(uri).timeout(const Duration(seconds: 6));
      res = await req.close().timeout(const Duration(seconds: 6));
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
        if (b.length >= maxBytes || DateTime.now().difference(start) > maxTime) break;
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
