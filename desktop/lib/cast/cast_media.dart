/// What is sent to a TV, and which TV kinds can play it. Pure logic, no I/O (tested in test/cast_test.dart).
library;

/// The kind of receiver a phone can send a stream to.
enum CastKind {
  /// Google Cast: Chromecast, Android TV, Google TV.
  chromecast,

  /// DLNA / UPnP media renderer: most Samsung, LG, Sony, Philips smart TVs.
  dlna,
}

/// A stream ready to send to a TV.
class CastMedia {
  const CastMedia({required this.url, required this.title, required this.live, required this.contentType});

  /// The stream as the player plays it (before any proxy).
  final String url;
  final String title;
  final bool live;

  /// MIME type the receiver is told.
  final String contentType;

  /// Builds the media for [url]. Chromecast cannot play a raw MPEG-TS stream, so an Xtream live `.ts` URL is
  /// switched to the same channel's `.m3u8` (HLS) form for it; DLNA TVs keep the `.ts`.
  factory CastMedia.of(String url, {required String title, required bool live, required CastKind kind}) {
    var u = url;
    if (kind == CastKind.chromecast && live) u = xtreamLiveAsHls(u);
    return CastMedia(url: u, title: title, live: live, contentType: contentTypeFor(u));
  }

  /// True when [kind] can play this stream at all; [unsupportedReason] says why not.
  bool supportedBy(CastKind kind) => unsupportedReason(kind) == null;

  /// A message for the viewer when [kind] cannot play this stream, or null when it can.
  String? unsupportedReason(CastKind kind) {
    if (kind == CastKind.chromecast) {
      if (contentType == 'video/mp2t') return 'Chromecast لا يشغّل بث TS المباشر. جرّب تلفاز DLNA أو انعكاس الشاشة.';
      if (const {'video/x-matroska', 'video/x-msvideo', 'video/x-flv', 'video/x-ms-wmv'}.contains(contentType)) {
        return 'Chromecast لا يشغّل هذا النوع من الملفات ($extension). جرّب تلفاز DLNA أو انعكاس الشاشة.';
      }
    }
    return null;
  }

  String get extension => extensionOf(url);

  bool get isHls => contentType == 'application/x-mpegURL';
}

/// The lower-case extension of the URL's path, without the dot ('' when none).
String extensionOf(String url) {
  final path = Uri.tryParse(url)?.path ?? url;
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// MIME type from the URL's extension. Unknown extensions are treated as MPEG-TS (Xtream live default) or MP4.
String contentTypeFor(String url) => switch (extensionOf(url)) {
      'm3u8' || 'm3u' => 'application/x-mpegURL',
      'mpd' => 'application/dash+xml',
      'ts' || 'mts' || 'm2ts' => 'video/mp2t',
      'mp4' || 'm4v' => 'video/mp4',
      'mkv' => 'video/x-matroska',
      'webm' => 'video/webm',
      'avi' => 'video/x-msvideo',
      'flv' => 'video/x-flv',
      'wmv' => 'video/x-ms-wmv',
      'mov' => 'video/quicktime',
      'mp3' => 'audio/mpeg',
      'aac' => 'audio/aac',
      '' => 'video/mp2t',
      _ => 'video/mp4',
    };

/// `http://host/live/user/pass/123.ts` → `http://host/live/user/pass/123.m3u8`. Other URLs are returned unchanged.
String xtreamLiveAsHls(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url;
  final seg = u.pathSegments;
  final i = seg.indexOf('live');
  if (i < 0 || seg.length != i + 4 || !seg.last.toLowerCase().endsWith('.ts')) return url;
  final last = '${seg.last.substring(0, seg.last.length - 3)}.m3u8';
  return u.replace(pathSegments: [...seg.take(seg.length - 1), last]).toString();
}
