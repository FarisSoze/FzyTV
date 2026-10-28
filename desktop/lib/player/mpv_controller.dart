import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../services/store.dart';
import 'controller.dart';

/// One mpv player plus an optional second one that only plays the sound of another channel.
class MpvController extends PlayerController {
  @override
  Future<void> stop() async {
    await player.stop();
    await _ext?.stop();
  }

  bool _closed = false;

  /// App exit: stop and free every mpv player (main and external audio) so their streams close.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _statsTimer?.cancel();
    final ext = _ext;
    await Future.wait([
      player.stop().catchError((_) {}),
      if (ext != null) ext.stop().catchError((_) {}),
    ]);
    await Future.wait([
      player.dispose().catchError((_) {}),
      if (ext != null) ext.dispose().catchError((_) {}),
    ]);
  }

  MpvController() : super.base() {
    player = Player(configuration: const PlayerConfiguration(title: 'FzyTV', bufferSize: 64 * 1024 * 1024));
    video = VideoController(player, configuration: _videoConfig);
    _subs.addAll([
      player.stream.playing.listen((_) => notifyListeners()),
      player.stream.buffering.listen((_) => notifyListeners()),
      player.stream.duration.listen((d) {
        final s = _pendingStart;
        if (s != null && d > Duration.zero) {
          _pendingStart = null;
          player.seek(s);
        }
        notifyListeners();
      }),
      player.stream.tracks.listen((_) => notifyListeners()),
      player.stream.position.listen((p) {
        if (p != _lastPos) {
          _lastPos = p;
          _lastMove = DateTime.now();
          if (p > Duration.zero) _markStarted();
        }
      }),
      player.stream.width.listen((w) {
        if ((w ?? 0) > 0) _markStarted();
      }),
      player.stream.track.listen((_) => notifyListeners()),
      player.stream.error.listen(_onError),
    ]);
    volume = AppStore.shared.settings.volume;
    player.setVolume(volume.toDouble());
  }

  // Android emulators cannot give mpv a GL context (black picture). An emulator test build can make the
  // hardware decoder draw straight onto the surface: --dart-define=FZY_MPV_VO=mediacodec_embed
  static const _vo = String.fromEnvironment('FZY_MPV_VO');
  static const _videoConfig = _vo == ''
      ? VideoControllerConfiguration()
      : VideoControllerConfiguration(vo: _vo, hwdec: 'mediacodec');

  // media_kit sends every mpv error log line here, including ones mpv recovers from on its own: a hardware
  // decoder that falls back to software (Android), a dropped TCP connection that reconnects, a bad audio
  // packet. Treating each as fatal showed "can't play" over a stream that was playing. So: once the
  // stream plays, errors are ignored; before that, an error only counts if nothing starts within 3 s.
  bool _started = false;
  Timer? _failTimer;

  void _onError(String e) {
    if (e.isEmpty || _started || failed) return;
    _failTimer ??= Timer(const Duration(seconds: 3), () {
      _failTimer = null;
      if (_started || _closed) return;
      failed = true;
      notifyListeners();
    });
  }

  void _markStarted() {
    if (_started) return;
    _started = true;
    _failTimer?.cancel();
    _failTimer = null;
    if (failed) {
      failed = false;
      notifyListeners();
    }
  }

  late final Player player;
  late final VideoController video;
  final List<StreamSubscription> _subs = [];
  Duration? _pendingStart;
  Timer? _statsTimer;

  // Sound from another channel
  Player? _ext;

  @override
  Stream<bool> get completed => player.stream.completed;
  @override
  Stream<Duration> get positionStream => player.stream.position;
  @override
  Widget view() => Video(controller: video, controls: NoVideoControls, fill: Colors.black, fit: aspect.boxFit, aspectRatio: aspect.ratio);
  @override
  bool get supportsExternalAudio => true;

  @override
  bool get isPlaying => player.state.playing;
  @override
  bool get isLoading => player.state.buffering;

  /// Show the spinner only when the picture isn't moving (a live stream can report "buffering" while playing fine).
  @override
  bool get stalled {
    if (!player.state.buffering && player.state.playing) return false;
    if (stats.height == 0) return true;
    return DateTime.now().difference(_lastMove).inMilliseconds > 1500;
  }

  DateTime _lastMove = DateTime.now();
  Duration _lastPos = Duration.zero;
  @override
  double get time => player.state.position.inMilliseconds / 1000;
  @override
  double get length => player.state.duration.inMilliseconds / 1000;

  NativePlayer? get _native => player.platform is NativePlayer ? player.platform as NativePlayer : null;

  @override
  Future<void> play(String url, {double startAt = 0, required bool live}) async {
    this.live = live;
    failed = false;
    _started = false;
    _failTimer?.cancel();
    _failTimer = null;
    _openedAt = DateTime.now();
    _pendingStart = startAt > 5 ? Duration(milliseconds: (startAt * 1000).round()) : null;
    final n = _native;
    final buf = AppStore.shared.settings.bufferMs / 1000;
    if (n != null) {
      await n.setProperty('user-agent', userAgent);
      await n.setProperty('cache', 'yes');
      await n.setProperty('cache-secs', live ? '${buf + 1}' : '30');
      await n.setProperty('demuxer-readahead-secs', live ? '$buf' : '10');
      await n.setProperty('network-timeout', '20');
      await n.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4');
      await n.setProperty('tls-verify', 'no');
    }
    await player.open(Media(url), play: true);
    if (externalAudio != null) await player.setAudioTrack(AudioTrack.no());
    _startStats();
    notifyListeners();
  }

  @override
  void togglePause() {
    player.playOrPause();
  }

  @override
  void seekBy(double seconds) {
    final t = (time + seconds).clamp(0, length > 0 ? length - 1 : 0).toDouble();
    player.seek(Duration(milliseconds: (t * 1000).round()));
  }

  @override
  void seekTo(double fraction) {
    if (length <= 0) return;
    player.seek(Duration(milliseconds: (fraction.clamp(0, 1) * length * 1000).round()));
  }

  @override
  void setVolume(int v) {
    volume = v.clamp(0, 100);
    if (externalAudio != null) {
      _ext?.setVolume(volume.toDouble());
    } else {
      player.setVolume(volume.toDouble());
    }
    AppStore.shared.settings.volume = volume;
    AppStore.shared.changed();
    notifyListeners();
  }

  // Tracks
  List<AudioTrack> get _audio => player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
  List<SubtitleTrack> get _subtitles => player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
  @override
  List<MediaTrack> get audioTracks => [for (final t in _audio) MediaTrack(t.id, title: t.title, language: t.language)];
  @override
  List<MediaTrack> get subtitleTracks => [for (final t in _subtitles) MediaTrack(t.id, title: t.title, language: t.language)];
  @override
  String get currentAudio => player.state.track.audio.id;
  @override
  String get currentSubtitle => player.state.track.subtitle.id;

  @override
  void setAudio(MediaTrack t) {
    final track = _audio.where((a) => a.id == t.id).firstOrNull;
    if (track == null) return;
    if (externalAudio != null) stopExternalAudio();
    player.setAudioTrack(track);
  }

  @override
  void setSubtitle(MediaTrack? t) {
    if (t == null) {
      player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final track = _subtitles.where((s) => s.id == t.id).firstOrNull;
    if (track != null) player.setSubtitleTrack(track);
  }

  /// Plays the sound of another channel instead of this one (e.g. another commentator).
  @override
  Future<void> startExternalAudio(Channel ch) async {
    externalFailed = false;
    _ext ??= Player(configuration: const PlayerConfiguration(title: 'FzyTV audio', bufferSize: 16 * 1024 * 1024));
    final e = _ext!;
    if (e.platform is NativePlayer) {
      final n = e.platform as NativePlayer;
      await n.setProperty('vid', 'no');
      await n.setProperty('user-agent', userAgent);
      await n.setProperty('cache', 'yes');
      await n.setProperty('audio-delay', audioDelay.toStringAsFixed(2));
    }
    e.stream.error.first.then((err) {
      if (err.isNotEmpty && externalAudio?.id == ch.id) {
        externalFailed = true;
        notifyListeners();
      }
    });
    externalAudio = ch;
    await e.open(Media(ch.url), play: true);
    await e.setVolume(volume.toDouble());
    await player.setAudioTrack(AudioTrack.no());
    notifyListeners();
  }

  @override
  Future<void> stopExternalAudio() async {
    externalAudio = null;
    externalFailed = false;
    await _ext?.stop();
    await player.setAudioTrack(AudioTrack.auto());
    await player.setVolume(volume.toDouble());
    notifyListeners();
  }

  @override
  Future<void> setAudioDelay(double seconds) async {
    audioDelay = (seconds * 4).round() / 4;
    final e = _ext;
    if (e != null && e.platform is NativePlayer) {
      await (e.platform as NativePlayer).setProperty('audio-delay', audioDelay.toStringAsFixed(2));
    }
    notifyListeners();
  }

  // Stats
  void _startStats() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _readStats());
  }

  // Android: Dart runs on the app's main thread, and each property read waits for mpv. While a stream is
  // still opening or buffering, mpv can be busy for seconds, which freezes touch and makes Android close
  // the app. Read the stats only once playback has moved on since the stream was opened.
  DateTime _openedAt = DateTime.now();

  Future<void> _readStats() async {
    final n = _native;
    if (n == null) return;
    if (Platform.isAndroid && (!_lastMove.isAfter(_openedAt) || player.state.buffering)) return;
    Future<String> g(String p) async {
      try {
        return await n.getProperty(p);
      } catch (_) {
        return '';
      }
    }

    final s = StreamStats();
    final vf = await g('video-format');
    s.videoCodec = codecName(vf);
    s.codecShort = vf == 'hevc' ? 'HEVC' : vf == 'h264' ? 'H.264' : vf.toUpperCase();
    s.width = int.tryParse(await g('video-params/w')) ?? 0;
    s.height = int.tryParse(await g('video-params/h')) ?? 0;
    if (s.height > 0) s.resolution = '${s.width}×${s.height} (${resolutionLabel(s.height)})';
    final cf = double.tryParse(await g('container-fps')) ?? 0;
    final ef = double.tryParse(await g('estimated-vf-fps')) ?? 0;
    s.fps = cf > 0 ? cf : ef;
    if (cf > 0) s.nominalFps = cf.toStringAsFixed(cf == cf.roundToDouble() ? 0 : 2);
    if (ef > 0) s.measuredFps = ef.toStringAsFixed(1);
    final vb = double.tryParse(await g('video-bitrate')) ?? 0, ab = double.tryParse(await g('audio-bitrate')) ?? 0;
    if (vb + ab > 0) s.bitrate = '${((vb + ab) / 1e6).toStringAsFixed(1)} Mb/s';
    s.audioCodec = codecName(await g('audio-codec-name'));
    final ch = int.tryParse(await g('audio-params/channel-count')) ?? 0;
    final sr = int.tryParse(await g('audio-params/samplerate')) ?? 0;
    if (ch > 0) s.audioDetail = '${channelsLabel(ch)}${sr > 0 ? ' · ${(sr / 1000).toStringAsFixed(1)} kHz' : ''}';
    s.dropped = (int.tryParse(await g('frame-drop-count')) ?? 0) + (int.tryParse(await g('decoder-frame-drop-count')) ?? 0);
    final il = await g('video-frame-info/interlaced');
    s.scanType = il == 'yes' ? 'Interlaced' : (s.height > 0 ? 'Progressive' : '—');
    final hw = await g('hwdec-current');
    s.decoder = hw.isEmpty || hw == 'no' ? 'Software' : 'Hardware ($hw)';
    stats = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    _failTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (!_closed) {
      _closed = true;
      player.dispose();
      _ext?.dispose();
    }
    super.dispose();
  }
}
