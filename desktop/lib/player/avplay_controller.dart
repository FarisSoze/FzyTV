import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player_avplay/video_player.dart' as av;
import 'package:video_player_avplay/video_player_platform_interface.dart' as avp;

import '../core/models.dart';
import '../core/net.dart';
import '../core/ui.dart';
import '../services/store.dart';
import 'controller.dart';

/// Samsung TV player: the TV's own AVPlay engine (hardware decoding of TS, HLS, MP4, MKV).
/// The TV can run one AVPlay player at a time, so there is no second player for "sound from
/// another channel".
class AvplayController extends PlayerController {
  AvplayController() : super.base() {
    volume = AppStore.shared.settings.volume;
  }

  av.VideoPlayerController? _c;
  int _generation = 0;
  bool _closed = false;
  bool _wasCompleted = false;
  Duration _lastPos = Duration.zero;
  DateTime _lastMove = DateTime.now();
  Timer? _statsTimer;
  final _completed = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  List<av.AudioTrack> _audio = [];
  List<av.TextTrack> _subs = [];
  String _currentAudio = 'auto';
  String _currentSub = 'no';

  av.VideoPlayerValue? get _v => _c?.value;

  @override
  bool get isPlaying => _v?.isPlaying ?? false;
  @override
  bool get isLoading => _v == null || !_v!.isInitialized || _v!.isBuffering;
  @override
  bool get stalled {
    final v = _v;
    if (v == null || !v.isInitialized) return true;
    if (!v.isBuffering && v.isPlaying) return false;
    return DateTime.now().difference(_lastMove).inMilliseconds > 1500;
  }

  @override
  double get time => (_v?.position.inMilliseconds ?? 0) / 1000;
  @override
  double get length => live ? 0 : (_v?.duration.end.inMilliseconds ?? 0) / 1000;

  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<Duration> get positionStream => _position.stream;

  @override
  Widget view() {
    final c = _c;
    if (c == null) return const ColoredBox(color: Colors.black);
    return ValueListenableBuilder<av.VideoPlayerValue>(
      valueListenable: c,
      builder: (_, v, __) {
        final ratio = v.isInitialized && v.aspectRatio > 0 ? v.aspectRatio : 16 / 9;
        final caption = _currentSub == 'no' ? '' : (v.captions.textCaptions ?? const []).map((t) => t.text).join('\n');
        return Stack(fit: StackFit.expand, children: [
          // AVPlay draws on a video plane under the app, stretched to this widget's rectangle (dstRoi).
          // Fit and the fixed shapes size the rectangle; Stretch and Fill (cropped by AVPlay) cover the screen.
          if (aspect == AspectMode.stretch || aspect == AspectMode.fill)
            SizedBox.expand(child: av.VideoPlayer(c))
          else
            Center(child: AspectRatio(aspectRatio: aspect.ratio ?? ratio, child: av.VideoPlayer(c))),
          if (caption.isNotEmpty)
            Positioned(
              left: 80,
              right: 80,
              bottom: 70,
              child: Text(caption, textAlign: TextAlign.center, style: th(34, w: 500).copyWith(shadows: const [Shadow(blurRadius: 6)])),
            ),
        ]);
      },
    );
  }

  @override
  Future<void> play(String url, {double startAt = 0, required bool live}) async {
    final startedAt = Stopwatch()..start();
    Net.recordDiagnostic('AVPlay open ${Net.redactUrl(url)} agent=${Net.userAgent == Net.fallbackUserAgent ? 'fallback' : 'app'}');
    this.live = live;
    failed = false;
    failMessage = null;
    _started = false;
    final gen = ++_generation;
    stats = StreamStats();
    notifyListeners();
    await _release();
    if (gen != _generation || _closed) return;
    final lower = url.toLowerCase().split('?').first;
    final c = av.VideoPlayerController.network(
      url,
      formatHint: lower.endsWith('.m3u8') ? avp.VideoFormat.hls : null,
      httpHeaders: {'User-Agent': userAgent},
      streamingProperty: {avp.StreamingPropertyType.userAgent: userAgent},
    );
    _c = c;
    _wasCompleted = false;
    _audio = [];
    _subs = [];
    _currentAudio = 'auto';
    _currentSub = 'no';
    c.addListener(_onValue);
    notifyListeners();
    // Only opening and starting the stream decide failure. The extras below (buffer size, resume point,
    // track lists) can throw on some streams while the picture plays fine; they used to mark the whole
    // stream as failed and the "can't play" box stayed over a playing channel.
    try {
      await c.initialize();
    } catch (e) {
      Net.recordDiagnostic('AVPlay open ${Net.redactUrl(url)} error=${Net.redactText(e.toString())} ms=${startedAt.elapsedMilliseconds}');
      // The server may refuse our name with 403/511 but take a common player's: check once per stream and,
      // when the other name gets through, open the stream again with it.
      if (gen == _generation && !_closed && _uaTried != url) {
        _uaTried = url;
        final ok = await Net.tryOtherUserAgent(url, onRefused: (e) {
          if (gen == _generation) failMessage = e.message;
        });
        if (ok && gen == _generation && !_closed) return play(url, startAt: startAt, live: live);
      }
      if (gen == _generation) _fail();
      notifyListeners();
      return;
    }
    if (gen != _generation) return;
    Net.recordDiagnostic('AVPlay ready ${Net.redactUrl(url)} ms=${startedAt.elapsedMilliseconds}');
    Future<void> extra(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    final buf = (AppStore.shared.settings.bufferMs / 1000).round();
    if (live && buf > 0) await extra(() => c.setBufferConfig(avp.BufferConfigType.bufferSizeInSecForPlay, buf));
    if (startAt > 5 && !live) await extra(() => c.seekTo(Duration(milliseconds: (startAt * 1000).round())));
    await extra(() => c.setVolume(volume / 100));
    await extra(applyAspectNow);
    try {
      await c.play();
    } catch (e) {
      Net.recordDiagnostic('AVPlay play ${Net.redactUrl(url)} error=${Net.redactText(e.toString())} ms=${startedAt.elapsedMilliseconds}');
      if (gen == _generation) _fail();
      notifyListeners();
      return;
    }
    if (gen != _generation) return;
    await extra(() async => _audio = (await c.audioTracks) ?? []);
    await extra(() async => _subs = (await c.textTracks) ?? []);
    _startStats();
    notifyListeners();
  }

  // An error AVPlay reports after the picture started (a short network drop it recovers from) is not a
  // failure; the spinner covers a real stall. Before that, it counts.
  bool _started = false;
  String? _uaTried;

  void _fail() {
    if (!_started) failed = true;
  }

  /// Fill crops on the TV's own video plane; every other mode sizes the plane's rectangle (see [view]).
  Future<void> applyAspectNow() async {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    await c.setDisplayMode(aspect == AspectMode.fill ? avp.DisplayMode.croppedFull : avp.DisplayMode.dstRoi);
  }

  @override
  void applyAspect() {
    applyAspectNow().catchError((_) {});
  }

  void _onValue() {
    final v = _v;
    if (v == null) return;
    if (v.hasError && !failed) {
      Net.recordDiagnostic('AVPlay event error=${Net.redactText(v.errorDescription ?? 'unknown')}');
      _fail();
    }
    if (v.position != _lastPos) {
      _lastPos = v.position;
      _lastMove = DateTime.now();
      _position.add(v.position);
      if (v.position > Duration.zero && v.isPlaying) {
        _started = true;
        failed = false; // frames are moving: never keep the error box up
      }
    }
    if (v.isCompleted && !_wasCompleted) {
      _wasCompleted = true;
      _completed.add(true);
    }
    notifyListeners();
  }

  Future<void> _release() async {
    _statsTimer?.cancel();
    final c = _c;
    _c = null;
    if (c == null) return;
    c.removeListener(_onValue);
    try {
      await c.dispose();
    } catch (_) {}
  }

  @override
  void togglePause() {
    final c = _c;
    if (c == null) return;
    isPlaying ? c.pause() : c.play();
  }

  @override
  void seekBy(double seconds) {
    if (live) return;
    final t = (time + seconds).clamp(0, length > 0 ? length - 1 : 0).toDouble();
    _c?.seekTo(Duration(milliseconds: (t * 1000).round()));
  }

  @override
  void seekTo(double fraction) {
    if (length <= 0) return;
    _c?.seekTo(Duration(milliseconds: (fraction.clamp(0, 1) * length * 1000).round()));
  }

  @override
  void setVolume(int v) {
    volume = v.clamp(0, 100);
    _c?.setVolume(volume / 100);
    AppStore.shared.settings.volume = volume;
    AppStore.shared.changed();
    notifyListeners();
  }

  @override
  List<MediaTrack> get audioTracks => [for (final t in _audio) MediaTrack('${t.trackId}', language: t.language)];
  @override
  List<MediaTrack> get subtitleTracks => [for (final t in _subs) MediaTrack('${t.trackId}', language: t.language)];
  @override
  String get currentAudio => _currentAudio;
  @override
  String get currentSubtitle => _currentSub;

  @override
  void setAudio(MediaTrack t) {
    final track = _audio.where((a) => '${a.trackId}' == t.id).firstOrNull;
    if (track == null) return;
    _currentAudio = t.id;
    _c?.setTrackSelection(track);
    notifyListeners();
  }

  @override
  void setSubtitle(MediaTrack? t) {
    if (t == null) {
      _currentSub = 'no';
    } else {
      final track = _subs.where((s) => '${s.trackId}' == t.id).firstOrNull;
      if (track == null) return;
      _currentSub = t.id;
      _c?.setTrackSelection(track);
    }
    notifyListeners();
  }

  @override
  bool get supportsExternalAudio => false;
  @override
  Future<void> startExternalAudio(Channel ch) async {}
  @override
  Future<void> stopExternalAudio() async {}
  @override
  Future<void> setAudioDelay(double seconds) async {}

  void _startStats() {
    _statsTimer?.cancel();
    _readStats();
    _statsTimer = Timer.periodic(const Duration(seconds: 3), (_) => _readStats());
  }

  Future<void> _readStats() async {
    final c = _c;
    if (c == null) return;
    final s = StreamStats();
    final size = c.value.size;
    s.width = size.width.round();
    s.height = size.height.round();
    try {
      for (final t in await c.getActiveTrackInfo()) {
        if (t is av.VideoTrack) {
          if (t.width > 0) s.width = t.width;
          if (t.height > 0) s.height = t.height;
          final codec = _mimeCodec(t.mimetype);
          s.videoCodec = codecName(codec);
          s.codecShort = codec == 'hevc' ? 'HEVC' : codec == 'h264' ? 'H.264' : codec.toUpperCase();
          if (t.bitrate > 0) s.bitrate = '${(t.bitrate / 1e6).toStringAsFixed(1)} Mb/s';
        } else if (t is av.AudioTrack) {
          s.audioCodec = codecName(_mimeCodec(t.mimetype));
          if (t.channel > 0) s.audioDetail = channelsLabel(t.channel);
        }
      }
    } catch (_) {}
    if (s.height > 0) s.resolution = '${s.width}×${s.height} (${resolutionLabel(s.height)})';
    s.decoder = 'Hardware (AVPlay)';
    stats = s;
    notifyListeners();
  }

  /// "video/x-h264" -> "h264", "audio/mpeg" -> "mp3", "video/x-h265" -> "hevc".
  static String _mimeCodec(String mime) {
    final m = mime.toLowerCase();
    if (m.contains('265') || m.contains('hevc')) return 'hevc';
    if (m.contains('264') || m.contains('avc')) return 'h264';
    if (m.contains('mpeg2') || m.contains('mpegvideo')) return 'mpeg2video';
    if (m.contains('eac3') || m.contains('e-ac3')) return 'eac3';
    if (m.contains('ac3')) return 'ac3';
    if (m.contains('aac')) return 'aac';
    if (m.contains('mpeg')) return 'mp3';
    return m.split('/').last.replaceFirst('x-', '');
  }

  @override
  Future<void> stop() async {
    _generation++;
    await _c?.pause();
    await _release();
    notifyListeners();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    await _release();
  }

  @override
  void dispose() {
    _generation++;
    if (!_closed) {
      _closed = true;
      _release();
    }
    _completed.close();
    _position.close();
    super.dispose();
  }
}
