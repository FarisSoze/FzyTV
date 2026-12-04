/// The receiving side of DLNA: FzyTV advertises itself on the Wi-Fi as a UPnP MediaRenderer so a phone
/// (FzyTV's own cast sheet, or any DLNA app) can send it a stream. SSDP, the device description and the
/// AVTransport / RenderingControl / ConnectionManager SOAP calls live here; what to do with a received URL is
/// the [RendererTarget]'s job (ReceiverService on Android). Tested end to end in test/cast_receiver_test.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:xml/xml.dart';

const avTransportType = 'urn:schemas-upnp-org:service:AVTransport:1';
const renderingControlType = 'urn:schemas-upnp-org:service:RenderingControl:1';
const connectionManagerType = 'urn:schemas-upnp-org:service:ConnectionManager:1';
const mediaRendererType = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const ssdpGroup = '239.255.255.250';

/// Who this renderer is: its UDN (`uuid:...`), shown name and where its description is served.
class RendererInfo {
  const RendererInfo({required this.udn, required this.name, required this.location, this.server = 'Android/1 UPnP/1.0 FzyTV/1'});
  final String udn, name, location, server;

  /// Every type announced over SSDP (NT / ST values).
  List<String> get types => ['upnp:rootdevice', udn, mediaRendererType, avTransportType, renderingControlType, connectionManagerType];

  String usn(String type) => type == udn ? udn : '$udn::$type';
}

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll('"', '&quot;');

String _httpDate(DateTime t) => HttpDate.format(t.toUtc());

/// Replies to one SSDP datagram: one per matching type for an M-SEARCH, none for anything else.
List<String> ssdpSearchReplies(String message, RendererInfo info, {DateTime? now}) {
  final first = const LineSplitter().convert(message).firstOrNull?.trim().toUpperCase() ?? '';
  if (!first.startsWith('M-SEARCH')) return const [];
  final h = <String, String>{};
  for (final line in const LineSplitter().convert(message).skip(1)) {
    final i = line.indexOf(':');
    if (i > 0) h[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
  }
  if ((h['man'] ?? '').replaceAll('"', '') != 'ssdp:discover') return const [];
  final st = h['st'] ?? '';
  final matches = st == 'ssdp:all' ? info.types : info.types.where((t) => t == st).toList();
  final date = _httpDate(now ?? DateTime.now());
  return [
    for (final t in matches)
      'HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nDATE: $date\r\nEXT:\r\nLOCATION: ${info.location}\r\n'
          'SERVER: ${info.server}\r\nST: $t\r\nUSN: ${info.usn(t)}\r\nContent-Length: 0\r\n\r\n',
  ];
}

/// The SSDP NOTIFY datagrams announcing (alive) or withdrawing (byebye) every type.
List<String> ssdpNotify(RendererInfo info, {required bool alive}) => [
      for (final t in info.types)
        'NOTIFY * HTTP/1.1\r\nHOST: $ssdpGroup:1900\r\nNT: $t\r\nNTS: ssdp:${alive ? 'alive' : 'byebye'}\r\nUSN: ${info.usn(t)}\r\n'
            '${alive ? 'CACHE-CONTROL: max-age=1800\r\nLOCATION: ${info.location}\r\nSERVER: ${info.server}\r\n' : ''}\r\n',
    ];

/// The UPnP device description served at [RendererInfo.location].
String rendererDescription(RendererInfo info, {String manufacturer = 'FzyTV', String model = 'FzyTV'}) {
  String service(String type, String id, String path) => '<service><serviceType>$type</serviceType>'
      '<serviceId>urn:upnp-org:serviceId:$id</serviceId><SCPDURL>/$path/scpd.xml</SCPDURL>'
      '<controlURL>/$path/control</controlURL><eventSubURL>/$path/event</eventSubURL></service>';
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<root xmlns="urn:schemas-upnp-org:device-1-0" xmlns:dlna="urn:schemas-dlna-org:device-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '<device><deviceType>$mediaRendererType</deviceType><friendlyName>${_esc(info.name)}</friendlyName>'
      '<manufacturer>${_esc(manufacturer)}</manufacturer><modelName>${_esc(model)}</modelName>'
      '<modelDescription>FzyTV receiver</modelDescription><UDN>${_esc(info.udn)}</UDN>'
      '<dlna:X_DLNADOC>DMR-1.50</dlna:X_DLNADOC>'
      '<serviceList>'
      '${service(avTransportType, 'AVTransport', 'AVTransport')}'
      '${service(renderingControlType, 'RenderingControl', 'RenderingControl')}'
      '${service(connectionManagerType, 'ConnectionManager', 'ConnectionManager')}'
      '</serviceList></device></root>';
}

/// A minimal service description (SCPD): the actions this renderer answers, so control points that read it are happy.
String _scpd(List<String> actions) => '<?xml version="1.0" encoding="utf-8"?>'
    '<scpd xmlns="urn:schemas-upnp-org:service-1-0"><specVersion><major>1</major><minor>0</minor></specVersion>'
    '<actionList>${actions.map((a) => '<action><name>$a</name></action>').join()}</actionList>'
    '<serviceStateTable/></scpd>';

const _actions = {
  'AVTransport': [
    'SetAVTransportURI', 'Play', 'Pause', 'Stop', 'Seek', 'GetTransportInfo', 'GetPositionInfo', 'GetMediaInfo',
    'GetTransportSettings', 'GetDeviceCapabilities', 'GetCurrentTransportActions',
  ],
  'RenderingControl': ['GetVolume', 'SetVolume', 'GetMute', 'SetMute'],
  'ConnectionManager': ['GetProtocolInfo', 'GetCurrentConnectionIDs', 'GetCurrentConnectionInfo'],
};

/// One parsed SOAP call: the action name and its arguments by element name.
class SoapCall {
  const SoapCall(this.action, this.args);
  final String action;
  final Map<String, String> args;
}

/// Reads a SOAP request body; null when it is not one.
SoapCall? parseSoapCall(String body) {
  try {
    final doc = XmlDocument.parse(body);
    final bodyEl = doc.descendantElements.where((e) => e.localName == 'Body').firstOrNull;
    final call = bodyEl?.childElements.firstOrNull;
    if (call == null) return null;
    return SoapCall(call.localName, {for (final a in call.childElements) a.localName: a.innerText});
  } catch (_) {
    return null;
  }
}

String soapResponse(String serviceType, String action, Map<String, String> out) =>
    '<?xml version="1.0" encoding="utf-8"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
    '<s:Body><u:${action}Response xmlns:u="$serviceType">'
    '${out.entries.map((e) => '<${e.key}>${_esc(e.value)}</${e.key}>').join()}'
    '</u:${action}Response></s:Body></s:Envelope>';

String soapFault(int code, String description) => '<?xml version="1.0" encoding="utf-8"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
    '<s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>'
    '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>$code</errorCode>'
    '<errorDescription>${_esc(description)}</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>';

/// What the phone sent: the URL, and what the DIDL-Lite metadata says about it.
class ReceivedMedia {
  const ReceivedMedia({required this.url, required this.title, required this.live, required this.metadata, this.contentType = ''});
  final String url, title, metadata, contentType;
  final bool live;

  /// Reads SetAVTransportURI's arguments. Live = the sender marked it not seekable (DLNA.ORG_OP=00, as FzyTV
  /// does for live channels), or it is a TS / HLS stream with no duration.
  factory ReceivedMedia.from(String url, String metadata) {
    var title = '', type = '', duration = '', protocol = '';
    if (metadata.trim().isNotEmpty) {
      try {
        final doc = XmlDocument.parse(metadata);
        title = doc.descendantElements.where((e) => e.localName == 'title').firstOrNull?.innerText.trim() ?? '';
        final res = doc.descendantElements.where((e) => e.localName == 'res').firstOrNull;
        protocol = res?.getAttribute('protocolInfo') ?? '';
        duration = res?.getAttribute('duration') ?? '';
        final parts = protocol.split(':');
        if (parts.length >= 3) type = parts[2].toLowerCase();
      } catch (_) {}
    }
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    final streamy = type.contains('mp2t') || type.contains('mpegurl') || path.endsWith('.ts') || path.endsWith('.m3u8');
    final live = protocol.contains('DLNA.ORG_OP=00') || (duration.isEmpty && streamy);
    if (title.isEmpty) {
      final name = Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
      final dot = name.lastIndexOf('.');
      title = name.isEmpty ? 'بث من الجوال' : (dot > 0 ? name.substring(0, dot) : name);
    }
    return ReceivedMedia(url: url, title: title, live: live, metadata: metadata, contentType: type);
  }
}

/// What the renderer drives: the app's player. All calls come on the main isolate.
abstract class RendererTarget {
  /// A new URL arrived ([from] is the sender's address). Playback starts with [play].
  void load(ReceivedMedia media, String from);
  void play();
  void pause();
  void stop();
  void seek(double seconds);
  void setVolume(int volume);

  /// True while the received stream is on screen and playing.
  bool get playing;

  /// True while the received stream is on screen (playing or paused).
  bool get open;
  double get position;
  double get duration;
  int get volume;
}

String _hms(double s) {
  if (s.isNaN || s <= 0) return '0:00:00';
  final t = s.round();
  return '${t ~/ 3600}:${(t ~/ 60 % 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
}

double _parseHms(String s) {
  final p = s.trim().split(':');
  if (p.length != 3) return double.tryParse(s) ?? 0;
  return (int.tryParse(p[0]) ?? 0) * 3600 + (int.tryParse(p[1]) ?? 0) * 60 + (double.tryParse(p[2]) ?? 0);
}

/// The renderer: an HTTP server (description + SOAP control) and an SSDP responder on UDP 1900.
class DlnaRenderer {
  DlnaRenderer({required this.udn, required this.name, required this.target, this.ssdpPort = 1900, this.httpPort = 0});

  final String udn, name;
  final RendererTarget target;

  /// Tests use other ports; the Wi-Fi needs 1900.
  final int ssdpPort, httpPort;

  HttpServer? _http;
  RawDatagramSocket? _ssdp;
  Timer? _notify;
  String? _host;
  ReceivedMedia? media;

  /// Set by Stop (or when nothing was ever received): GetTransportInfo then says STOPPED / NO_MEDIA_PRESENT.
  bool _stopped = true;

  bool get running => _http != null;
  String? get host => _host;
  int? get port => _http?.port;

  /// The UDP port SSDP listens on (tests start it on port 0), or null when it could not be opened.
  int? get ssdpBoundPort => _ssdp?.port;

  RendererInfo get info => RendererInfo(udn: udn, name: name, location: 'http://$_host:${_http?.port}/description.xml');

  /// Starts on [host] (this device's Wi-Fi address). Returns false when the HTTP port cannot be opened;
  /// a busy SSDP port is not fatal (another DLNA app owns it): the device then only shows up through NOTIFY.
  Future<bool> start(String host) async {
    if (_http != null) return true;
    _host = host;
    HttpServer? s;
    for (final p in {httpPort, 0}) {
      try {
        s = await HttpServer.bind(InternetAddress.anyIPv4, p);
        break;
      } catch (_) {}
    }
    if (s == null) return false;
    _http = s;
    s.listen(_handle, onError: (_) {});
    try {
      final u = await RawDatagramSocket.bind(InternetAddress.anyIPv4, ssdpPort, reuseAddress: true);
      _ssdp = u;
      u.multicastLoopback = false;
      try {
        u.joinMulticast(InternetAddress(ssdpGroup));
      } catch (_) {}
      u.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = u.receive();
        if (d == null) return;
        final replies = ssdpSearchReplies(utf8.decode(d.data, allowMalformed: true), info);
        if (replies.isEmpty) return;
        // Spread replies a little as the spec asks (MX); the phone listens for a few seconds.
        Timer(Duration(milliseconds: Random().nextInt(400)), () {
          for (final r in replies) {
            try {
              u.send(utf8.encode(r), d.address, d.port);
            } catch (_) {}
          }
        });
      });
    } catch (_) {
      _ssdp = null;
    }
    _sendNotify(alive: true);
    _notify = Timer.periodic(const Duration(seconds: 60), (_) => _sendNotify(alive: true));
    return true;
  }

  Future<void> stop() async {
    _notify?.cancel();
    _notify = null;
    if (_http != null) _sendNotify(alive: false);
    _ssdp?.close();
    _ssdp = null;
    final s = _http;
    _http = null;
    await s?.close(force: true);
  }

  void _sendNotify({required bool alive}) {
    final u = _ssdp;
    if (u == null || _http == null) return;
    for (final m in ssdpNotify(info, alive: alive)) {
      try {
        u.send(utf8.encode(m), InternetAddress(ssdpGroup), 1900);
      } catch (_) {}
    }
  }

  String get _transportState {
    if (media == null) return 'NO_MEDIA_PRESENT';
    if (_stopped || !target.open) return 'STOPPED';
    return target.playing ? 'PLAYING' : 'PAUSED_PLAYBACK';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Server', info.server);
    try {
      final seg = req.uri.pathSegments;
      if (req.method == 'GET' && req.uri.path == '/description.xml') {
        return await _send(res, 200, rendererDescription(info));
      }
      if (seg.length == 2 && _actions.containsKey(seg[0])) {
        final service = seg[0];
        if (req.method == 'GET' && seg[1] == 'scpd.xml') return await _send(res, 200, _scpd(_actions[service]!));
        if ((req.method == 'SUBSCRIBE' || req.method == 'UNSUBSCRIBE') && seg[1] == 'event') {
          // Events are not sent; accepting the subscription keeps strict control points from giving up.
          if (req.method == 'SUBSCRIBE') {
            res.headers
              ..set('SID', req.headers.value('SID') ?? 'uuid:${_randomId()}')
              ..set('TIMEOUT', 'Second-1800');
          }
          res.contentLength = 0;
          return await res.close();
        }
        if (req.method == 'POST' && seg[1] == 'control') {
          final body = await utf8.decodeStream(req);
          final call = parseSoapCall(body);
          if (call == null) return await _send(res, 500, soapFault(401, 'Invalid Action'));
          final from = req.connectionInfo?.remoteAddress.address ?? '';
          final type = switch (service) {
            'AVTransport' => avTransportType,
            'RenderingControl' => renderingControlType,
            _ => connectionManagerType,
          };
          final out = handleAction(service, call, from: from);
          if (out == null) return await _send(res, 500, soapFault(401, 'Invalid Action'));
          return await _send(res, 200, soapResponse(type, call.action, out));
        }
      }
      res.statusCode = 404;
      await res.close();
    } catch (_) {
      try {
        res.statusCode = 500;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _send(HttpResponse res, int code, String xml) async {
    res.statusCode = code;
    res.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
    final bytes = utf8.encode(xml);
    res.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }

  /// Runs one SOAP action; returns its output arguments, or null for an unknown action.
  Map<String, String>? handleAction(String service, SoapCall call, {String from = ''}) {
    final a = call.args;
    switch ((service, call.action)) {
      case ('AVTransport', 'SetAVTransportURI'):
        final url = (a['CurrentURI'] ?? '').trim();
        if (url.isEmpty) return {};
        media = ReceivedMedia.from(url, a['CurrentURIMetaData'] ?? '');
        _stopped = true;
        target.load(media!, from);
        return {};
      case ('AVTransport', 'Play'):
        if (media == null) return {};
        _stopped = false;
        target.play();
        return {};
      case ('AVTransport', 'Pause'):
        target.pause();
        return {};
      case ('AVTransport', 'Stop'):
        _stopped = true;
        if (media != null) target.stop();
        return {};
      case ('AVTransport', 'Seek'):
        final unit = a['Unit'] ?? '';
        if (unit == 'REL_TIME' || unit == 'ABS_TIME') target.seek(_parseHms(a['Target'] ?? ''));
        return {};
      case ('AVTransport', 'GetTransportInfo'):
        return {'CurrentTransportState': _transportState, 'CurrentTransportStatus': 'OK', 'CurrentSpeed': '1'};
      case ('AVTransport', 'GetPositionInfo'):
        final m = media;
        return {
          'Track': m == null ? '0' : '1',
          'TrackDuration': m == null || m.live ? '0:00:00' : _hms(target.duration),
          'TrackMetaData': m?.metadata ?? '',
          'TrackURI': m?.url ?? '',
          'RelTime': _hms(target.position),
          'AbsTime': _hms(target.position),
          'RelCount': '2147483647',
          'AbsCount': '2147483647',
        };
      case ('AVTransport', 'GetMediaInfo'):
        final m = media;
        return {
          'NrTracks': m == null ? '0' : '1',
          'MediaDuration': m == null || m.live ? '0:00:00' : _hms(target.duration),
          'CurrentURI': m?.url ?? '',
          'CurrentURIMetaData': m?.metadata ?? '',
          'NextURI': '',
          'NextURIMetaData': '',
          'PlayMedium': 'NETWORK',
          'RecordMedium': 'NOT_IMPLEMENTED',
          'WriteStatus': 'NOT_IMPLEMENTED',
        };
      case ('AVTransport', 'GetTransportSettings'):
        return {'PlayMode': 'NORMAL', 'RecQualityMode': 'NOT_IMPLEMENTED'};
      case ('AVTransport', 'GetDeviceCapabilities'):
        return {'PlayMedia': 'NETWORK', 'RecMedia': 'NOT_IMPLEMENTED', 'RecQualityModes': 'NOT_IMPLEMENTED'};
      case ('AVTransport', 'GetCurrentTransportActions'):
        return {'Actions': 'Play,Pause,Stop,Seek'};
      case ('RenderingControl', 'GetVolume'):
        return {'CurrentVolume': '${target.volume}'};
      case ('RenderingControl', 'SetVolume'):
        final v = int.tryParse(a['DesiredVolume'] ?? '');
        if (v != null) target.setVolume(v.clamp(0, 100));
        return {};
      case ('RenderingControl', 'GetMute'):
        return {'CurrentMute': target.volume == 0 ? '1' : '0'};
      case ('RenderingControl', 'SetMute'):
        return {};
      case ('ConnectionManager', 'GetProtocolInfo'):
        const types = ['video/mp2t', 'application/x-mpegURL', 'application/vnd.apple.mpegurl', 'video/mp4', 'video/x-matroska', 'video/webm', 'video/x-msvideo', 'audio/mpeg', 'video/*', '*'];
        return {'Source': '', 'Sink': types.map((t) => 'http-get:*:$t:*').join(',')};
      case ('ConnectionManager', 'GetCurrentConnectionIDs'):
        return {'ConnectionIDs': '0'};
      case ('ConnectionManager', 'GetCurrentConnectionInfo'):
        return {
          'RcsID': '0',
          'AVTransportID': '0',
          'ProtocolInfo': '',
          'PeerConnectionManager': '',
          'PeerConnectionID': '-1',
          'Direction': 'Input',
          'Status': 'OK',
        };
    }
    return null;
  }

  static String _randomId() {
    final r = Random.secure();
    String hex(int n) => List.generate(n, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return '${hex(4)}-${hex(2)}-${hex(2)}-${hex(2)}-${hex(6)}';
  }

  /// A new random UDN (`uuid:...`), kept by the caller so the device keeps its identity.
  static String newUdn() => 'uuid:${_randomId()}';
}
