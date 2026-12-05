import 'package:flutter/material.dart';

import '../core/ui.dart';
import 'cast_media.dart';
import 'cast_service.dart';

/// Android phone: the "send to TV" sheet. Lists the TVs found, sends the stream, and controls the TV.
/// [onCasting] runs once the TV accepted the stream (the player screen pauses the phone's playback).
Future<void> showCastSheet(BuildContext context,
    {required String url, required String title, required bool live, VoidCallback? onCasting}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xF2161618),
    // The phone is in landscape: a sheet as wide as the screen is a long empty strip. Keep it a column.
    constraints: const BoxConstraints(maxWidth: 600),
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => CastSheet(url: url, title: title, live: live, onCasting: onCasting),
  );
}

class CastSheet extends StatefulWidget {
  const CastSheet({super.key, required this.url, required this.title, required this.live, this.onCasting, this.service});
  final String url, title;
  final bool live;
  final VoidCallback? onCasting;

  /// Tests pass their own; the app uses [CastService.shared].
  final CastService? service;

  @override
  State<CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<CastSheet> {
  late final CastService cast = widget.service ?? CastService.shared;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!cast.active) cast.discover();
  }

  @override
  void dispose() {
    cast.stopDiscovery();
    super.dispose();
  }

  Future<void> _send(CastDevice d) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await cast.cast(d, url: widget.url, title: widget.title, live: widget.live);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
    if (err == null) widget.onCasting?.call();
  }

  Future<void> _mirror() async {
    final ok = await cast.openMirroring();
    if (!ok && mounted) setState(() => _error = 'ما قدرنا نفتح إعدادات انعكاس الشاشة. افتحها من الإعدادات السريعة في الجوال (Smart View / Cast).');
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListenableBuilder(
          listenable: cast,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                const Icon(Icons.cast_rounded, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(child: Text('عرض على التلفاز', style: th(19, w: 500))),
                if (!cast.active)
                  cast.searching
                      ? const SizedBox(width: 48, height: 48, child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))))
                      : IconButton(tooltip: 'بحث مرة ثانية', onPressed: cast.discover, icon: const Icon(Icons.refresh_rounded)),
              ]),
              const SizedBox(height: Gap.s),
              if (cast.active) _controls() else ..._deviceList(),
              if (_error != null || (cast.message != null && cast.state == CastState.error)) ...[
                const SizedBox(height: Gap.m),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.error_outline_rounded, size: 18, color: Colors.orangeAccent)),
                  const SizedBox(width: Gap.s),
                  Expanded(child: Text(_error ?? cast.message!, style: th(14, color: Colors.orangeAccent, height: 1.5))),
                ]),
              ],
              const Divider(height: 28, color: Colors.white24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.screen_share_rounded),
                title: Text('انعكاس الشاشة', style: th(16, w: 500)),
                subtitle: Text('للتلفزيونات اللي ما تظهر فوق: يعرض شاشة الجوال كاملة على التلفاز.', style: th(13, color: AppColors.text2)),
                onTap: _mirror,
              ),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _deviceList() {
    final list = cast.devices;
    if (list.isEmpty) {
      if (cast.searching) {
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.m),
            child: Text('ندوّر على أجهزة Chromecast وتلفزيونات DLNA على نفس شبكة Wi-Fi…', style: th(14, color: AppColors.text2, height: 1.5)),
          ),
        ];
      }
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.m),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.tv_off_rounded, color: AppColors.text3),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('ما لقينا تلفاز', style: th(16, w: 500)),
                const SizedBox(height: Gap.xs),
                Text('تأكد أن الجوال والتلفاز على نفس شبكة Wi-Fi وأن التلفاز شغّال، ثم ابحث مرة ثانية.', style: th(14, color: AppColors.text2, height: 1.5)),
                const SizedBox(height: Gap.m),
                GlassButton(blur: 0, size: 15, icon: Icons.refresh_rounded, label: 'ابحث مرة ثانية', onTap: cast.discover),
              ]),
            ),
          ]),
        ),
      ];
    }
    return [
      for (final d in list)
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: !_busy,
          leading: Icon(d.kind == CastKind.chromecast
              ? Icons.cast_rounded
              : (d.dlna?.manufacturer == 'FzyTV' ? Icons.tablet_android_rounded : Icons.tv_rounded)),
          title: Text(d.name, style: th(16, w: 500)),
          subtitle: Text(d.detail, style: th(13, color: AppColors.text2)),
          trailing: _busy && cast.device?.key == d.key ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: () => _send(d),
        ),
    ];
  }

  Widget _controls() {
    final d = cast.device!;
    final connecting = cast.state == CastState.connecting;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(connecting ? 'جاري الاتصال بـ ${d.name}…' : 'يعرض الآن على ${d.name}', style: th(15, w: 500)),
      if (cast.media != null) Text(cast.media!.title, style: th(13, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 14),
      Wrap(spacing: 12, runSpacing: 10, children: [
        GlassButton(
          blur: 0,
          size: 15,
          icon: cast.state == CastState.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
          label: cast.state == CastState.paused ? 'تشغيل' : 'إيقاف مؤقت',
          onTap: connecting ? null : cast.togglePause,
        ),
        GlassButton(blur: 0, size: 15, icon: Icons.stop_rounded, label: 'إيقاف وقطع الاتصال', onTap: cast.disconnect),
        if (cast.sourceUrl != widget.url && !connecting)
          GlassButton(blur: 0, size: 15, icon: Icons.send_rounded, label: 'أرسل هذا البث', onTap: () => _send(d)),
      ]),
      const SizedBox(height: 8),
      Text('خلّ التطبيق مفتوحًا والجوال على نفس الشبكة: البث يمرّ عبر الجوال.', style: th(13, color: AppColors.text2, height: 1.5)),
    ]);
  }
}
