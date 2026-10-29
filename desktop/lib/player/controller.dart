import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../core/platform.dart';
import '../services/library.dart';
import '../services/store.dart';
import 'avplay_controller.dart';
import 'mpv_controller.dart';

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

/// An audio or subtitle track, the same shape on every player.
class MediaTrack {
  const MediaTrack(this.id, {this.title, this.language});
  final String id;
  final String? title, language;
}

/// How the picture fills the screen. Fit is the default; the last choice is remembered.
enum AspectMode {
  fit('ملاءمة', 'Fit', null),
  fill('تعبئة', 'Fill', null),
  stretch('تمديد', 'Stretch', null),
  r16x9('16:9', '16:9', 16 / 9),
  r4x3('4:3', '4:3', 4 / 3),
  r21x9('21:9', '21:9', 21 / 9);

  const AspectMode(this.label, this.key, this.ratio);
  final String label;

  /// Saved in the settings file.
  final String key;

  /// A forced picture shape, or null to use the stream's own.
  final double? ratio;

  static AspectMode fromKey(String? k) => values.where((m) => m.key == k).firstOrNull ?? fit;

  AspectMode get next => values[(index + 1) % values.length];

  /// Flutter fit for players that draw into a texture (mpv).
  BoxFit get boxFit => switch (this) { fill => BoxFit.cover, stretch => BoxFit.fill, _ => BoxFit.contain };
}

/// The player behind the player screen. Windows and Android use mpv ([MpvController]); the Samsung TV uses
/// the TV's own AVPlay player ([AvplayController]).
abstract class PlayerController extends ChangeNotifier {
  factory PlayerController() => isTizen ? AvplayController() : MpvController();

  PlayerController.base() {
    _active.add(this);
  }

  static final Set<PlayerController> _active = {};

  /// True while a player screen is open (its stream is one of the account's connections).
  static bool get anyOpen => _active.isNotEmpty;

  static Future<void> stopAll() async {
    await Future.wait(_active.toList().map((c) => c.stop()));
  }

  /// App exit: stop and free every player so their streams close.
  static Future<void> closeAll() async {
    await Future.wait(_active.toList().map((c) => c.close()));
  }

  bool failed = false;

  /// Why the stream was refused, when the server said so (403/511 with every name): shown in the error box.
  String? failMessage;
  bool live = false;
  int volume = 100;
  StreamStats stats = StreamStats();

  // Sound from another channel (Windows only, see [supportsExternalAudio]).
  Channel? externalAudio;
  bool externalFailed = false;
  double audioDelay = 0; // seconds, + = later

  /// Picture shape, see [AspectMode].
  AspectMode aspect = AspectMode.fromKey(AppStore.shared.settings.aspectMode);

  void setAspect(AspectMode m) {
    aspect = m;
    AppStore.shared.settings.aspectMode = m.key;
    AppStore.shared.changed();
    applyAspect();
    notifyListeners();
  }

  /// Player specific work after [aspect] changes (the layout follows on the next build).
  @protected
  void applyAspect() {}

  bool get isPlaying;
  bool get isLoading;

  /// Show the spinner only when the picture isn't moving.
  bool get stalled;
  double get time;
  double get length;

  /// Fires true when a file plays to its end.
  Stream<bool> get completed;
  Stream<Duration> get positionStream;

  /// The picture.
  Widget view();

  Future<void> play(String url, {double startAt = 0, required bool live});
  void togglePause();
  void seekBy(double seconds);
  void seekTo(double fraction);
  void setVolume(int v);
  void changeVolume(int by) => setVolume(volume + by);

  List<MediaTrack> get audioTracks;
  List<MediaTrack> get subtitleTracks;
  String get currentAudio;
  String get currentSubtitle;
  void setAudio(MediaTrack t);

  /// null turns subtitles off.
  void setSubtitle(MediaTrack? t);

  bool get supportsExternalAudio;
  Future<void> startExternalAudio(Channel ch);
  Future<void> stopExternalAudio();
  Future<void> setAudioDelay(double seconds);

  Future<void> stop();
  Future<void> close();

  @override
  @mustCallSuper
  void dispose() {
    _active.remove(this);
    // The panel needs a moment to drop the stream before the count is right.
    Future.delayed(const Duration(seconds: 3), () {
      if (_active.isEmpty) Library.shared.refreshConnections();
    });
    super.dispose();
  }
}
