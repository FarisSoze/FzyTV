import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/net.dart';
import 'package:fzytv/core/platform.dart';

/// A panel that refuses unknown players with 403 (seen on a Samsung TV and an iPad):
/// one retry with a common player's name, and that name is kept.
void main() {
  late HttpServer server;
  late String base;
  late Directory dir;
  final seen = <String>[];
  var allowOwn = false;

  setUp(() async {
    debugTizen = true;
    seen.clear();
    allowOwn = false;
    Net.useFallback = false;
    dir = await Directory.systemTemp.createTemp('fzytv-ua-test-');
    Net.loadState('${dir.path}/user-agent.txt');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) {
      final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
      seen.add(ua);
      final ok = ua.startsWith('VLC/') || (allowOwn && ua.startsWith('FzyTV/'));
      if (req.uri.path == '/always403') {
        req.response.statusCode = 403;
      } else if (!ok) {
        req.response.statusCode = 403;
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': true}));
      }
      req.response.close();
    });
  });

  tearDown(() async {
    debugTizen = null;
    await server.close(force: true);
    Net.stateFile = null;
    Net.useFallback = false;
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('a 403 is tried once more with the player name, which is then kept', () async {
    expect(await Net.json('$base/player_api.php'), {'ok': true});
    expect(seen, hasLength(2));
    expect(seen.first, startsWith('FzyTV/'));
    expect(seen.last, Net.fallbackUserAgent);
    expect(Net.useFallback, isTrue);
    expect(File(Net.stateFile!).readAsStringSync(), 'fallback');

    // The next request goes straight out with the name that worked.
    seen.clear();
    expect(await Net.json('$base/player_api.php'), {'ok': true});
    expect(seen, [Net.fallbackUserAgent]);

    // Remembered after a restart.
    Net.useFallback = false;
    Net.loadState(Net.stateFile!);
    expect(Net.useFallback, isTrue);
    expect(userAgent, Net.fallbackUserAgent);
  });

  test('when both names get 403 the viewer reads the clear message, and the choice stays', () async {
    final e = await Net.json('$base/always403').then<NetError?>((_) => null, onError: (Object e) => e as NetError);
    expect(e?.code, 403);
    expect(e?.message, 'السيرفر رفض الطلب: الاشتراك منتهي أو مقفل على جهاز أو عنوان ثاني');
    expect(seen, hasLength(2), reason: 'only one retry');
    expect(Net.useFallback, isFalse);
  });

  test('a server that takes our name needs only one request', () async {
    allowOwn = true;
    await Net.json('$base/x');
    expect(seen, hasLength(1));
    expect(seen.single, startsWith('FzyTV/'));
    expect(Net.useFallback, isFalse);
  });

  test('players: a stream refused with 403 switches to the name that gets through', () async {
    expect(await Net.tryOtherUserAgent('$base/live/1.ts'), isTrue);
    expect(Net.useFallback, isTrue);
    expect(await Net.tryOtherUserAgent('$base/live/1.ts'), isFalse, reason: 'no 403 any more: nothing to change');
    expect(await Net.tryOtherUserAgent('$base/always403'), isFalse);
    expect(Net.useFallback, isTrue);
  });

  test('messages and per-platform names', () {
    expect(NetError.http(511).message, contains('511'));
    expect(NetError.http(500).message, 'السيرفر رد بخطأ (500)');
    expect(platformUserAgent(os: 'windows'), 'FzyTV/1.1 (Windows)', reason: 'Windows keeps its name');
    expect(platformUserAgent(os: 'linux'), contains('Tizen'));
    expect(platformUserAgent(os: 'android'), contains('Android'));
    expect({for (final o in ['windows', 'linux', 'android', 'ios', 'macos']) platformUserAgent(os: o)}, hasLength(5));
  });

  test('other platforms keep the original request behavior', () async {
    debugTizen = false;
    final error = await Net.json('$base/always403').then<NetError?>((_) => null, onError: (Object e) => e as NetError);
    expect(error?.code, 403);
    expect(error?.message, 'السيرفر رد بخطأ (403)');
    expect(seen, ['FzyTV/1.1 (Windows)']);
    expect(Net.useFallback, isFalse);
  });
}
