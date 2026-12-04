import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/cast/cast_proxy.dart';
import 'package:fzytv/cast/dlna.dart';
import 'package:fzytv/cast/dlna_renderer.dart';
import 'package:fzytv/core/net.dart';

/// Stands in for the player: records what the phone asked.
class FakeTarget implements RendererTarget {
  final calls = <String>[];
  ReceivedMedia? media;
  String? from;
  @override
  bool playing = false;
  @override
  bool open = false;
  @override
  double position = 0, duration = 0;
  @override
  int volume = 70;

  @override
  void load(ReceivedMedia m, String f) {
    calls.add('load');
    media = m;
    from = f;
  }

  @override
  void play() {
    calls.add('play');
    open = playing = true;
  }

  @override
  void pause() {
    calls.add('pause');
    playing = false;
  }

  @override
  void stop() {
    calls.add('stop');
    open = playing = false;
  }

  @override
  void seek(double s) => calls.add('seek:$s');

  @override
  void setVolume(int v) {
    calls.add('volume:$v');
    volume = v;
  }
}

const _udn = 'uuid:11111111-2222-3333-4444-555555555555';
const _info = RendererInfo(udn: _udn, name: 'FzyTV - Tab S9', location: 'http://192.168.1.20:49494/description.xml');

String _search(String st, {String man = '"ssdp:discover"'}) =>
    'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: $man\r\nMX: 2\r\nST: $st\r\n\r\n';

Future<(int, String)> _soap(String url, String service, String action, Map<String, String> args) async {
  final c = HttpClient();
  try {
    final r = await c.postUrl(Uri.parse(url));
    r.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"')
      ..set('SOAPAction', '"$service#$action"');
    final body = soapEnvelope(action, {'InstanceID': '0', ...args}).replaceAll(avTransportType, service);
    r.add(utf8.encode(body));
    final res = await r.close();
    return (res.statusCode, await utf8.decodeStream(res));
  } finally {
    c.close(force: true);
  }
}

void main() {
  group('SSDP', () {
    test('answers M-SEARCH for every type it is, and only those', () {
      final all = ssdpSearchReplies(_search('ssdp:all'), _info);
      expect(all, hasLength(6));
      for (final r in all) {
        expect(r, startsWith('HTTP/1.1 200 OK\r\n'));
        expect(r, endsWith('\r\n\r\n'));
        final h = parseSsdp(r);
        expect(h['location'], _info.location);
        expect(h['usn'], startsWith(_udn));
        expect(h.containsKey('ext'), isTrue);
      }

      final mr = ssdpSearchReplies(_search(mediaRendererType), _info);
      expect(mr, hasLength(1));
      expect(parseSsdp(mr.single)['st'], mediaRendererType);
      expect(parseSsdp(mr.single)['usn'], '$_udn::$mediaRendererType');

      // The phone's own search asks for AVTransport.
      expect(parseSsdp(ssdpSearchReplies(_search(avTransportType), _info).single)['st'], avTransportType);
      expect(parseSsdp(ssdpSearchReplies(_search(_udn), _info).single)['usn'], _udn);

      expect(ssdpSearchReplies(_search('urn:schemas-upnp-org:device:MediaServer:1'), _info), isEmpty);
      expect(ssdpSearchReplies(_search('ssdp:all', man: 'nope'), _info), isEmpty);
      expect(ssdpSearchReplies('NOTIFY * HTTP/1.1\r\nNT: upnp:rootdevice\r\n\r\n', _info), isEmpty);
    });

    test('NOTIFY alive carries the location, byebye does not', () {
      final alive = ssdpNotify(_info, alive: true);
      expect(alive, hasLength(6));
      expect(parseSsdp(alive.first)['nts'], 'ssdp:alive');
      expect(parseSsdp(alive.first)['location'], _info.location);
      final bye = ssdpNotify(_info, alive: false);
      expect(parseSsdp(bye.first)['nts'], 'ssdp:byebye');
      expect(parseSsdp(bye.first).containsKey('location'), isFalse);
    });
  });

  group('description and SOAP', () {
    test('the description is a renderer the phone client accepts', () {
      final xml = rendererDescription(const RendererInfo(udn: _udn, name: 'FzyTV - Tab <S9> & co', location: 'http://192.168.1.20:49494/description.xml'));
      final d = parseDescription(xml, 'http://192.168.1.20:49494/description.xml')!;
      expect(d.name, 'FzyTV - Tab <S9> & co');
      expect(d.id, _udn);
      expect(d.manufacturer, 'FzyTV');
      expect(d.controlUrl, 'http://192.168.1.20:49494/AVTransport/control');
      for (final t in [renderingControlType, connectionManagerType, mediaRendererType]) {
        expect(xml, contains(t));
      }
    });

    test('reads the phone client\'s SOAP envelope', () {
      final meta = didlLite(url: 'http://p/a?x=1&y=2', title: 'Match', contentType: 'video/mp2t', live: true);
      final call = parseSoapCall(soapEnvelope('SetAVTransportURI', {'InstanceID': '0', 'CurrentURI': 'http://p/a?x=1&y=2', 'CurrentURIMetaData': meta}))!;
      expect(call.action, 'SetAVTransportURI');
      expect(call.args['CurrentURI'], 'http://p/a?x=1&y=2');
      expect(call.args['CurrentURIMetaData'], meta);
      expect(parseSoapCall('not xml'), isNull);
    });

    test('live or not, from the DIDL-Lite metadata', () {
      final live = ReceivedMedia.from('http://p/t/abc/123.ts', didlLite(url: 'u', title: 'beIN 1', contentType: 'video/mp2t', live: true));
      expect(live.live, isTrue);
      expect(live.title, 'beIN 1');
      final vod = ReceivedMedia.from('http://p/t/abc/9.mp4', didlLite(url: 'u', title: 'Film', contentType: 'video/mp4', live: false));
      expect(vod.live, isFalse);
      expect(vod.title, 'Film');
      // No metadata at all (some DLNA apps): a .m3u8 with no duration is live, the title comes from the file name.
      final bare = ReceivedMedia.from('http://h/x/chan%201.m3u8', '');
      expect(bare.live, isTrue);
      expect(bare.title, 'chan 1');
    });

    test('transport state follows the target', () {
      final t = FakeTarget();
      final r = DlnaRenderer(udn: _udn, name: 'x', target: t);
      String state() => r.handleAction('AVTransport', const SoapCall('GetTransportInfo', {}))!['CurrentTransportState']!;
      expect(state(), 'NO_MEDIA_PRESENT');
      r.handleAction('AVTransport', const SoapCall('SetAVTransportURI', {'CurrentURI': 'http://p/1.mp4', 'CurrentURIMetaData': ''}));
      expect(state(), 'STOPPED');
      r.handleAction('AVTransport', const SoapCall('Play', {'Speed': '1'}));
      expect(state(), 'PLAYING');
      r.handleAction('AVTransport', const SoapCall('Pause', {}));
      expect(state(), 'PAUSED_PLAYBACK');
      r.handleAction('AVTransport', const SoapCall('Seek', {'Unit': 'REL_TIME', 'Target': '0:01:30'}));
      expect(t.calls, contains('seek:90.0'));
      r.handleAction('RenderingControl', const SoapCall('SetVolume', {'DesiredVolume': '150'}));
      expect(t.volume, 100);
      expect(r.handleAction('ConnectionManager', const SoapCall('GetProtocolInfo', {}))!['Sink'], contains('video/mp2t'));
      expect(r.handleAction('AVTransport', const SoapCall('Bogus', {})), isNull);
    });
  });

  group('loopback: phone -> receiver', () {
    test('the phone finds the receiver over SSDP, sends a stream, pauses and stops it', () async {
      final t = FakeTarget();
      final r = DlnaRenderer(udn: _udn, name: 'FzyTV - Tab', target: t, ssdpPort: 0);
      expect(await r.start('127.0.0.1'), isTrue);
      addTearDown(r.stop);
      expect(r.ssdpBoundPort, isNotNull);

      final found = <DlnaDevice>[];
      await DlnaClient().discover(found.add, timeout: const Duration(milliseconds: 900), target: InternetAddress.loopbackIPv4, port: r.ssdpBoundPort!);
      expect(found, hasLength(1));
      final dev = found.single;
      expect(dev.name, 'FzyTV - Tab');
      expect(dev.manufacturer, 'FzyTV');

      final client = DlnaClient();
      await client.load(dev, url: 'http://127.0.0.1:1/tok/abc/123.ts', title: 'Al Hilal - Al Nassr', contentType: 'video/mp2t', live: true);
      expect(t.calls, ['load', 'play']); // the opening Stop had nothing to stop
      expect(t.media!.url, 'http://127.0.0.1:1/tok/abc/123.ts');
      expect(t.media!.title, 'Al Hilal - Al Nassr');
      expect(t.media!.live, isTrue);
      expect(t.from, '127.0.0.1');

      final (code, body) = await _soap(dev.controlUrl, avTransportType, 'GetTransportInfo', {});
      expect(code, 200);
      expect(body, contains('<CurrentTransportState>PLAYING</CurrentTransportState>'));

      await client.pause(dev);
      expect(t.playing, isFalse);
      await client.play(dev);
      expect(t.playing, isTrue);
      await client.stop(dev);
      expect(t.calls.last, 'stop');
      expect(t.open, isFalse);

      // Unknown actions get a UPnP fault; RenderingControl answers on its own URL.
      final (bad, fault) = await _soap(dev.controlUrl, avTransportType, 'Record', {});
      expect(bad, 500);
      expect(fault, contains('<errorCode>401</errorCode>'));
      final rc = dev.controlUrl.replaceFirst('AVTransport', 'RenderingControl');
      final (vc, vol) = await _soap(rc, renderingControlType, 'GetVolume', {'Channel': 'Master'});
      expect(vc, 200);
      expect(vol, contains('<CurrentVolume>70</CurrentVolume>'));
    });

    test('the URL the receiver gets is the phone relay, which still sends the player User-Agent', () async {
      final seen = <String?>[];
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((q) async {
        seen.add(q.headers.value(HttpHeaders.userAgentHeader));
        q.response.headers.contentType = ContentType('video', 'mp2t');
        q.response.add(List.filled(1880, 0x47));
        await q.response.close();
      });

      final proxy = CastProxy();
      expect(await proxy.start('127.0.0.1'), isTrue);
      addTearDown(proxy.stop);

      final t = FakeTarget();
      final r = DlnaRenderer(udn: _udn, name: 'FzyTV - Tab', target: t, ssdpPort: 0);
      await r.start('127.0.0.1');
      addTearDown(r.stop);
      final dev = parseDescription(rendererDescription(r.info), r.info.location)!;
      final sendUrl = proxy.wrap('http://127.0.0.1:${upstream.port}/live/u/p/42.ts');
      await DlnaClient().load(dev, url: sendUrl, title: 'Live', contentType: 'video/mp2t', live: true);
      expect(t.media!.url, sendUrl);

      // What the tablet's player does with it: a plain GET, no special headers.
      final c = HttpClient()..userAgent = 'tablet-player';
      final res = await (await c.getUrl(Uri.parse(t.media!.url))).close();
      final bytes = await res.fold<int>(0, (n, b) => n + b.length);
      c.close(force: true);
      expect(res.statusCode, 200);
      expect(bytes, 1880);
      expect(seen, [userAgent]);
    });
  });
}
