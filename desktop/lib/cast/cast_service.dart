import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/link_server.dart';
import 'cast_media.dart';
import 'cast_proxy.dart';
import 'dlna.dart';
import 'receiver_service.dart';

/// A TV the phone can send to.
class CastDevice {
  const CastDevice({required this.kind, required this.id, required this.name, this.detail = '', this.dlna});
  final CastKind kind;
  final String id, name, detail;
  final DlnaDevice? dlna;

  String get key => '${kind.name}:$id';
}

enum CastState { idle, connecting, playing, paused, error }

/// Android phone only: finds Google Cast and DLNA TVs and sends the playing stream to one of them.
/// Google Cast runs natively (channel `fzytv/cast`, CastBridge.kt); DLNA runs in Dart ([DlnaClient]).
/// The TV fetches the stream through [CastProxy] so it gets the player's User-Agent.
class CastService extends ChangeNotifier {
  CastService._() {
    if (supported) _channel.setMethodCallHandler(_onNative);
  }
  static final CastService shared = CastService._();

  /// Casting is offered on Android only (the phone app); other platforms never touch this class.
  static bool get supported => Platform.isAndroid;

  static const _channel = MethodChannel('fzytv/cast');
  final DlnaClient _dlna = DlnaClient();
  CastProxy? _proxy;

  final Map<String, CastDevice> _devices = {};
  List<CastDevice> get devices => _devices.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  bool searching = false;
  CastDevice? device;
  CastMedia? media;

  /// The player's own URL for the stream on the TV (before the Chromecast HLS switch and the proxy).
  String? sourceUrl;
  CastState state = CastState.idle;
  String? message;

  bool get active => device != null && state != CastState.idle;

  /// Starts (or repeats) the search for TVs on the Wi-Fi.
  Future<void> discover() async {
    if (!supported || searching) return;
    searching = true;
    message = null;
    _devices.removeWhere((_, d) => d.key != device?.key);
    notifyListeners();
    try {
      await _channel.invokeMethod('startDiscovery');
    } catch (_) {}
    await _withMulticast(() => _dlna.discover((d) {
          // A tablet in receiver mode finds itself: leave it out.
          if (d.id == ReceiverService.shared.udn) return;
          final fzy = d.manufacturer == 'FzyTV';
          _devices['dlna:${d.id}'] = CastDevice(
              kind: CastKind.dlna,
              id: d.id,
              name: d.name,
              detail: fzy ? 'جهاز FzyTV' : (d.manufacturer.isEmpty ? 'DLNA' : '${d.manufacturer} · DLNA'),
              dlna: d);
          notifyListeners();
        }, timeout: const Duration(seconds: 6)));
    searching = false;
    notifyListeners();
  }

  /// Stops searching (the sheet closed).
  Future<void> stopDiscovery() async {
    try {
      await _channel.invokeMethod('stopDiscovery');
    } catch (_) {}
  }

  Future<T> _withMulticast<T>(Future<T> Function() f) async {
    try {
      await _channel.invokeMethod('multicastLock', true);
    } catch (_) {}
    try {
      return await f();
    } finally {
      try {
        await _channel.invokeMethod('multicastLock', false);
      } catch (_) {}
    }
  }

  /// Sends [url] to [d]. Returns an error message for the viewer, or null on success.
  Future<String?> cast(CastDevice d, {required String url, required String title, required bool live}) async {
    final m = CastMedia.of(url, title: title, live: live, kind: d.kind);
    final why = m.unsupportedReason(d.kind);
    if (why != null) return why;
    device = d;
    media = m;
    sourceUrl = url;
    state = CastState.connecting;
    message = null;
    notifyListeners();
    try {
      final ip = await LinkServer.localIP();
      if (ip == null) throw Exception('الجوال غير متصل بشبكة Wi-Fi.');
      final proxy = _proxy ??= CastProxy();
      if (!await proxy.start(ip)) throw Exception('تعذّر تشغيل خادم البث على الجوال.');
      final sendUrl = proxy.wrap(m.url);
      try {
        await _channel.invokeMethod('keepAwake', true);
      } catch (_) {}
      if (d.kind == CastKind.chromecast) {
        await _channel.invokeMethod('load', {
          'routeId': d.id,
          'url': sendUrl,
          'title': title,
          'contentType': m.contentType,
          'live': live,
        });
      } else {
        await _dlna.load(d.dlna!, url: sendUrl, title: title, contentType: m.contentType, live: live);
      }
      state = CastState.playing;
      notifyListeners();
      return null;
    } catch (e) {
      final text = e is PlatformException ? (e.message ?? e.code) : e.toString().replaceFirst('Exception: ', '');
      await _end();
      state = CastState.error;
      message = 'تعذّر الإرسال إلى ${d.name}: $text';
      notifyListeners();
      return message;
    }
  }

  Future<void> togglePause() async {
    final d = device;
    if (d == null) return;
    final pause = state == CastState.playing;
    try {
      if (d.kind == CastKind.chromecast) {
        await _channel.invokeMethod(pause ? 'pause' : 'play');
      } else {
        pause ? await _dlna.pause(d.dlna!) : await _dlna.play(d.dlna!);
      }
      state = pause ? CastState.paused : CastState.playing;
    } catch (e) {
      message = 'لم يستجب التلفاز: $e';
    }
    notifyListeners();
  }

  /// Stops the stream on the TV and disconnects.
  Future<void> disconnect() async {
    final d = device;
    if (d != null) {
      try {
        if (d.kind == CastKind.chromecast) {
          await _channel.invokeMethod('disconnect');
        } else {
          await _dlna.stop(d.dlna!);
        }
      } catch (_) {}
    }
    await _end();
    state = CastState.idle;
    notifyListeners();
  }

  Future<void> _end() async {
    device = null;
    media = null;
    sourceUrl = null;
    try {
      await _channel.invokeMethod('keepAwake', false);
    } catch (_) {}
    await _proxy?.stop();
  }

  /// Opens Android's Cast / screen mirroring settings.
  Future<bool> openMirroring() async {
    try {
      return await _channel.invokeMethod<bool>('openMirroring') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<dynamic> _onNative(MethodCall call) async {
    final a = (call.arguments as Map?)?.cast<String, dynamic>() ?? const {};
    switch (call.method) {
      case 'routeAdded':
        final id = a['id'] as String;
        _devices['chromecast:$id'] = CastDevice(kind: CastKind.chromecast, id: id, name: a['name'] as String? ?? 'Chromecast', detail: a['description'] as String? ?? 'Google Cast');
        notifyListeners();
      case 'routeRemoved':
        final key = 'chromecast:${a['id']}';
        if (device?.key != key) _devices.remove(key);
        notifyListeners();
      case 'sessionEnded':
        if (device?.kind == CastKind.chromecast) {
          await _end();
          state = CastState.idle;
          notifyListeners();
        }
      case 'playerState':
        if (device?.kind != CastKind.chromecast) return null;
        final s = a['state'] as String?;
        if (s == 'playing' || s == 'buffering') state = CastState.playing;
        if (s == 'paused') state = CastState.paused;
        if (s == 'error') {
          state = CastState.error;
          message = 'التلفاز لم يستطع تشغيل هذا البث.';
        }
        notifyListeners();
    }
    return null;
  }
}
