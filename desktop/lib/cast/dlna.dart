import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

/// A DLNA / UPnP TV (media renderer) found on the Wi-Fi.
class DlnaDevice {
  const DlnaDevice({required this.id, required this.name, required this.controlUrl, this.manufacturer = ''});

  /// The device's UDN (unique id).
  final String id;
  final String name;
  final String manufacturer;

  /// The AVTransport service's control URL (absolute).
  final String controlUrl;
}

const _avTransport = 'urn:schemas-upnp-org:service:AVTransport:1';

/// Parses an SSDP reply / NOTIFY into its headers (lower-case names).
Map<String, String> parseSsdp(String message) {
  final out = <String, String>{};
  for (final line in const LineSplitter().convert(message).skip(1)) {
    final i = line.indexOf(':');
    if (i <= 0) continue;
    out[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
  }
  return out;
}

/// Reads a UPnP device description; returns the renderer, or null when it has no AVTransport service.
DlnaDevice? parseDescription(String xmlText, String descriptionUrl) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } catch (_) {
    return null;
  }
  String text(XmlElement e, String name) => e.findElements(name).firstOrNull?.innerText.trim() ?? '';
  final base = doc.rootElement.findElements('URLBase').firstOrNull?.innerText.trim();
  final baseUri = Uri.parse(base != null && base.isNotEmpty ? base : descriptionUrl);
  // The AVTransport service may sit on the root device or an embedded one.
  for (final device in doc.findAllElements('device')) {
    for (final s in device.findElements('serviceList').expand((l) => l.findElements('service'))) {
      if (!text(s, 'serviceType').startsWith('urn:schemas-upnp-org:service:AVTransport:')) continue;
      final ctrl = text(s, 'controlURL');
      if (ctrl.isEmpty) continue;
      final udn = text(device, 'UDN');
      final name = text(device, 'friendlyName');
      return DlnaDevice(
        id: udn.isEmpty ? descriptionUrl : udn,
        name: name.isEmpty ? baseUri.host : name,
        manufacturer: text(device, 'manufacturer'),
        controlUrl: baseUri.resolve(ctrl).toString(),
      );
    }
  }
  return null;
}

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll('"', '&quot;');

/// DIDL-Lite metadata for SetAVTransportURI (Samsung and LG refuse an empty one).
String didlLite({required String url, required String title, required String contentType, required bool live}) {
  final flags = live ? 'DLNA.ORG_OP=00;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000' : 'DLNA.ORG_OP=01;DLNA.ORG_CI=0';
  return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="0" parentID="-1" restricted="1"><dc:title>${_esc(title)}</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '<res protocolInfo="http-get:*:$contentType:$flags">${_esc(url)}</res></item></DIDL-Lite>';
}

/// A SOAP envelope for an AVTransport [action].
String soapEnvelope(String action, Map<String, String> args) {
  final body = args.entries.map((e) => '<${e.key}>${_esc(e.value)}</${e.key}>').join();
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:$action xmlns:u="$_avTransport">$body</u:$action></s:Body></s:Envelope>';
}

/// Finds renderers with SSDP and drives them with AVTransport SOAP calls.
class DlnaClient {
  DlnaClient({HttpClient? client}) : _http = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 5));
  final HttpClient _http;

  /// Searches for [timeout]; each renderer is reported once to [onFound].
  /// [target] / [port] default to the SSDP multicast group; tests aim at a renderer on loopback.
  Future<void> discover(void Function(DlnaDevice) onFound,
      {Duration timeout = const Duration(seconds: 5), InternetAddress? target, int port = 1900}) async {
    final seen = <String>{};
    final pending = <Future>[];
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      return;
    }
    socket.broadcastEnabled = true;
    final group = target ?? InternetAddress('239.255.255.250');
    List<int> search(String st) => utf8.encode('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\n'
        'MX: 2\r\nST: $st\r\nUSER-AGENT: Android/1 UPnP/1.1 FzyTV/1\r\n\r\n');
    final sub = socket.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d == null) return;
      final h = parseSsdp(utf8.decode(d.data, allowMalformed: true));
      final loc = h['location'];
      if (loc == null || !seen.add(loc)) return;
      pending.add(_describe(loc).then((dev) {
        if (dev != null && seen.add('udn:${dev.id}')) onFound(dev);
      }));
    });
    for (var i = 0; i < 3; i++) {
      for (final st in const [_avTransport, 'urn:schemas-upnp-org:device:MediaRenderer:1']) {
        try {
          socket.send(search(st), group, port);
        } catch (_) {}
      }
      await Future<void>.delayed(timeout ~/ 3);
    }
    await sub.cancel();
    socket.close();
    await Future.wait(pending).timeout(const Duration(seconds: 4), onTimeout: () => []);
  }

  Future<DlnaDevice?> _describe(String location) async {
    try {
      final r = await _http.getUrl(Uri.parse(location)).timeout(const Duration(seconds: 4));
      final res = await r.close().timeout(const Duration(seconds: 4));
      final body = await utf8.decodeStream(res).timeout(const Duration(seconds: 4));
      return parseDescription(body, location);
    } catch (_) {
      return null;
    }
  }

  Future<void> _call(DlnaDevice d, String action, Map<String, String> args) async {
    final r = await _http.postUrl(Uri.parse(d.controlUrl)).timeout(const Duration(seconds: 6));
    r.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"')
      ..set('SOAPAction', '"$_avTransport#$action"');
    r.add(utf8.encode(soapEnvelope(action, {'InstanceID': '0', ...args})));
    final res = await r.close().timeout(const Duration(seconds: 8));
    final body = await utf8.decodeStream(res);
    if (res.statusCode >= 300) {
      final code = RegExp(r'<errorDescription>([^<]*)').firstMatch(body)?.group(1) ?? 'HTTP ${res.statusCode}';
      throw DlnaException('$action: $code');
    }
  }

  /// Sends [url] to the TV and starts playback.
  Future<void> load(DlnaDevice d, {required String url, required String title, required String contentType, required bool live}) async {
    try {
      await _call(d, 'Stop', {});
    } catch (_) {} // nothing was playing
    await _call(d, 'SetAVTransportURI', {
      'CurrentURI': url,
      'CurrentURIMetaData': didlLite(url: url, title: title, contentType: contentType, live: live),
    });
    await _call(d, 'Play', {'Speed': '1'});
  }

  Future<void> play(DlnaDevice d) => _call(d, 'Play', {'Speed': '1'});
  Future<void> pause(DlnaDevice d) => _call(d, 'Pause', {});
  Future<void> stop(DlnaDevice d) => _call(d, 'Stop', {});
}

class DlnaException implements Exception {
  DlnaException(this.message);
  final String message;
  @override
  String toString() => message;
}
