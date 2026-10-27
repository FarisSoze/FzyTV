import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../services/library.dart';
import '../services/store.dart';

/// Technical details of the stream being played.
class StreamStats {
  String videoCodec = '—', resolution = '—', nominalFps = '—', measuredFps = '—', bitrate = '—';
  String audioCodec = '—', audioDetail = '—', scanType = '—', decoder = '—';
  int dropped = 0, width = 0, height = 0;
  double fps = 0;
  String codecShort = '';
}

String codecName(String c) {
  switch (c.toLowerCase()) {
    case 'h264':
      return 'H.264 (AVC)';
    case 'hevc':
    case 'h265':
      return 'H.265 (HEVC)';
    case 'mpeg2video':
      return 'MPEG-2';
    case 'mpeg4':
      return 'MPEG-4';
    case 'av1':
      return 'AV1';
    case 'vp9':
      return 'VP9';
    case 'aac':
      return 'AAC';
    case 'ac3':
      return 'AC-3 (Dolby Digital)';
    case 'eac3':
      return 'E-AC-3 (Dolby Digital+)';
    case 'mp2':
    case 'mp3':
      return 'MPEG Audio (MP2/MP3)';
    case 'opus':
      return 'Opus';
    case 'dts':
      return 'DTS';
    case 'flac':
      return 'FLAC';
    case '':
      return '—';
  }
  return c.toUpperCase();
}

String resolutionLabel(int h) => h >= 2000 ? '4K' : h >= 1400 ? '1440p' : h >= 1000 ? '1080p' : h >= 700 ? '720p' : h >= 540 ? '576p' : 'SD';

String channelsLabel(int n) => switch (n) { 1 => 'Mono', 2 => 'Stereo', 6 => '5.1', 8 => '7.1', _ => '$n ch' };

/// One mpv player plus an optional second one that only plays the sound of another channel.
class PlayerController extends ChangeNotifier {
  static final Set<PlayerController> _active = {};

  /// True while a player screen is open (its stream is one of the account's connections).
  static bool get anyOpen => _active.isNotEmpty;

  static Future<void> stopAll() async {
    await Future.wait(_active.toList().map((controller) async {
      await controller.player.stop();
      await controller._ext?.stop();
    }));
  }

  /// App exit: stop and free every mpv player (main and external audio) so their streams close.
  static Future<void> closeAll() async {
    await Future.wait(_active.toList().map((controller) => controller._close()));
  }

  bool _closed = false;

  Future<void> _close() async {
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

  PlayerController() {
    _active.add(this);
    player = Player(configuration: const PlayerConfiguration(title: 'FzyTV', bufferSize: 64 * 1024 * 1024));
    video = VideoController(player);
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
        }
      }),
      player.stream.track.listen((_) => notifyListeners()),
      player.stream.error.listen((e) {
        if (e.isNotEmpty) {
          failed = true;
          notifyListeners();
        }
      }),
    ]);
    volume = AppStore.shared.settings.volume;
    player.setVolume(volume.toDouble());
  }

  late final Player player;
  late final VideoController video;
  final List<StreamSubscription> _subs = [];
  Duration? _pendingStart;
  bool failed = false;
  bool live = false;
  int volume = 100;
  StreamStats stats = StreamStats();
  Timer? _statsTimer;

  // Sound from another channel
  Player? _ext;
  Channel? externalAudio;
  bool externalFailed = false;
  double audioDelay = 0; // seconds, + = later

  bool get isPlaying => player.state.playing;
  bool get isLoading => player.state.buffering;

  /// Show the spinner only when the picture isn't moving (a live stream can report "buffering" while playing fine).
  bool get stalled {
    if (!player.state.buffering && player.state.playing) return false;
    if (stats.height == 0) return true;
    return DateTime.now().difference(_lastMove).inMilliseconds > 1500;
  }

  DateTime _lastMove = DateTime.now();
  Duration _lastPos = Duration.zero;
  double get time => player.state.position.inMilliseconds / 1000;
  double get length => player.state.duration.inMilliseconds / 1000;

  NativePlayer? get _native => player.platform is NativePlayer ? player.platform as NativePlayer : null;

  Future<void> play(String url, {double startAt = 0, required bool live}) async {
    this.live = live;
    failed = false;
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

  void togglePause() {
    player.playOrPause();
  }

  void seekBy(double seconds) {
    final t = (time + seconds).clamp(0, length > 0 ? length - 1 : 0).toDouble();
    player.seek(Duration(milliseconds: (t * 1000).round()));
  }

  void seekTo(double fraction) {
    if (length <= 0) return;
    player.seek(Duration(milliseconds: (fraction.clamp(0, 1) * length * 1000).round()));
  }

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

  void changeVolume(int by) => setVolume(volume + by);

  // Tracks
  List<AudioTrack> get audioTracks => player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
  List<SubtitleTrack> get subtitleTracks => player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
  String get currentAudio => player.state.track.audio.id;
  String get currentSubtitle => player.state.track.subtitle.id;

  void setAudio(AudioTrack t) {
    if (externalAudio != null) stopExternalAudio();
    player.setAudioTrack(t);
  }

  void setSubtitle(SubtitleTrack t) => player.setSubtitleTrack(t);

  /// Plays the sound of another channel instead of this one (e.g. another commentator).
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

  Future<void> stopExternalAudio() async {
    externalAudio = null;
    externalFailed = false;
    await _ext?.stop();
    await player.setAudioTrack(AudioTrack.auto());
    await player.setVolume(volume.toDouble());
    notifyListeners();
  }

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

  Future<void> _readStats() async {
    final n = _native;
    if (n == null) return;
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
    _active.remove(this);
    // The panel needs a moment to drop the stream before the count is right.
    Future.delayed(const Duration(seconds: 3), () {
      if (_active.isEmpty) Library.shared.refreshConnections();
    });
    _statsTimer?.cancel();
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
