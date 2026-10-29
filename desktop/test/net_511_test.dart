import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/conn_status.dart';
import 'package:fzytv/core/net.dart';
import 'package:fzytv/core/platform.dart';

/// HTTP 511 (Network Authentication Required): handled like 403 (one retry with the player name), and
/// when nothing gets through the viewer learns whose sign-in it is: their network's or the server's.
void main() {
  late HttpServer server;
  late String base;
  final seen = <String>[];
  var portal = 204; // what the connectivity check answers

  setUp(() async {
    debugTizen = true;
    seen.clear();
    portal = 204;
    Net.useFallback = false;
    Net.stateFile = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    Net.connectivityCheckUrl = '$base/generate_204';
    server.listen((req) {
      final res = req.response;
      if (req.uri.path == '/generate_204') {
        res.statusCode = portal;
        if (portal == 302) res.headers.set(HttpHeaders.locationHeader, '$base/login');
        res.close();
        return;
      }
      final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
      seen.add(ua);
      if (req.uri.path == '/always511' || !ua.startsWith('VLC/')) {
        res.statusCode = 511;
        res.write('<html>sign in</html>');
      } else {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': true}));
      }
      res.close();
    });
  });

  tearDown(() async {
    debugTizen = null;
    await server.close(force: true);
    Net.useFallback = false;
  });

  Future<NetError?> fail(Future<Object?> f) => f.then<NetError?>((_) => null, onError: (Object e) => e as NetError);

  test('a 511 to our name is tried once more with the player name, which is then kept', () async {
    expect(await Net.json('$base/player_api.php'), {'ok': true});
    expect(seen, [startsWith('FzyTV/'), Net.fallbackUserAgent]);
    expect(Net.useFallback, isTrue);
  });

  test('internet open, server says 511 to both names: the server refused, VPN or provider', () async {
    final e = await fail(Net.json('$base/always511'));
    expect(e?.code, 511);
    expect(e?.message, NetError.msg511Server);
    expect(seen, hasLength(2), reason: 'only one retry');
    expect(Net.useFallback, isFalse);
  });

  test('the network itself wants a sign-in (check redirected): tell the viewer to sign in', () async {
    portal = 302;
    final e = await fail(Net.json('$base/always511'));
    expect(e?.message, NetError.msg511Network);
    portal = 511;
    expect((await fail(Net.bytes('$base/always511')))?.message, NetError.msg511Network);
  });

  test('check cannot run: one message that covers both causes', () async {
    Net.connectivityCheckUrl = 'http://127.0.0.1:1/generate_204';
    final e = await fail(Net.json('$base/always511'));
    expect(e?.message, NetError.httpMessage(511));
    expect(e?.message, contains('511'));
  });

  test('players: a stream refused with 511 switches name, or says why it cannot play', () async {
    expect(await Net.tryOtherUserAgent('$base/live/1.ts'), isTrue);
    expect(Net.useFallback, isTrue);

    NetError? told;
    expect(await Net.tryOtherUserAgent('$base/always511', onRefused: (e) => told = e), isFalse);
    expect(told?.code, 511);
    expect(told?.message, NetError.msg511Server);
  });

  test('home greeting shows a 511 in red with what to do', () {
    final s = ConnStatus.make(xtream: true, httpError: 511)!;
    expect(s.tone, ConnTone.denied);
    expect(s.text, contains('511'));
    expect(s.hint, isNotNull);
  });
}
