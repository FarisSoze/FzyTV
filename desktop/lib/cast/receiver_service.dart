import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../core/platform.dart';
import '../player/controller.dart';
import '../player/player_screen.dart';
import '../services/link_server.dart';
import '../services/store.dart';
import 'dlna_renderer.dart';

/// Android tablet / TV box: receiver mode. While the app is open (and the setting is on) it shows up on the Wi-Fi
/// as a DLNA renderer named "FzyTV - <device name>", so a phone's cast sheet can send it a match. The received
/// URL (the phone's relay, which already adds the player's User-Agent) plays in the normal player screen.
class ReceiverService extends ChangeNotifier implements RendererTarget {
  ReceiverService._();
  static final ReceiverService shared = ReceiverService._();

  /// Android only; never started on Windows, Tizen or webOS.
  static bool get supported => Platform.isAndroid;

  static const _platform = MethodChannel('fzytv/platform');
  static const _cast = MethodChannel('fzytv/cast');

  DlnaRenderer? _renderer;
  NavigatorState? Function()? _navigator;
  AppLifecycleListener? _lifecycle;
  Timer? _tick;
  bool _foreground = true;

  String deviceName = 'Android';

  /// True on a tablet (smallest width 600 dp or more): receiver mode is on by default there and on TV boxes.
  bool tablet = false;

  /// This device's UDN once started, so its own cast sheet can leave it out.
  String? udn;

  /// A short message for the screen ("a phone took control"), cleared after a few seconds.
  final ValueNotifier<String?> notice = ValueNotifier(null);
  Timer? _noticeTimer;

  // The received stream on screen.
  Route<void>? _route;
  PlayItem? _item;
  PlayerController? _pc;
  ReceivedMedia? _media;

  String get friendlyName => 'FzyTV - $deviceName';

  bool get defaultOn => isAndroidTv || tablet;

  /// The setting, or the device default when the viewer never touched it.
  bool get enabled => AppStore.shared.settings.receiveFromPhone ?? defaultOn;

  bool get running => _renderer?.running ?? false;

  /// Called once from main() after runApp; [navigator] opens the player.
  Future<void> init(NavigatorState? Function() navigator) async {
    if (!supported || _lifecycle != null) return;
    _navigator = navigator;
    try {
      final info = await _platform.invokeMapMethod<String, dynamic>('deviceInfo');
      final name = (info?['name'] as String? ?? '').trim();
      if (name.isNotEmpty) deviceName = name;
      tablet = ((info?['smallestWidthDp'] as num?) ?? 0) >= 600;
    } catch (_) {}
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _foreground = true;
        refresh();
      },
      onPause: () {
        _foreground = false;
        refresh();
      },
    );
    // Wi-Fi may come later or change address: check now and then.
    _tick ??= Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    await refresh();
  }

  /// Starts or stops the renderer to match the setting, the app state and the Wi-Fi address.
  Future<void> refresh() async {
    if (!supported || _navigator == null) return;
    final want = enabled && _foreground;
    final r = _renderer;
    if (!want) {
      if (r != null) await _stop();
      return;
    }
    final ip = await LinkServer.localIP();
    if (ip == null) {
      if (r != null) await _stop();
      return;
    }
    if (r != null && r.running && r.host == ip && r.name == friendlyName) return;
    if (r != null) await _stop();
    final id = udn ??= await _loadUdn();
    final renderer = DlnaRenderer(udn: id, name: friendlyName, target: this, httpPort: 49494);
    try {
      await _cast.invokeMethod('receiverLock', true);
    } catch (_) {}
    if (await renderer.start(ip)) {
      _renderer = renderer;
    } else {
      try {
        await _cast.invokeMethod('receiverLock', false);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _stop() async {
    final r = _renderer;
    _renderer = null;
    await r?.stop();
    try {
      await _cast.invokeMethod('receiverLock', false);
    } catch (_) {}
    notifyListeners();
  }

  Future<String> _loadUdn() async {
    final f = File('${AppStore.shared.dataDir.path}${Platform.pathSeparator}receiver_udn.txt');
    try {
      final s = (await f.readAsString()).trim();
      if (s.startsWith('uuid:')) return s;
    } catch (_) {}
    final id = DlnaRenderer.newUdn();
    try {
      await f.writeAsString(id);
    } catch (_) {}
    return id;
  }

  void _say(String text) {
    notice.value = text;
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 5), () => notice.value = null);
  }

  // ---- the player screen ----

  /// The player screen calls this in initState: true when [item] is the received stream, and then the phone controls [pc].
  bool attach(PlayItem item, PlayerController pc) {
    if (!identical(item, _item)) return false;
    _pc = pc;
    return true;
  }

  void detach(PlayerController pc) {
    if (!identical(_pc, pc)) return;
    _pc = null;
    _item = null;
    _route = null;
  }

  // ---- RendererTarget: what the phone asks ----

  @override
  void load(ReceivedMedia media, String from) {
    _media = media;
    _say('جوال${from.isEmpty ? '' : ' ($from)'} يتحكم في العرض الآن: ${media.title}');
  }

  @override
  void play() {
    final m = _media;
    if (m == null) return;
    final pc = _pc;
    if (pc != null && _currentUrl == m.url) {
      if (!pc.isPlaying) pc.togglePause();
      return;
    }
    _openPlayer(m);
  }

  String? get _currentUrl => switch (_item) {
        PlayLive(:final channel) => channel.url,
        PlayMovie(:final movie) => movie.url,
        _ => null,
      };

  void _openPlayer(ReceivedMedia m) {
    final nav = _navigator?.call();
    if (nav == null) return;
    _closePlayer(nav);
    final id = 'cast-${stableId(m.url)}';
    final item = m.live
        ? PlayLive(Channel(id: id, name: m.title, categoryId: '', url: m.url, number: 0), const [])
        : PlayMovie(Movie(id: id, name: m.title, categoryId: '', url: m.url));
    _item = item;
    final route = playerRoute(item);
    _route = route;
    nav.push(route);
  }

  void _closePlayer(NavigatorState nav) {
    final r = _route;
    _route = null;
    _item = null;
    _pc = null;
    if (r == null || !r.isActive) return;
    if (r.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(r);
    }
  }

  @override
  void pause() {
    final pc = _pc;
    if (pc != null && pc.isPlaying) pc.togglePause();
  }

  @override
  void stop() {
    final nav = _navigator?.call();
    if (nav != null) _closePlayer(nav);
  }

  @override
  void seek(double seconds) {
    final pc = _pc;
    if (pc == null || pc.live) return;
    pc.seekBy(seconds - pc.time);
  }

  @override
  void setVolume(int volume) => _pc?.setVolume(volume);

  @override
  bool get playing => _pc?.isPlaying ?? false;

  @override
  bool get open => _pc != null;

  @override
  double get position => _pc?.time ?? 0;

  @override
  double get duration => _pc?.length ?? 0;

  @override
  int get volume => _pc?.volume ?? AppStore.shared.settings.volume;
}
