import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../core/tv_field.dart';
import '../core/ui.dart';
import '../services/library.dart';
import '../services/store.dart';
import 'follow_setup.dart';
import 'egg.dart';
import 'home.dart';
import 'live.dart';
import 'other.dart';
import 'phone_link.dart';
import 'vod.dart';

/// Black wallpaper with a glow in the theme colour, used behind every page.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.current.value;
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: Colors.black),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 450),
        // Android: the wallpaper fills the screen. The switcher's own layout lets the picture keep its
        // 16:9 shape, which left a hard-edged black band down each side of a (wider) phone screen.
        layoutBuilder: isAndroid
            ? (current, previous) => Stack(fit: StackFit.expand, children: [...previous, if (current != null) current])
            : AnimatedSwitcher.defaultLayoutBuilder,
        child: t.glow == null
            // PNG cleaned by tool/clean_bg.py; medium = linear filtering, which keeps the colour-key guard intact.
            ? Image.asset('assets/art/bg-home.png', key: const ValueKey('orange'), fit: BoxFit.cover, filterQuality: FilterQuality.medium)
            : _TintedWallpaper(key: ValueKey(t.id), glow: t.glow!),
      ),
      if (child != null) child!,
    ]);
  }
}

/// The orange wallpaper recoloured once per theme and kept in memory, so nothing is filtered per frame.
class _TintedWallpaper extends StatelessWidget {
  const _TintedWallpaper({super.key, required this.glow});
  final Color glow;

  static String? _key;
  static Future<ui.Image>? _image;

  static Future<ui.Image> _render(Color glow) async {
    final data = await rootBundle.load('assets/art/bg-home.png');
    final codec = await instantiateImageCodec(data.buffer.asUint8List());
    final src = (await codec.getNextFrame()).image;
    // The glow is orange, so red carries its brightness: every channel becomes red x the theme glow colour.
    final r = glow.r, g = glow.g, b = glow.b;
    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..colorFilter = ColorFilter.matrix([r, 0, 0, 0, 0, g, 0, 0, 0, 0, b, 0, 0, 0, 0, 0, 0, 0, 1, 0]);
    final rec = PictureRecorder();
    Canvas(rec).drawImage(src, Offset.zero, paint);
    final out = await rec.endRecording().toImage(src.width, src.height);
    src.dispose();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final key = glow.toARGB32().toRadixString(16);
    if (_key != key) {
      _key = key;
      _image = _render(glow);
    }
    return FutureBuilder<ui.Image>(
      future: _image,
      builder: (context, snap) => snap.hasData
          ? RawImage(image: snap.data, fit: BoxFit.cover, filterQuality: FilterQuality.medium)
          : const SizedBox.expand(),
    );
  }
}

class RootView extends StatefulWidget {
  const RootView({super.key});
  @override
  State<RootView> createState() => _RootViewState();
}

class _RootViewState extends State<RootView> {
  final store = AppStore.shared;
  String? _loadedFor;

  @override
  void initState() {
    super.initState();
    store.addListener(_onStore);
    _onStore();
  }

  void _onStore() {
    final a = store.active;
    if (a?.id != _loadedFor) {
      _loadedFor = a?.id;
      Library.shared.load(a);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget page;
    if (store.accounts.isEmpty) {
      page = const WelcomeView();
    } else if (!store.settings.askedName) {
      page = const NameSetupView();
    } else if (!store.settings.askedFollows) {
      page = const FollowSetupView();
    } else {
      page = const Shell();
    }
    return Scaffold(body: AppBackground(child: page));
  }
}

/// Top tab bar + pages (each page keeps its state when switching tabs).
class Shell extends StatefulWidget {
  const Shell({super.key});
  static final tab = ValueNotifier<int>(0);
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  final _rowKey = GlobalKey();
  final _tabKeys = List.generate(7, (_) => GlobalKey());
  Rect? _lensFrom, _lensTo;
  late final AnimationController _lensMotion = AnimationController.unbounded(vsync: this)..addListener(() => setState(() {}));
  FragmentShader? _lensShader;
  static const tabs = [
    ('الرئيسية', Icons.home_rounded),
    ('مباشر', Icons.live_tv_rounded),
    ('أفلام', Icons.movie_rounded),
    ('مسلسلات', Icons.video_library_rounded),
    ('المفضلة', Icons.star_rounded),
    ('بحث', Icons.search_rounded),
    ('الإعدادات', Icons.settings_rounded),
  ];
  final _built = <int>{0};

  @override
  void initState() {
    super.initState();
    FragmentProgram.fromAsset('shaders/nav_lens.frag').then((program) {
      if (mounted) setState(() => _lensShader = program.fragmentShader());
    }).catchError((Object _) {});
    // FZYTV_NAV_DEMO=<ms> cycles the tabs on a timer (for capturing the glass lens in motion).
    final demo = int.tryParse(Platform.environment['FZYTV_NAV_DEMO'] ?? '');
    if (demo != null) {
      const order = [1, 0, 3, 1, 6, 0];
      _demo = Timer.periodic(Duration(milliseconds: demo), (t) => Shell.tab.value = order[(t.tick - 1) % order.length]);
    }
  }
  Timer? _demo;

  @override
  void dispose() {
    _demo?.cancel();
    _lensMotion.dispose();
    super.dispose();
  }

  /// Where the lens is this frame: springs between tabs and stretches with the speed of travel.
  Rect? _lensRect() {
    if (_lensTo == null) return null;
    final t = _lensMotion.value.clamp(0.0, 1.0);
    final rect = Rect.lerp(_lensFrom, _lensTo, t)!;
    final travel = (_lensTo!.center.dx - _lensFrom!.center.dx).abs();
    final stretch = 1 + math.min(0.22, travel / 850) * math.sin(math.pi * t);
    return Rect.fromCenter(center: rect.center, width: rect.width * stretch, height: rect.height / stretch);
  }

  void _measureLens(int tab) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || Shell.tab.value != tab) return;
      final row = _rowKey.currentContext?.findRenderObject() as RenderBox?;
      final item = _tabKeys[tab].currentContext?.findRenderObject() as RenderBox?;
      if (row == null || item == null || !row.hasSize || !item.hasSize) return;
      final offset = item.localToGlobal(Offset.zero, ancestor: row);
      final rect = offset & item.size;
      if (_lensTo == rect) return;
      final current = _lensFrom == null ? rect : Rect.lerp(_lensFrom, _lensTo, _lensMotion.value.clamp(0.0, 1.0))!;
      setState(() { _lensFrom = current; _lensTo = rect; });
      _lensMotion.animateWith(SpringSimulation(const SpringDescription(mass: 1, stiffness: 280, damping: 22), 0, 1, 0));
    });
  }

  /// The status badge floats at the left of the tab bar; a phone is too narrow for that, so it sits beside it.
  Widget _topBar(Widget bar) => isAndroidPhone
      // The tabs keep their full width; the badge is a small round mark here (its text would push the
      // first tab off the screen), and the tab row shrinks rather than overflow on a narrow screen.
      ? Row(children: [
          const SizedBox(width: Gap.l),
          Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: bar)),
          const SizedBox(width: Gap.m),
          const StatusBadge(compact: true),
          const SizedBox(width: Gap.l),
        ])
      : Stack(alignment: Alignment.center, children: [
          bar,
          const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.only(left: 24), child: StatusBadge())),
        ]);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Shell.tab,
      builder: (context, tab, _) {
        _built.add(tab);
        _measureLens(tab);
        return Column(children: [
          const SizedBox(height: 18),
          _topBar(Center(
              child: Glass(
                radius: 40,
                padding: const EdgeInsets.all(6),
                child: Builder(builder: (context) {
                  final lens = _lensRect();
                  Widget row({Key? key, bool interactive = false}) => Row(key: key, mainAxisSize: MainAxisSize.min, children: [
                        for (var i = 0; i < tabs.length; i++)
                          // The lens copy uses the same Tap wrapper (inert) so every label lines up to the pixel.
                          _TabItem(key: interactive ? _tabKeys[i] : null, label: tabs[i].$1, icon: tabs[i].$2, selected: tab == i,
                              // The TV remote needs something focused to start from.
                              autofocus: isTv && interactive && i == 0,
                              onTap: interactive ? () => Shell.tab.value = i : null),
                      ]);
                  final radius = lens == null ? 0.0 : lens.height / 2;
                  return Stack(children: [
                    // The labels are drawn once: outside the lens by this row, inside it by the lens.
                    ClipPath(
                      clipper: _OutsideLens(lens, radius),
                      child: row(key: _rowKey, interactive: true),
                    ),
                    if (lens != null)
                      Positioned.fromRect(
                        rect: lens,
                        child: IgnorePointer(child: _NavLens(shader: _lensShader, radius: radius, content: Stack(clipBehavior: Clip.none, children: [
                          Positioned(left: -lens.left, top: -lens.top, child: row()),
                        ]))),
                      ),
                  ]);
                }),
              ),
            )),
          Expanded(
            child: IndexedStack(index: tab, children: [
              for (var i = 0; i < tabs.length; i++) _built.contains(i) ? _page(i) : const SizedBox.shrink(),
            ]),
          ),
        ]);
      },
    );
  }

  Widget _page(int i) => switch (i) {
        0 => const HomeView(),
        1 => const LiveView(),
        2 => const MoviesView(),
        3 => const SeriesView(),
        4 => const FavoritesView(),
        5 => const SearchView(),
        _ => const SettingsView(),
      };
}

class _TabItem extends StatelessWidget {
  const _TabItem({super.key, required this.label, required this.icon, required this.selected, this.onTap, this.autofocus = false});
  final bool autofocus;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        autofocus: autofocus,
        radius: 34,
        scale: 1.02,
        child: _TabLabel(label: label, icon: icon, selected: selected),
      );
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.label, required this.icon, required this.selected});
  final String label;
  final IconData icon;
  final bool selected;

  @override
  Widget build(BuildContext context) => Padding(
        // Phone: a taller tab, closer to a real touch target.
        padding: EdgeInsets.symmetric(horizontal: 18, vertical: isAndroidPhone ? 14 : 9),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 19, color: selected ? Colors.white : AppColors.text2),
          const SizedBox(width: 7),
          Text(label.tw, style: th(17, w: selected ? 500 : 400, color: selected ? Colors.white : AppColors.text2)),
        ]),
      );
}

/// Clips the tab row to everything outside the lens, so no label is drawn twice.
class _OutsideLens extends CustomClipper<Path> {
  _OutsideLens(this.lens, this.radius);
  final Rect? lens;
  final double radius;

  @override
  Path getClip(Size size) {
    final all = Path()..addRect(Offset.zero & size);
    if (lens == null) return all;
    return Path.combine(PathOperation.difference, all, Path()..addRRect(RRect.fromRectAndRadius(lens!, Radius.circular(radius))));
  }

  @override
  bool shouldReclip(_OutsideLens old) => old.lens != lens || old.radius != radius;
}

/// Liquid-glass lens. [content] is the part of the tab row under the lens, already aligned 1:1;
/// the shader leaves the middle untouched and bends only a thin band at the rim.
class _NavLens extends StatelessWidget {
  const _NavLens({this.shader, required this.radius, required this.content});
  final FragmentShader? shader;
  final double radius;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final r = BorderRadius.circular(radius);
    // The near-invisible fill makes the filtered area exactly the lens; without it the engine
    // only hands the shader the box around the glyphs, and the rim maths lands in the wrong place.
    Widget inside = ClipRRect(borderRadius: r, child: Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: Color(0x01000000)),
      content,
    ]));
    if (shader != null && ImageFilter.isShaderFilterSupported) {
      shader!.setFloat(2, radius * dpr);
      inside = ImageFiltered(imageFilter: ImageFilter.shader(shader!), child: inside);
    }
    return Stack(fit: StackFit.expand, children: [
      // Body: a faint frosted fill, lighter at the top.
      DecoratedBox(decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
          Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.07), Colors.white.withValues(alpha: 0.12),
        ], stops: const [0, 0.55, 1]),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 3))],
      )),
      inside,
      // Rim: thin light edge, brighter along the top (specular), and a soft top highlight.
      DecoratedBox(decoration: BoxDecoration(
        borderRadius: r,
        border: Border.all(color: Colors.white.withValues(alpha: 0.30), width: 0.8),
      )),
      Positioned(left: radius * 0.45, right: radius * 0.45, top: 1.5, height: 10, child: DecoratedBox(decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Colors.white.withValues(alpha: 0.38), Colors.white.withValues(alpha: 0)]),
      ))),
    ]);
  }
}

/// Small "updating…" / error badge.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, this.compact = false});

  /// Phone: a round mark only. Tapping the warning shows the message with a way to try again.
  final bool compact;

  static void _explain(BuildContext context, String error) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(error, style: th(16)),
        action: SnackBarAction(label: 'حاول مرة ثانية', onPressed: () => Library.shared.load(AppStore.shared.active, force: true)),
      ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Library.shared,
        builder: (context, _) {
          final lib = Library.shared;
          if (compact) {
            if (!lib.loading && lib.error == null) return const SizedBox(width: 48);
            return Tooltip(
              message: lib.loading ? (lib.catalog.isEmpty ? 'جاري تحميل القوائم…' : 'جاري التحديث…') : lib.error!,
              child: Tap(
                onTap: lib.loading ? null : () => _explain(context, lib.error!),
                glass: true,
                radius: 24,
                child: SizedBox(
                  width: 48, height: 48,
                  child: Center(
                    child: lib.loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 22),
                  ),
                ),
              ),
            );
          }
          if (lib.loading) {
            return Glass(
              radius: 30,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text(lib.catalog.isEmpty ? 'جاري تحميل القوائم…' : 'جاري التحديث…', style: th(14)),
              ]),
            );
          }
          if (lib.error != null) {
            return Tooltip(
              message: lib.error!,
              child: Glass(
                radius: 30,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 17),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(lib.error!, style: th(14, color: Colors.amber), overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),
            );
          }
          return const SizedBox.shrink();
        },
      );
}

/// First launch: nothing set up yet.
class WelcomeView extends StatelessWidget {
  const WelcomeView({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            EggTrigger(
              child: Row(mainAxisSize: MainAxisSize.min, textDirection: TextDirection.ltr, children: [
                Icon(Icons.live_tv_rounded, size: 48, color: AppColors.accent),
                const SizedBox(width: 12),
                Text('FzyTV', style: th(46, w: 500)),
              ]),
            ),
            const SizedBox(height: 8),
            Text('أضف اشتراكك عشان تبدأ'.tw, style: th(22, color: AppColors.text2)),
            const SizedBox(height: 28),
            // The TV adds the subscription from the phone (QR) or by typing with the remote.
            if (isTv)
              const Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                PhoneLinkPanel(),
                SizedBox(width: 24),
                SizedBox(width: 560, child: AddAccountForm()),
              ])
            else
              const SizedBox(width: 560, child: AddAccountForm()),
          ]),
        ),
      );
}

/// Add an account by typing it (Xtream Codes or an M3U link), or restore a backup.
class AddAccountForm extends StatefulWidget {
  const AddAccountForm({super.key, this.onDone});
  final VoidCallback? onDone;
  @override
  State<AddAccountForm> createState() => _AddAccountFormState();
}

class _AddAccountFormState extends State<AddAccountForm> {
  var kind = AccountKind.xtream;
  final name = TextEditingController(), server = TextEditingController(), user = TextEditingController();
  final pass = TextEditingController(), epg = TextEditingController();
  String? error;

  void _save() {
    final a = Account.make(name: name.text, kind: kind, server: server.text, username: user.text, password: pass.text, epg: epg.text);
    if (a == null) {
      setState(() => error = !isAndroid
          ? 'تأكد من الرابط واسم المستخدم وكلمة السر'
          : server.text.trim().isEmpty
              ? (kind == AccountKind.xtream ? 'اكتب رابط السيرفر، مثل http://host:port' : 'اكتب رابط قائمة M3U')
              : 'اكتب اسم المستخدم وكلمة السر كما وصلتك من مزوّد الاشتراك');
      return;
    }
    AppStore.shared.add(a);
    widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: 26,
      padding: const EdgeInsets.all(26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SegmentedButton<AccountKind>(
          segments: const [
            ButtonSegment(value: AccountKind.xtream, label: Text('Xtream Codes')),
            ButtonSegment(value: AccountKind.m3u, label: Text('رابط M3U')),
          ],
          selected: {kind},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => kind = s.first),
        ),
        const SizedBox(height: 14),
        Field(controller: name, label: 'اسم الحساب (اختياري)'),
        Field(controller: server, label: kind == AccountKind.xtream ? 'رابط السيرفر  http://host:port' : 'رابط قائمة M3U', ltr: true),
        if (kind == AccountKind.xtream) ...[
          Field(controller: user, label: 'اسم المستخدم', ltr: true),
          Field(controller: pass, label: 'كلمة السر', ltr: true, obscure: true, onSubmit: _save),
        ] else
          Field(controller: epg, label: 'رابط دليل البرامج XMLTV (اختياري)', ltr: true, onSubmit: _save),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: isAndroid
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Padding(padding: EdgeInsets.only(top: 3), child: Icon(Icons.error_outline_rounded, size: 18, color: Colors.redAccent)),
                    const SizedBox(width: Gap.s),
                    Expanded(child: Text(error!, style: th(15, color: Colors.redAccent, height: 1.5))),
                  ])
                : Text(error!, style: th(15, color: Colors.redAccent)),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: FilledButton.icon(
            onPressed: _save,
            style: isAndroid && !isTv ? FilledButton.styleFrom(minimumSize: const Size(0, 52)) : null,
            icon: Icon(isAndroid ? Icons.check_rounded : Icons.check), label: Text('حفظ', style: th(17, w: 500)))),
          if (!isTv) const SizedBox(width: 12),
          if (!isTv) OutlinedButton.icon(
            onPressed: () => restoreBackup(context),
            style: isAndroid ? OutlinedButton.styleFrom(minimumSize: const Size(0, 52)) : null,
            icon: Icon(isAndroid ? Icons.settings_backup_restore_rounded : Icons.restore),
            label: Text('استرجاع نسخة احتياطية', style: th(15)),
          ),
        ]),
      ]),
    );
  }
}

class Field extends StatelessWidget {
  const Field({super.key, required this.controller, required this.label, this.ltr = false, this.obscure = false, this.onSubmit, this.autofocus = false, this.onChanged});
  final TextEditingController controller;
  final String label;
  final bool ltr, obscure, autofocus;
  final VoidCallback? onSubmit;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => isTv
      ? TvField(controller: controller, label: label, ltr: ltr, obscure: obscure, autofocus: autofocus, onChanged: onChanged, onSubmit: onSubmit)
      : Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          controller: controller,
          obscureText: obscure,
          autofocus: autofocus,
          onChanged: onChanged,
          textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
          // Android: links, user names and passwords are typed as they are (no auto-capital, no auto-correct),
          // and Next moves down the form.
          keyboardType: isAndroid && ltr ? (obscure ? TextInputType.visiblePassword : TextInputType.url) : null,
          autocorrect: !(isAndroid && ltr),
          enableSuggestions: !(isAndroid && ltr),
          textCapitalization: TextCapitalization.none,
          textInputAction: isAndroid ? (onSubmit != null ? TextInputAction.done : TextInputAction.next) : null,
          style: th(16),
          onSubmitted: (_) => onSubmit?.call(),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: th(15, color: AppColors.text2),
            filled: true,
            fillColor: Colors.black.withValues(alpha: 0.35),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
      );
}

/// First launch: "what should we call you?" (can be changed later in settings).
class NameSetupView extends StatefulWidget {
  const NameSetupView({super.key});
  @override
  State<NameSetupView> createState() => _NameSetupViewState();
}

class _NameSetupViewState extends State<NameSetupView> {
  final name = TextEditingController();

  void _done(bool save) {
    final s = AppStore.shared;
    if (save) s.settings.userName = name.text.trim();
    s.settings.askedName = true;
    s.changed();
  }

  @override
  // Scrolls so the phone keyboard never covers the text box.
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: SizedBox(
          width: 560,
          child: Glass(
            radius: 30,
            padding: const EdgeInsets.all(40),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!isAndroid) ...[
                Icon(Icons.person_add_alt_1_rounded, size: 60, color: AppColors.purple),
                const SizedBox(height: 14),
              ],
              Text('وش نناديك؟'.tw, style: th(40, w: 500)),
              const SizedBox(height: 6),
              Text('يطلع اسمك في الشاشة الرئيسية، وتقدر تغيّره من الإعدادات', textAlign: TextAlign.center, style: th(17, color: AppColors.text2)),
              const SizedBox(height: 20),
              Field(controller: name, label: 'اسمك', autofocus: true, onSubmit: () => _done(true)),
              const SizedBox(height: 14),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                FilledButton(onPressed: () => _done(true), child: Text('تم', style: th(17, w: 500))),
                const SizedBox(width: 14),
                TextButton(onPressed: () => _done(false), child: Text('تخطي', style: th(17))),
              ]),
            ]),
          ),
        ),
        ),
      );
}
