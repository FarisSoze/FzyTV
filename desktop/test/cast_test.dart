import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/cast/cast_media.dart';
import 'package:fzytv/cast/cast_proxy.dart';
import 'package:fzytv/cast/dlna.dart';
import 'package:fzytv/core/net.dart';

void main() {
  group('cast media', () {
    test('Xtream live .ts becomes .m3u8 for Chromecast only', () {
      const ts = 'http://h:8080/live/u/p/123.ts';
      expect(xtreamLiveAsHls(ts), 'http://h:8080/live/u/p/123.m3u8');
      expect(xtreamLiveAsHls('http://h/movie/u/p/9.mp4'), 'http://h/movie/u/p/9.mp4');
      expect(xtreamLiveAsHls('http://h/other/123.ts'), 'http://h/other/123.ts');
      final cc = CastMedia.of(ts, title: 't', live: true, kind: CastKind.chromecast);
      expect(cc.url, endsWith('.m3u8'));
      expect(cc.contentType, 'application/x-mpegURL');
      expect(cc.supportedBy(CastKind.chromecast), isTrue);
      final dlna = CastMedia.of(ts, title: 't', live: true, kind: CastKind.dlna);
      expect(dlna.url, ts);
      expect(dlna.contentType, 'video/mp2t');
    });

    test('formats Chromecast cannot play get a clear message', () {
      final mkv = CastMedia.of('http://h/movie/u/p/1.mkv', title: 't', live: false, kind: CastKind.chromecast);
      expect(mkv.supportedBy(CastKind.chromecast), isFalse);
      expect(mkv.unsupportedReason(CastKind.chromecast), contains('MKV'.toLowerCase()));
      expect(mkv.supportedBy(CastKind.dlna), isTrue);
      final ts = CastMedia.of('http://h/stream.ts', title: 't', live: true, kind: CastKind.chromecast);
      expect(ts.supportedBy(CastKind.chromecast), isFalse);
      expect(CastMedia.of('http://h/movie/u/p/1.mp4', title: 't', live: false, kind: CastKind.chromecast).supportedBy(CastKind.chromecast), isTrue);
    });

    test('content types', () {
      expect(contentTypeFor('http://h/a.m3u8?x=1'), 'application/x-mpegURL');
      expect(contentTypeFor('http://h/a.MP4'), 'video/mp4');
      expect(contentTypeFor('http://h/live/u/p/1'), 'video/mp2t');
    });
  });

  group('cast proxy', () {
    test('proxied url round-trips and keeps the extension', () {
      const up = 'http://iptv.example:8080/live/u/p/123.m3u8?token=a b';
      final p = CastProxy.proxiedUrl('http://10.0.0.2:5000/tok/', up);
      expect(p, endsWith('/123.m3u8'));
      final path = Uri.parse(p).path;
      expect(CastProxy.upstreamFromPath(path, 'tok'), up);
      expect(CastProxy.upstreamFromPath(path, 'other'), isNull);
      expect(CastProxy.upstreamFromPath('/tok/${base64Url.encode(utf8.encode('file:///etc/passwd'))}/x', 'tok'), isNull);
    });

    test('playlist rewrite covers segments, keys and relative paths', () {
      const body = '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXTINF:6,\nseg1.ts\n#EXTINF:6,\nhttp://cdn/x/seg2.ts\n';
      final out = CastProxy.rewritePlaylist(body, 'http://h/hls/a/index.m3u8', (u) => 'P($u)');
      expect(out, contains('URI="P(http://h/hls/a/key.bin)"'));
      expect(out, contains('P(http://h/hls/a/seg1.ts)'));
      expect(out, contains('P(http://cdn/x/seg2.ts)'));
      expect(out, contains('#EXTINF:6,'));
    });

    test('relays with the player User-Agent, adds CORS and rewrites HLS', () async {
      final seen = <String?>[];
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((r) async {
        seen.add(r.headers.value(HttpHeaders.userAgentHeader));
        if (r.uri.path.endsWith('.m3u8')) {
          r.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          r.response.write('#EXTM3U\n#EXTINF:6,\nseg1.ts\n');
        } else {
          r.response.headers.contentType = ContentType('video', 'mp2t');
          r.response.add(List.filled(1000, 7));
        }
        await r.response.close();
      });
      final proxy = CastProxy();
      expect(await proxy.start('127.0.0.1'), isTrue);
      final client = HttpClient();
      try {
        final pl = await (await client.getUrl(Uri.parse(proxy.wrap('http://127.0.0.1:${upstream.port}/live/index.m3u8')))).close();
        expect(pl.statusCode, 200);
        expect(pl.headers.value('access-control-allow-origin'), '*');
        final text = await utf8.decodeStream(pl);
        final seg = text.split('\n').firstWhere((l) => l.startsWith('http'));
        expect(seg, startsWith(proxy.base!));
        final s = await (await client.getUrl(Uri.parse(seg))).close();
        expect(s.statusCode, 200);
        expect(s.headers.contentType?.mimeType, 'video/mp2t');
        expect((await s.fold<int>(0, (n, c) => n + c.length)), 1000);
        expect(seen, everyElement(userAgent));
        final bad = await (await client.getUrl(Uri.parse('${proxy.base}../nope/x'))).close();
        expect(bad.statusCode, 404);
        await bad.drain<void>();
      } finally {
        client.close(force: true);
        await proxy.stop();
        await upstream.close(force: true);
      }
    });
  });

  group('dlna', () {
    test('parses SSDP replies', () {
      final h = parseSsdp('HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.5:9197/dmr\r\nST: urn:schemas-upnp-org:service:AVTransport:1\r\n\r\n');
      expect(h['location'], 'http://192.168.1.5:9197/dmr');
    });

    test('finds AVTransport in an embedded device and resolves its control URL', () {
      const xml = '''<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device>
<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType><friendlyName>[TV] Samsung Q60</friendlyName>
<manufacturer>Samsung Electronics</manufacturer><UDN>uuid:abc</UDN><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>upnp/control/AVTransport1</controlURL></service>
</serviceList></device></root>''';
      final d = parseDescription(xml, 'http://192.168.1.5:9197/dmr')!;
      expect(d.name, '[TV] Samsung Q60');
      expect(d.id, 'uuid:abc');
      expect(d.controlUrl, 'http://192.168.1.5:9197/upnp/control/AVTransport1');
      expect(parseDescription('<root><device><friendlyName>NAS</friendlyName></device></root>', 'http://x/'), isNull);
    });

    test('sends Stop, SetAVTransportURI with escaped metadata, then Play', () async {
      final actions = <String>[];
      String? setBody;
      final tv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      tv.listen((r) async {
        final a = r.headers.value('soapaction')!;
        actions.add(a.split('#').last.replaceAll('"', ''));
        final body = await utf8.decodeStream(r);
        if (a.contains('SetAVTransportURI')) setBody = body;
        r.response.write('<ok/>');
        await r.response.close();
      });
      final d = DlnaDevice(id: 'x', name: 'TV', controlUrl: 'http://127.0.0.1:${tv.port}/ctl');
      await DlnaClient().load(d, url: 'http://10.0.0.2:5/t/a?x=1&y=2', title: 'Match <Live>', contentType: 'video/mp2t', live: true);
      await tv.close(force: true);
      expect(actions, ['Stop', 'SetAVTransportURI', 'Play']);
      expect(setBody, contains('<CurrentURI>http://10.0.0.2:5/t/a?x=1&amp;y=2</CurrentURI>'));
      // The DIDL-Lite is itself escaped inside the SOAP body.
      expect(setBody, contains('&lt;DIDL-Lite'));
      expect(setBody, contains('http-get:*:video/mp2t:'));
      expect(setBody, isNot(contains('<Live>')));
    });

    test('a refused action raises with the TV error', () async {
      final tv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      tv.listen((r) async {
        await r.drain<void>();
        r.response.statusCode = 500;
        r.response.write('<errorCode>714</errorCode><errorDescription>Illegal MIME-type</errorDescription>');
        await r.response.close();
      });
      final d = DlnaDevice(id: 'x', name: 'TV', controlUrl: 'http://127.0.0.1:${tv.port}/ctl');
      await expectLater(DlnaClient().play(d), throwsA(isA<DlnaException>().having((e) => e.message, 'message', contains('Illegal MIME-type'))));
      await tv.close(force: true);
    });
  });
}
