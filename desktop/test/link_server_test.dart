import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/core/net.dart';
import 'package:fzytv/core/platform.dart';
import 'package:fzytv/services/link_server.dart';
import 'package:fzytv/services/store.dart';
import 'package:fzytv/services/watch_progress.dart';

void main() {
  late Directory dir;
  late LinkServer server;
  late String base;
  final client = HttpClient();
  Account? added;
  var restored = 0;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('fzytv-link-test-');
    AppStore.shared.dataDir = dir;
    WatchProgress.shared.load(dir);
    AppStore.shared.accounts = [];
    AppStore.shared.activeId = null;
    added = null;
    restored = 0;
    server = LinkServer(onAccount: (a) => added = a, onRestore: () => restored++, reloadLibrary: false);
    base = (await server.start(host: '127.0.0.1'))!;
  });

  tearDown(() async {
    debugTizen = null;
    Net.diagnosticFile = null;
    Net.diagnostics.clear();
    await server.stop();
    await Future<void>.delayed(const Duration(milliseconds: 300)); // let the delayed save finish
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<(int, String)> req(String method, String url, [String? body]) async {
    final r = await client.openUrl(method, Uri.parse(url));
    r.followRedirects = false;
    if (body != null) {
      r.headers.contentType = ContentType.json;
      r.write(body);
    }
    final res = await r.close();
    return (res.statusCode, await res.transform(utf8.decoder).join());
  }

  test('address carries a random token and only the token path answers', () async {
    expect(base, matches(RegExp(r'^http://127\.0\.0\.1:868\d/[0-9a-f]{24}/$')));
    final root = base.substring(0, base.indexOf('/', 8));
    expect((await req('GET', '$root/')).$1, 404);
    expect((await req('GET', '$root/api/backup')).$1, 404);
    expect((await req('GET', '$root/0123456789abcdef01234567/api/backup')).$1, 404);
    final page = await req('GET', base);
    expect(page.$1, 200);
    expect(page.$2, contains('إضافة اشتراك'));
    expect((await req('GET', base.substring(0, base.length - 1))).$1, 302);
  });

  test('phone adds a subscription', () async {
    final body = jsonEncode({'kind': 'xtream', 'name': 'Home', 'server': 'http://example.invalid:8080/', 'username': 'u', 'password': 'p'});
    final r = await req('POST', '${base}api/account', body);
    expect(r.$1, 200);
    expect(AppStore.shared.accounts.single.server, 'http://example.invalid:8080');
    expect(AppStore.shared.activeId, AppStore.shared.accounts.single.id);
    expect(added?.name, 'Home');

    final bad = await req('POST', '${base}api/account', jsonEncode({'kind': 'xtream', 'server': 'http://example.invalid'}));
    expect(bad.$1, 400);
    expect((await req('POST', '${base}api/account', 'not json')).$1, 400);
    expect(AppStore.shared.accounts, hasLength(1));
  });

  test('backup downloads and restores in the shared format', () async {
    AppStore.shared.accounts = [Account(id: 'a1', name: 'One', kind: AccountKind.m3u, server: 'https://example.invalid/list')];
    AppStore.shared.activeId = 'a1';
    AppStore.shared.favorites = ['a1|ch1'];
    final down = await req('GET', '${base}api/backup');
    expect(down.$1, 200);
    final j = jsonDecode(down.$2) as Map<String, dynamic>;
    expect(j['backupVersion'], 2);
    expect((j['accounts'] as List).single['id'], 'a1');

    AppStore.shared.accounts = [];
    AppStore.shared.favorites = [];
    final up = await req('POST', '${base}api/restore', down.$2);
    expect(up.$1, 200);
    expect(restored, 1);
    expect(AppStore.shared.accounts.single.name, 'One');
    expect(AppStore.shared.favorites, ['a1|ch1']);

    expect((await req('POST', '${base}api/restore', '{"nope":1}')).$1, 400);
    expect(restored, 1);
  });

  test('only home-network addresses count as private', () {
    for (final ip in ['10.0.0.5', '172.16.1.1', '172.31.255.1', '192.168.1.20', '127.0.0.1', '169.254.3.3']) {
      expect(LinkServer.isPrivate(InternetAddress(ip)), isTrue, reason: ip);
    }
    for (final ip in ['8.8.8.8', '172.32.0.1', '100.64.0.1', '1.1.1.1']) {
      expect(LinkServer.isPrivate(InternetAddress(ip)), isFalse, reason: ip);
    }
  });

  test('server stops and frees the port', () async {
    await server.stop();
    expect(server.address, isNull);
    await expectLater(req('GET', base), throwsA(isA<SocketException>()));
  });

  test('diagnostic export is token protected and Samsung only', () async {
    debugTizen = true;
    Net.appVersion = '1.3.3';
    Net.recordDiagnostic('GET ${Net.redactUrl('http://user:secret@example.com/live/user/secret/1.ts?token=secret')} status=511');
    final exported = await req('GET', '${base}api/diagnostics');
    expect(exported.$1, 200);
    expect(exported.$2, contains('version=1.3.3'));
    expect(exported.$2, contains('status=511'));
    expect(exported.$2, isNot(contains('secret')));
    debugTizen = false;
    expect((await req('GET', '${base}api/diagnostics')).$1, 404);
  });

  test('diagnostic text masks URL credentials and named secrets', () {
    final url = Net.redactUrl('http://name:secret@example.com/live/name/secret/1.ts?token=secret');
    expect(url, contains('example.com'));
    expect(url, isNot(contains('secret')));
    expect(url, isNot(contains('name')));
    final error = Net.redactText('SocketException: http://example.com/player_api.php?username=name&password=secret token=secret');
    expect(error, isNot(contains('secret')));
    expect(error, isNot(contains('name')));
  });

  test('diagnostic ring keeps only the latest 100 events', () {
    debugTizen = true;
    Net.diagnostics.clear();
    for (var i = 0; i < 105; i++) {
      Net.recordDiagnostic('event $i');
    }
    expect(Net.diagnostics, hasLength(100));
    expect(Net.diagnostics.first, contains('event 5'));
    expect(Net.diagnostics.last, contains('event 104'));
  });
}
