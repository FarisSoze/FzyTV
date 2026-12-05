import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../cast/cast_service.dart';
import '../cast/cast_sheet.dart';
import '../cast/receiver_service.dart';
import '../core/models.dart';
import '../core/platform.dart';
import '../core/tv_field.dart';
import '../core/ui.dart';
import '../services/epg.dart';
import '../services/library.dart';
import '../services/quality.dart';
import '../services/store.dart';
import '../services/watch_progress.dart';
import 'controller.dart';
import 'intro_skip.dart';

Future<void> openPlayer(BuildContext context, PlayItem item) => Navigator.of(context, rootNavigator: true).push(playerRoute(item));

/// The player screen's route (also pushed by receiver mode, [ReceiverService]).
Route<void> playerRoute(PlayItem item) => PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => PlayerScreen(item: item),
      transitionDuration: const Duration(milliseconds: 200),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    );

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.item});
  final PlayItem item;
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final pc = PlayerController();
  final store = AppStore.shared;
  final epg = EpgService.shared;
  final focus = FocusNode();
  final playFocus = FocusNode(debugLabel: 'play');

  List<Channel> liveList = [];
  int liveIndex = 0;
  int episodeIndex = 0;
  bool overlay = true;
  bool showStats = AppStore.shared.settings.showStats;
  bool showTracks = false;
  bool zapBanner = false;
  bool fullScreen = false;
  Timer? _hide, _zap, _save;
  StreamSubscription? _completed;
  double? _dragValue;
  int _mutedFrom = 0;

  // Phone gestures: double-tap left/right half seeks (more taps add up), vertical drags on the
  // left third set brightness, on the right third volume, in the middle they change the channel.
  static const _brightness = MethodChannel('fzytv/brightness');
  double _brightnessLevel = 0.5, _volumeLevel = 1;
  double? _level; // the brightness/volume bar while dragging
  bool _levelIsVolume = false;
  Timer? _levelTimer, _seekTimer;
  int _seekCount = 0, _seekDirection = 0;
  double _tapX = 0;
  int _dragZone = 0;

  void _phoneTap() {
    // Inside a double-tap seek, each further single tap seeks again.
    if (_seekCount > 0) {
      _seekTap(_tapX < MediaQuery.sizeOf(context).width / 2 ? -1 : 1);
    } else {
      focus.requestFocus();
      overlay ? _hideOverlay() : _showOverlay();
    }
  }

  void _seekTap(int direction) {
    if (isLive) return;
    if (_seekDirection != direction) _seekCount = 0;
    _seekDirection = direction;
    _seekCount++;
    pc.seekBy(direction * store.settings.seekStep.toDouble());
    _seekTimer?.cancel();
    _seekTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _seekCount = 0);
    });
    setState(() {});
  }

  void _dragStart(DragStartDetails d, double width) {
    final x = d.localPosition.dx;
    _dragZone = x < width / 3 ? -1 : (x > width * 2 / 3 ? 1 : 0);
    _swipe = 0;
    if (_dragZone == 1) _volumeLevel = pc.volume / 100;
    if (_dragZone == -1) {
      _brightness.invokeMethod<double>('get').then((v) {
        if (mounted && v != null) _brightnessLevel = v;
      }).catchError((Object _) {});
    }
  }

  void _dragUpdate(DragUpdateDetails d, double height) {
    if (_dragZone == 0) {
      _swipe += d.delta.dy;
      return;
    }
    final delta = -d.delta.dy / height;
    if (_dragZone == 1) {
      _volumeLevel = (_volumeLevel + delta).clamp(0, 1);
      pc.setVolume((_volumeLevel * 100).round());
      _level = pc.volume / 100;
    } else {
      _brightnessLevel = (_brightnessLevel + delta).clamp(0.01, 1);
      _brightness.invokeMethod<void>('set', _brightnessLevel).catchError((Object _) {});
      _level = _brightnessLevel;
    }
    _levelIsVolume = _dragZone == 1;
    _levelTimer?.cancel();
    setState(() {});
  }

  void _dragEnd(DragEndDetails d) {
    if (_dragZone == 0) _onSwipeEnd(d);
    _levelTimer?.cancel();
    _levelTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _level = null);
    });
  }

  bool get isLive => widget.item is PlayLive;

  /// The URL being played now (the channel, movie or episode on screen).
  String? get currentUrl => switch (widget.item) {
        PlayLive() => channel?.url,
        PlayMovie(:final movie) => movie.url,
        PlayEpisode(:final list) => episodeIndex < list.length ? list[episodeIndex].url : null,
      };

  /// Android phone only: send the stream to a TV (Google Cast or DLNA). The phone's player pauses once the TV plays.
  void _openCast() {
    final url = currentUrl;
    if (url == null) return;
    _hide?.cancel();
    showCastSheet(context, url: url, title: title, live: isLive, onCasting: () {
      if (pc.isPlaying) _togglePause();
    }).whenComplete(() {
      if (mounted) _showOverlay();
    });
  }
  Channel? get channel => liveIndex >= 0 && liveIndex < liveList.length ? liveList[liveIndex] : null;

  String get title => switch (widget.item) {
        PlayLive(:final channel) => this.channel?.name ?? channel.name,
        PlayMovie(:final movie) => movie.name,
        PlayEpisode(:final series, :final list) => '${series.name} · ${list[episodeIndex].title}',
      };

  /// Android receiver mode: a stream a phone sent. Not saved to recents, favourites or Continue watching.
  bool _received = false;

  @override
  void initState() {
    super.initState();
    if (ReceiverService.supported) _received = ReceiverService.shared.attach(widget.item, pc);
    pc.addListener(_onPc);
    _completed = pc.completed.listen((done) {
      if (!done) return;
      final item = widget.item;
      if (item is PlayEpisode && store.settings.autoplayNext && episodeIndex + 1 < item.list.length) {
        _playEpisode(episodeIndex + 1);
      } else if (!isLive && _resumeKey.isNotEmpty) {
        final len = pc.length;
        if (len > 0) _record(len, len);
        store.setResume(_resumeKey, 0);
      }
    });
    if (isDesktop) windowManager.isFullScreen().then((v) => fullScreen = v);
    _start();
  }

  // The "can't play" box: shown when the player reports failure, gone after 4 s or once playback starts.
  bool _errorVisible = false, _wasFailed = false;
  Timer? _errorTimer;

  void _trackError() {
    if (pc.failed == _wasFailed) return;
    _wasFailed = pc.failed;
    _errorTimer?.cancel();
    _errorVisible = pc.failed;
    if (pc.failed) {
      _errorTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _errorVisible = false);
      });
    }
  }

  // Phone: paused from the centre of the picture (or the pause button); a big play icon resumes.
  bool _userPaused = false;

  void _togglePause() {
    final pausing = pc.isPlaying;
    pc.togglePause();
    setState(() => _userPaused = pausing);
  }

  // Picture shape: the button cycles Fit → Fill → Stretch → 16:9 → 4:3 → 21:9; a short badge names it.
  bool _aspectBadge = false;
  Timer? _aspectTimer;

  void _cycleAspect() {
    pc.setAspect(pc.aspect.next);
    setState(() => _aspectBadge = true);
    _aspectTimer?.cancel();
    _aspectTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _aspectBadge = false);
    });
    _showOverlay();
  }

  // Skip intro (series episodes only), see IntroSkip.
  IntroSkip? _intro;
  Timer? _introTimer;
  bool _chaptersAsked = false;
  final _skipFocus = FocusNode(debugLabel: 'skip intro');
  final _clock = Stopwatch()..start();

  void _startIntro(Series series, double startAt) {
    _chaptersAsked = false;
    _intro = IntroSkip(seriesId: series.id, fromStart: startAt <= 5)..onLearned = store.changed;
    _introTimer ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _tickIntro());
  }

  void _tickIntro() {
    final intro = _intro;
    if (intro == null || !mounted) return;
    if (!_chaptersAsked && pc.length > 0) {
      _chaptersAsked = true;
      readChapters(pc).then((c) {
        if (identical(intro, _intro)) intro.setChapters(c);
      });
    }
    if (pc.length <= 0) return;
    if (!intro.tick(pc.time, _clock.elapsedMilliseconds / 1000, playing: pc.isPlaying)) return;
    setState(() {});
    if (!isTv) return;
    if (intro.visible) {
      // The remote's OK presses the button straight away (unless the viewer is in the overlay buttons).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && focus.hasPrimaryFocus) _skipFocus.requestFocus();
      });
    } else if (_skipFocus.hasFocus) {
      focus.requestFocus();
    }
  }

  void _skipIntro() {
    final intro = _intro;
    if (intro == null || !intro.visible) return;
    final to = intro.skip(pc.time);
    if (_skipFocus.hasFocus) focus.requestFocus();
    if (to != null) pc.seekBy(to - pc.time);
    setState(() {});
  }

  void _onPc() {
    _trackError();
    if (_userPaused && pc.isPlaying) _userPaused = false;
    final s = pc.stats, ch = channel;
    if (isLive && ch != null && s.height > 0) {
      QualityStore.shared.record(ch, width: s.width, height: s.height, fps: s.fps, codec: s.codecShort);
    }
    if (mounted) setState(() {});
  }

  void _start() {
    switch (widget.item) {
      case PlayLive(:final channel, :final list):
        liveList = list.isEmpty ? [channel] : list;
        liveIndex = liveList.indexWhere((c) => c.id == channel.id).clamp(0, liveList.length - 1);
        _playLive();
      case PlayMovie(:final movie):
        pc.play(movie.url, startAt: store.resumeTime('movie-${movie.id}'), live: false);
        _startSaving();
      case PlayEpisode(:final episode, :final series, :final list):
        episodeIndex = list.indexWhere((e) => e.id == episode.id).clamp(0, list.length - 1);
        final e = list[episodeIndex];
        final startAt = store.resumeTime('ep-${e.id}');
        _startIntro(series, startAt);
        pc.play(e.url, startAt: startAt, live: false);
        _startSaving();
    }
    _showOverlay();
  }

  void _playLive() {
    final ch = channel;
    if (ch == null) return;
    pc.play(ch.url, live: true);
    if (_received) return;
    store.addRecent(ch.id);
    epg.request(ch);
  }

  void _playEpisode(int i) {
    final item = widget.item;
    if (item is! PlayEpisode || i < 0 || i >= item.list.length) return;
    _saveProgress();
    setState(() => episodeIndex = i);
    final e = item.list[i];
    final startAt = store.resumeTime('ep-${e.id}');
    _startIntro(item.series, startAt);
    pc.play(e.url, startAt: startAt, live: false);
    _showOverlay();
  }

  void _zapBy(int step) {
    if (liveList.length < 2) return;
    setState(() {
      liveIndex = (liveIndex + step + liveList.length) % liveList.length;
      zapBanner = true;
    });
    _playLive();
    _zap?.cancel();
    _zap = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => zapBanner = false);
    });
  }

  // Resume points
  String get _resumeKey => _received ? '' : switch (widget.item) {
        PlayMovie(:final movie) => 'movie-${movie.id}',
        PlayEpisode(:final list) => 'ep-${list[episodeIndex].id}',
        _ => '',
      };

  void _startSaving() {
    _save?.cancel();
    _save = Timer.periodic(const Duration(seconds: 10), (_) => _saveProgress());
  }

  void _saveProgress() {
    if (isLive || _resumeKey.isEmpty) return;
    final t = pc.time, len = pc.length;
    if (len <= 0 || t <= 0) return;
    if (isFinished(t, len)) {
      store.setResume(_resumeKey, 0);
    } else if (t > 30) {
      store.setResume(_resumeKey, t);
    }
    _record(t, len);
  }

  /// Length, last-watched time and the Continue rows.
  void _record(double t, double len) {
    final acc = store.active?.id ?? '';
    switch (widget.item) {
      case PlayMovie(:final movie):
        WatchProgress.shared.recordMovie(acc, movie, t, len);
      case PlayEpisode(:final series, :final list, :final all):
        WatchProgress.shared.recordEpisode(acc, series, list[episodeIndex], all ?? list, t, len);
      case PlayLive():
        break;
    }
  }

  // Overlay
  void _showOverlay() {
    if (!overlay) setState(() => overlay = true);
    _hide?.cancel();
    _hide = Timer(Duration(seconds: isTv ? 6 : 4), () {
      if (mounted && !showTracks && _dragValue == null) {
        setState(() => overlay = false);
        if (isTv && !focus.hasPrimaryFocus) focus.requestFocus();
      }
    });
  }

  double _swipe = 0;
  void _onSwipeEnd(DragEndDetails d) {
    if (!isLive) return;
    final v = d.primaryVelocity ?? 0;
    if (_swipe.abs() >= 40) {
      _zapBy(_swipe < 0 ? 1 : -1);
    } else if (v.abs() > 400) {
      _zapBy(v < 0 ? 1 : -1);
    }
  }

  void _hideOverlay() {
    _hide?.cancel();
    setState(() => overlay = false);
  }

  Future<void> _toggleFullScreen() async {
    if (!isDesktop) return; // TV and phone apps are always full screen
    fullScreen = !(await windowManager.isFullScreen());
    await windowManager.setFullScreen(fullScreen);
    if (fullScreen) {
      // A window that exactly covers the screen makes Windows stop sending it redraw signals on some
      // graphics setups (the picture freezes). One pixel taller keeps it composed normally.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final b = await windowManager.getBounds();
      await windowManager.setBounds(Rect.fromLTWH(b.left, b.top, b.width, b.height + 1));
    }
    if (mounted) setState(() {});
  }

  void _close() async {
    if (isDesktop && await windowManager.isFullScreen()) await windowManager.setFullScreen(false);
    if (mounted) Navigator.of(context).maybePop();
  }

  void _toggleMute() {
    if (pc.volume > 0) {
      _mutedFrom = pc.volume;
      pc.setVolume(0);
    } else {
      pc.setVolume(_mutedFrom > 0 ? _mutedFrom : 80);
    }
    _showOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (showTracks) {
      if (isBackKey(k)) {
        setState(() => showTracks = false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored; // the panel (and its search box) gets the keys
    }
    if (isTv && !overlay && _skipFocus.hasPrimaryFocus && (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight)) {
      focus.requestFocus(); // the skip button keeps OK; left/right still seek
    } else if (isTv && !focus.hasPrimaryFocus) {
      // a button in the overlay has focus
      if (isBackKey(k)) {
        _hideOverlay();
        focus.requestFocus();
        return KeyEventResult.handled;
      }
      _showOverlay();
      return KeyEventResult.ignored; // arrows move focus, OK presses the button
    }
    if (isTv && (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.numpadEnter)) {
      _showOverlay();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) playFocus.requestFocus();
      });
      return KeyEventResult.handled;
    }
    if (isTv && overlay && isBackKey(k) && k != LogicalKeyboardKey.escape) {
      _hideOverlay();
      return KeyEventResult.handled;
    }
    if (isBackKey(k) || k == LogicalKeyboardKey.backspace || k == LogicalKeyboardKey.browserBack) {
      if (fullScreen && k == LogicalKeyboardKey.escape) {
        _toggleFullScreen();
      } else {
        _close();
      }
    } else if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK || k == LogicalKeyboardKey.mediaPlayPause ||
        (isTv && (k == LogicalKeyboardKey.mediaPlay || k == LogicalKeyboardKey.mediaPause))) {
      _togglePause();
      _showOverlay();
    } else if (k == LogicalKeyboardKey.keyZ) {
      _cycleAspect();
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      if (!isLive) {
        final big = HardwareKeyboard.instance.isShiftPressed ? 60.0 : store.settings.seekStep.toDouble();
        pc.seekBy(k == LogicalKeyboardKey.arrowRight ? big : -big);
      }
      _showOverlay();
    } else if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.pageUp || k == LogicalKeyboardKey.pageDown) {
      final up = k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.pageUp;
      if (isLive) {
        _zapBy(up ? -1 : 1);
      } else {
        pc.changeVolume(up ? 5 : -5);
        _showOverlay();
      }
    } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
      _toggleFullScreen();
    } else if (k == LogicalKeyboardKey.keyI) {
      setState(() => showStats = !showStats);
    } else if (k == LogicalKeyboardKey.keyA) {
      setState(() => showTracks = true);
    } else if (k == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (isTv && (k == LogicalKeyboardKey.mediaFastForward || k == LogicalKeyboardKey.mediaRewind)) {
      if (!isLive) pc.seekBy(k == LogicalKeyboardKey.mediaFastForward ? 60 : -60);
      _showOverlay();
    } else if (k == LogicalKeyboardKey.keyS && (_intro?.visible ?? false)) {
      _skipIntro();
    } else if (k == LogicalKeyboardKey.keyN) {
      _playEpisode(episodeIndex + 1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _saveProgress();
    if (_received) ReceiverService.shared.detach(pc);
    _hide?.cancel();
    _zap?.cancel();
    _save?.cancel();
    _errorTimer?.cancel();
    _aspectTimer?.cancel();
    _introTimer?.cancel();
    _levelTimer?.cancel();
    _seekTimer?.cancel();
    _skipFocus.dispose();
    _completed?.cancel();
    pc.removeListener(_onPc);
    pc.dispose();
    focus.dispose();
    playFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ch = channel;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: overlay || showTracks ? SystemMouseCursors.basic : SystemMouseCursors.none,
          onHover: (_) => _showOverlay(),
          child: Stack(fit: StackFit.expand, children: [
            LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: isAndroidPhone ? (d) => _tapX = d.localPosition.dx : null,
                onTap: isAndroidPhone
                    ? _phoneTap
                    : () {
                        focus.requestFocus();
                        overlay ? _hideOverlay() : _showOverlay();
                      },
                onDoubleTapDown: isAndroidPhone && !isLive ? (d) => _tapX = d.localPosition.dx : null,
                onDoubleTap: isDesktop
                    ? _toggleFullScreen
                    : (isAndroidPhone && !isLive ? () => _seekTap(_tapX < box.maxWidth / 2 ? -1 : 1) : null),
                // Phone: swipe up for the next channel, down for the previous one (like the iPad), in the
                // middle third; the side thirds set brightness (left) and volume (right).
                onVerticalDragStart: isAndroidPhone ? (d) => _dragStart(d, box.maxWidth) : null,
                onVerticalDragUpdate: isAndroidPhone ? (d) => _dragUpdate(d, box.maxHeight) : null,
                onVerticalDragEnd: isAndroidPhone ? _dragEnd : null,
                child: pc.view(),
              ),
            ),
            if (isAndroidPhone && _seekCount > 0)
              IgnorePointer(
                child: Align(
                  alignment: _seekDirection < 0 ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    width: 150,
                    height: 250,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.horizontal(
                        left: Radius.circular(_seekDirection > 0 ? 150 : 0),
                        right: Radius.circular(_seekDirection < 0 ? 150 : 0),
                      ),
                    ),
                    child: Center(
                      child: Text('${_seekDirection > 0 ? '+' : '−'}${_seekCount * store.settings.seekStep} ث', style: th(24, w: 700)),
                    ),
                  ),
                ),
              ),
            if (isAndroidPhone && _level != null)
              IgnorePointer(
                child: Align(
                  alignment: _levelIsVolume ? Alignment.centerRight : Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: SizedBox(
                      height: 170,
                      child: Column(children: [
                        Icon(_levelIsVolume ? Icons.volume_up_rounded : Icons.brightness_6_rounded, color: Colors.white),
                        Expanded(child: RotatedBox(quarterTurns: 3, child: LinearProgressIndicator(value: _level, minHeight: 8))),
                        Text('${((_level ?? 0) * 100).round()}%', style: th(14)),
                      ]),
                    ),
                  ),
                ),
              ),
            if (pc.stalled && !pc.failed) const Center(child: SizedBox(width: 54, height: 54, child: CircularProgressIndicator(strokeWidth: 3))),
            if (pc.failed && _errorVisible)
              Center(
                child: Glass(
                  radius: 24,
                  blur: 0,
                  padding: const EdgeInsets.all(30),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.warning_amber_rounded, size: 46, color: Colors.amber),
                    const SizedBox(height: 10),
                    Text('ما قدرت أشغّل هذا البث', style: th(26, w: 500)),
                    Text(
                        isLive
                            ? (isAndroidPhone ? 'اسحب لفوق أو لتحت لقناة ثانية، أو غيّر صيغة البث من الإعدادات' : 'جرّب قناة ثانية أو غيّر صيغة البث من الإعدادات')
                            : (isAndroid ? 'الملف غير متاح الحين. ارجع وجرّبه بعد شوي.' : 'الملف غير متاح حالياً'),
                        textAlign: TextAlign.center,
                        style: th(16, color: AppColors.text2)),
                  ]),
                ),
              ),
            if (showStats && !showTracks) Positioned(top: 90, left: 30, child: StatsPanel(stats: pc.stats)),
            if (zapBanner && ch != null && !overlay)
              Positioned(top: 30, left: 0, right: 0, child: Center(child: ZapBanner(channel: ch, now: epg.now(ch)))),
            AnimatedOpacity(
              opacity: overlay && !showTracks ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(ignoring: !overlay || showTracks, child: _overlay(ch)),
            ),
            if (_aspectBadge)
              Positioned(
                top: 90,
                left: 0,
                right: 0,
                child: Center(
                  child: Glass(
                    radius: 20,
                    blur: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.aspect_ratio_rounded, size: 22),
                      const SizedBox(width: 10),
                      Text(pc.aspect.label, style: th(20, w: 500)),
                    ]),
                  ),
                ),
              ),
            // Phone: an invisible pause target in the middle of the picture; while paused, a big play icon.
            if (isAndroidPhone && !showTracks && !(pc.failed && _errorVisible))
              Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    // A tap here during a double-tap seek keeps seeking the same way.
                    if (_seekCount > 0) return _seekTap(_seekDirection);
                    _togglePause();
                    _showOverlay();
                  },
                  // Swipes that start here still change the channel.
                  onVerticalDragStart: (_) => _swipe = 0,
                  onVerticalDragUpdate: (d) => _swipe += d.delta.dy,
                  onVerticalDragEnd: _onSwipeEnd,
                  child: SizedBox(
                    width: 160,
                    height: 160,
                    child: _userPaused && !pc.isPlaying
                        ? Center(
                            child: Container(
                              width: 96,
                              height: 96,
                              decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                              child: const Icon(Icons.play_arrow_rounded, size: 72, color: Colors.white),
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            if (_intro?.visible == true && !showTracks)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 200),
                right: 44,
                bottom: overlay ? 190 : 60,
                child: GlassButton(
                  blur: 0,
                  focusNode: _skipFocus,
                  icon: Icons.fast_forward_rounded,
                  label: isDesktop ? 'تخطي المقدمة (S)' : 'تخطي المقدمة',
                  size: 17,
                  onTap: _skipIntro,
                ),
              ),
            if (showTracks)
              TracksPanel(
                pc: pc,
                currentCategory: ch?.categoryId,
                close: () {
                  setState(() => showTracks = false);
                  focus.requestFocus();
                  _showOverlay();
                },
              ),
          ]),
        ),
      ),
    );
  }

  Widget _overlay(Channel? ch) {
    return Stack(fit: StackFit.expand, children: [
      // top: back + title
      Positioned(
        top: 0, left: 0, right: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(26, 20, 26, 40),
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB3000000), Colors.transparent])),
          child: Row(children: [
            _iconBtn(Icons.arrow_forward_rounded, isAndroid ? 'رجوع' : 'رجوع (Esc)', _close),
            const SizedBox(width: 14),
            Expanded(child: Text(title, style: th(20, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (isAndroidPhone && CastService.supported)
              ListenableBuilder(
                listenable: CastService.shared,
                builder: (_, __) => _iconBtn(CastService.shared.active ? Icons.cast_connected_rounded : Icons.cast_rounded, 'عرض على التلفاز', _openCast),
              ),
            if (isDesktop) _iconBtn(fullScreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, 'ملء الشاشة (F)', _toggleFullScreen),
          ]),
        ),
      ),
      // bottom bar
      Positioned(
        left: 0, right: 0, bottom: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(44, 50, 44, 30),
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xD9000000)])),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (isLive && ch != null) _liveInfo(ch) else _seekBar(),
            const SizedBox(height: 16),
            _buttons(ch),
          ]),
        ),
      ),
    ]);
  }

  Widget _iconBtn(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: Tap(onTap: onTap, glass: true, blur: 0, radius: iconButtonSize / 2, child: SizedBox(width: iconButtonSize, height: iconButtonSize, child: Icon(icon, size: 24))),
      );

  Widget _liveInfo(Channel ch) {
    final now = epg.now(ch);
    final next = epg.items(ch).where((e) => e.start.isAfter(DateTime.now())).firstOrNull;
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      SizedBox(width: 96, height: 64, child: NetImage(ch.logo, fit: BoxFit.contain, fallback: const Icon(Icons.tv_rounded, size: 36, color: AppColors.text3))),
      const SizedBox(width: 18),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${ch.number}  ${ch.name}', style: th(30, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
          if (pc.externalAudio != null)
            Row(children: [
              Icon(Icons.volume_up_rounded, size: 18, color: pc.externalFailed ? Colors.orange : AppColors.accent),
              const SizedBox(width: 6),
              Text('الصوت من: ${pc.externalAudio!.name}  (${delayText(pc.audioDelay)})',
                  style: th(16, color: pc.externalFailed ? Colors.orange : AppColors.accent)),
            ]),
          if (now != null) ...[
            Text(now.title, style: th(19, w: 500, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            SizedBox(
              width: 420,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: now.progress, minHeight: 4, color: AppColors.accent, backgroundColor: Colors.white24),
              ),
            ),
            const SizedBox(height: 2),
            Text('${fmtTime(now.start)} – ${fmtTime(now.end)}', style: th(14, color: AppColors.text2)),
          ],
        ]),
      ),
      if (next != null)
        SizedBox(
          width: 340,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('التالي · ${fmtTime(next.start)}', style: th(15, color: AppColors.text2)),
            Text(next.title, style: th(18, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
    ]);
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: pc.positionStream,
      builder: (context, _) {
        final len = pc.length;
        final t = _dragValue != null ? _dragValue! * len : pc.time;
        return Directionality(
          textDirection: TextDirection.ltr, // timeline runs left -> right
          child: Row(children: [
            Text(fmtClock(t), style: th(17, w: 500, color: _dragValue != null ? AppColors.accent : Colors.white)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 5,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                  activeTrackColor: AppColors.accent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                ),
                child: ExcludeFocus(
                  excluding: isTv,
                  child: Slider(
                  value: len > 0 ? (t / len).clamp(0.0, 1.0) : 0,
                  onChanged: len > 0
                      ? (v) {
                          setState(() => _dragValue = v);
                          _showOverlay();
                        }
                      : null,
                  onChangeEnd: (v) {
                    pc.seekTo(v);
                    setState(() => _dragValue = null);
                  },
                ),
                ),
              ),
            ),
            Text(fmtClock(len), style: th(17, w: 500)),
          ]),
        );
      },
    );
  }

  Widget _buttons(Channel? ch) {
    final item = widget.item;
    final hasNext = item is PlayEpisode && episodeIndex + 1 < item.list.length;
    return Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
      GlassButton(blur: 0, 
        focusNode: playFocus,
        icon: pc.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        label: pc.isPlaying ? 'إيقاف مؤقت' : 'تشغيل',
        size: 15,
        onTap: () {
          _togglePause();
          _showOverlay();
        },
      ),
      GlassButton(blur: 0, 
        icon: Icons.monitor_heart_outlined,
        label: showStats ? 'إخفاء بيانات البث' : 'بيانات البث',
        size: 15,
        onTap: () => setState(() => showStats = !showStats),
      ),
      if (isLive && ch != null && !_received)
        ListenableBuilder(
          listenable: store,
          builder: (_, __) => GlassButton(blur: 0, 
            icon: store.isFav('live', ch.id) ? Icons.star_rounded : Icons.star_border_rounded,
            label: store.isFav('live', ch.id) ? 'إزالة من المفضلة' : 'المفضلة',
            size: 15,
            onTap: () => store.toggleFav('live', ch.id),
          ),
        ),
      GlassButton(blur: 0, icon: Icons.subtitles_outlined, label: 'الصوت والترجمة', size: 15, onTap: () => setState(() => showTracks = true)),
      GlassButton(blur: 0, icon: Icons.aspect_ratio_rounded, label: 'الشاشة: ${pc.aspect.label}', size: 15, onTap: _cycleAspect),
      if (!isTv) Glass(
        radius: 40,
        blur: 0,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: isAndroid ? 'كتم الصوت' : 'كتم (M)',
              onPressed: _toggleMute,
              icon: Icon(pc.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 22),
            ),
            SizedBox(
              width: 140,
              child: Slider(
                value: pc.volume.toDouble(),
                max: 100,
                activeColor: Colors.white,
                inactiveColor: Colors.white24,
                onChanged: (v) {
                  pc.setVolume(v.round());
                  _showOverlay();
                },
              ),
            ),
            SizedBox(width: 44, child: Text('${pc.volume}%', style: th(14, w: 500))),
          ]),
        ),
      ),
      if (hasNext) GlassButton(blur: 0, icon: Icons.skip_next_rounded, label: 'الحلقة التالية', size: 15, onTap: () => _playEpisode(episodeIndex + 1)),
    ]);
  }
}

String delayText(double d) {
  if (d == 0) return 'بدون تأخير';
  final s = d.abs() == d.abs().roundToDouble() ? d.abs().toStringAsFixed(0) : d.abs().toStringAsFixed(2);
  return '${d > 0 ? '+' : '−'}$s ث';
}

class StatsPanel extends StatelessWidget {
  const StatsPanel({super.key, required this.stats});
  final StreamStats stats;

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Text(k, style: th(15, color: AppColors.text2)),
            const Spacer(),
            Directionality(textDirection: TextDirection.ltr, child: Text(v, style: th(15, w: 500))),
          ]),
        );
    return SizedBox(
      width: 380,
      child: Glass(
        radius: 20,
        blur: 0,
        opacity: 0.12,
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Icon(Icons.monitor_heart_outlined, color: Colors.orange, size: 22),
            const SizedBox(width: 8),
            Text('بيانات البث'.tw, style: th(20, w: 500, color: Colors.orange)),
          ]),
          const SizedBox(height: 8),
          row('الفيديو', stats.videoCodec),
          row('الدقة', stats.resolution),
          row('الفريمات', stats.nominalFps == '—' ? stats.measuredFps : '${stats.nominalFps} (فعلي ${stats.measuredFps})'),
          row('نوع المسح', stats.scanType),
          row('معدل البيانات', stats.bitrate),
          row('الصوت', stats.audioCodec),
          row('قنوات الصوت', stats.audioDetail),
          row('فك التشفير', stats.decoder),
          row('فريمات ضايعة', '${stats.dropped}'),
        ]),
      ),
    );
  }
}

class ZapBanner extends StatelessWidget {
  const ZapBanner({super.key, required this.channel, this.now});
  final Channel channel;
  final EpgItem? now;

  @override
  Widget build(BuildContext context) => Glass(
        radius: 40,
        blur: 0,
        opacity: 0.14,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 64, height: 42, child: NetImage(channel.logo, fit: BoxFit.contain, fallback: const Icon(Icons.tv_rounded))),
          const SizedBox(width: 14),
          if (isAndroid)
            // A long channel or programme name shortens; it used to run off both sides of the screen.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('${channel.number}  ${channel.name}', style: th(24, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (now != null) Text(now!.title, style: th(15, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            )
          else
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('${channel.number}  ${channel.name}', style: th(24, w: 500)),
            if (now != null) Text(now!.title, style: th(15, color: AppColors.text2)),
          ]),
        ]),
      );
}

/// Audio / subtitle picker inside the player, plus "sound from another channel".
class TracksPanel extends StatefulWidget {
  const TracksPanel({super.key, required this.pc, required this.close, this.currentCategory});
  final PlayerController pc;
  final VoidCallback close;
  final String? currentCategory;
  @override
  State<TracksPanel> createState() => _TracksPanelState();
}

class _TracksPanelState extends State<TracksPanel> {
  bool choosing = false;

  PlayerController get pc => widget.pc;

  Widget _option(String label, bool on, VoidCallback onTap, {bool autofocus = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Tap(
          onTap: onTap,
          radius: 12,
          scale: 1.02,
          autofocus: autofocus,
          ringColor: isAndroid && on ? AppColors.accent : null,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: isAndroidPhone ? 14 : 10),
            decoration: BoxDecoration(color: on ? Colors.white.withValues(alpha: 0.9) : Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Expanded(child: Text(label, style: th(16, w: on ? 500 : 400, color: on ? Colors.black : Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (on) const Icon(Icons.check_rounded, size: 18, color: Colors.black),
            ]),
          ),
        ),
      );

  String _trackName(String? title, String? lang, int i) {
    final parts = [if (title != null && title.isNotEmpty) title, if (lang != null && lang.isNotEmpty) lang.toUpperCase()];
    return parts.isEmpty ? 'مسار ${i + 1}' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.close,
      child: Container(
        color: Colors.black.withValues(alpha: 0.45),
        alignment: Alignment.center,
        child: GestureDetector(
          onTap: () {},
          child: SizedBox(
            // 1040×600, smaller on a phone screen.
            width: math.min(1040, MediaQuery.sizeOf(context).width - 32),
            height: math.min(600, MediaQuery.sizeOf(context).height - 24),
            child: Glass(
              radius: 28,
              blur: 0,
              opacity: 0.32,
              padding: const EdgeInsets.all(26),
              child: choosing
                  ? SourceChooser(
                      initialCategory: widget.currentCategory,
                      pick: (ch) {
                        pc.startExternalAudio(ch);
                        setState(() => choosing = false);
                      },
                      back: () => setState(() => choosing = false),
                    )
                  : ListenableBuilder(listenable: pc, builder: (_, __) => _main()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _main() {
    final audio = pc.audioTracks, subs = pc.subtitleTracks;
    final ext = pc.externalAudio;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text('الصوت والترجمة'.tw, style: th(26, w: 500)),
        const Spacer(),
        Tap(onTap: widget.close, glass: true, blur: 0, radius: isAndroid ? iconButtonSize / 2 : 20,
            child: SizedBox(width: isAndroid ? iconButtonSize : 40, height: isAndroid ? iconButtonSize : 40, child: const Icon(Icons.close_rounded))),
      ]),
      const SizedBox(height: 14),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ListView(children: [
              Text('الصوت', style: th(17, w: 500, color: AppColors.accent)),
              const SizedBox(height: 6),
              if (audio.isEmpty) Text('مسار واحد', style: th(15, color: AppColors.text2)),
              for (var i = 0; i < audio.length; i++)
                _option(_trackName(audio[i].title, audio[i].language, i), ext == null && (pc.currentAudio == audio[i].id || (i == 0 && pc.currentAudio == 'auto')), () => pc.setAudio(audio[i]), autofocus: i == 0),
            ]),
          ),
          const SizedBox(width: 22),
          Expanded(
            child: ListView(children: [
              Text('الترجمة', style: th(17, w: 500, color: AppColors.accent)),
              const SizedBox(height: 6),
              _option('بدون ترجمة', pc.currentSubtitle == 'no' || subs.every((s) => s.id != pc.currentSubtitle), () => pc.setSubtitle(null)),
              for (var i = 0; i < subs.length; i++)
                _option(_trackName(subs[i].title, subs[i].language, i), pc.currentSubtitle == subs[i].id, () => pc.setSubtitle(subs[i])),
            ]),
          ),
          if (pc.supportsExternalAudio) const SizedBox(width: 22),
          if (pc.supportsExternalAudio) Expanded(
            child: ListView(children: [
              Text('صوت من قناة ثانية', style: th(17, w: 500, color: AppColors.accent)),
              const SizedBox(height: 6),
              Text(
                ext == null ? 'تسمع صوت قناة ثانية (مثلاً معلق آخر) مع صورة هذي القناة.' : 'الصوت الحين من: ${ext.name}${pc.externalFailed ? ' (ما اشتغل)' : ''}',
                style: th(15, color: pc.externalFailed ? Colors.orange : AppColors.text2, height: 1.5),
              ),
              const SizedBox(height: 10),
              _option('اختيار قناة…', false, () => setState(() => choosing = true)),
              if (ext != null) ...[
                const SizedBox(height: 12),
                Text('تأخير الصوت: ${delayText(pc.audioDelay)}', style: th(16, w: 500)),
                const SizedBox(height: 8),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final (l, v) in const [('−1', -1.0), ('−¼', -0.25), ('+¼', 0.25), ('+1', 1.0)])
                      GlassButton(blur: 0, label: l, size: 15, onTap: () => pc.setAudioDelay(pc.audioDelay + v)),
                    GlassButton(blur: 0, label: '0', size: 15, onTap: () => pc.setAudioDelay(0)),
                  ]),
                ),
                const SizedBox(height: 12),
                _option('رجّع صوت القناة', false, () => pc.stopExternalAudio()),
              ],
            ]),
          ),
        ]),
      ),
    ]);
  }
}

/// Pick the channel whose sound to play: search all channels, or browse by category.
class SourceChooser extends StatefulWidget {
  const SourceChooser({super.key, required this.pick, required this.back, this.initialCategory});
  final ValueChanged<Channel> pick;
  final VoidCallback back;
  final String? initialCategory;
  @override
  State<SourceChooser> createState() => _SourceChooserState();
}

class _SourceChooserState extends State<SourceChooser> {
  final q = TextEditingController();
  String query = '';
  late String cat;

  @override
  void initState() {
    super.initState();
    final favs = AppStore.shared.favIds('live');
    cat = favs.isNotEmpty ? '__fav' : (widget.initialCategory ?? '');
  }

  @override
  Widget build(BuildContext context) {
    final lib = Library.shared;
    final favs = AppStore.shared.favIds('live').map((id) => lib.channelById[id]).whereType<Channel>().toList();
    final cats = [if (favs.isNotEmpty) Category('__fav', isAndroid ? 'المفضلة' : '⭐ المفضلة'), ...lib.catalog.liveCats];
    final needle = query.trim().toLowerCase();
    final List<Channel> list = needle.length >= 2
        ? lib.catalog.live.where((c) => c.name.toLowerCase().contains(needle)).take(80).toList()
        : cat == '__fav'
            ? favs
            : lib.channels(cat);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Tap(onTap: widget.back, glass: true, blur: 0, radius: isAndroid ? iconButtonSize / 2 : 20,
            child: SizedBox(width: isAndroid ? iconButtonSize : 40, height: isAndroid ? iconButtonSize : 40, child: const Icon(Icons.arrow_forward_rounded))),
        const SizedBox(width: 12),
        isAndroid
            ? Expanded(child: Text('اختر القناة اللي تبي صوتها'.tw, style: th(24, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis))
            : Text('اختر القناة اللي تبي صوتها'.tw, style: th(24, w: 500)),
      ]),
      const SizedBox(height: 10),
      if (isTv)
        TvField(controller: q, label: 'ابحث في كل القنوات', onChanged: (v) => setState(() => query = v))
      else
      TextField(
        controller: q,
        autofocus: true,
        style: th(16),
        onChanged: (v) => setState(() => query = v),
        decoration: InputDecoration(
          hintText: 'ابحث في كل القنوات',
          hintStyle: th(15, color: AppColors.text3),
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: Colors.black.withValues(alpha: 0.35),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      ),
      const SizedBox(height: 10),
      if (needle.length < 2)
        SizedBox(
          height: isAndroid && !isTv ? 52 : 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cats.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => Center(
              child: GlassButton(blur: 0, 
                icon: isAndroid && cats[i].id == '__fav' ? Icons.star_rounded : null,
                label: cats[i].name,
                size: 14,
                tint: cats[i].id == cat ? AppColors.purple : null,
                onTap: () => setState(() => cat = cats[i].id),
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      Expanded(
        child: list.isEmpty
            ? EmptyState(icon: Icons.tv_off_rounded, text: isAndroid && needle.length >= 2 ? 'ما لقينا قناة بهذا الاسم' : 'ما فيه قنوات')
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final ch = list[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Tap(
                      onTap: () => widget.pick(ch),
                      radius: 12,
                      scale: 1.01,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          SizedBox(width: 60, height: 36, child: NetImage(ch.logo, fit: BoxFit.contain, cacheWidth: 120, fallback: const Icon(Icons.tv_rounded, color: AppColors.text3))),
                          const SizedBox(width: 12),
                          Expanded(child: Text('${ch.number}  ${ch.name}', style: th(16), maxLines: 1, overflow: TextOverflow.ellipsis)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
  }
}
