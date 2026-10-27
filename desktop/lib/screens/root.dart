import 'dart:ui';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../core/models.dart';
import '../core/ui.dart';
import '../services/library.dart';
import '../services/clubs.dart';
import '../services/fold.dart';
import '../services/matches.dart';
import '../services/store.dart';
import 'home.dart';
import 'live.dart';
import 'other.dart';
import 'vod.dart';

/// Black-and-orange wallpaper used behind every page.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Colors.black),
        Image.asset('assets/art/bg-home.jpg', fit: BoxFit.cover),
        if (child != null) child!,
      ]);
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
  }

  @override
  void dispose() {
    _lensMotion.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Shell.tab,
      builder: (context, tab, _) {
        _built.add(tab);
        _measureLens(tab);
        return Column(children: [
          const SizedBox(height: 18),
          Stack(alignment: Alignment.center, children: [
            Center(
              child: Glass(
                radius: 40,
                padding: const EdgeInsets.all(6),
                child: Stack(children: [
                  Row(key: _rowKey, mainAxisSize: MainAxisSize.min, children: [
                    for (var i = 0; i < tabs.length; i++)
                      _TabItem(key: _tabKeys[i], label: tabs[i].$1, icon: tabs[i].$2, selected: tab == i, onTap: () => Shell.tab.value = i),
                  ]),
                  if (_lensTo != null)
                    Builder(builder: (context) {
                      final t = _lensMotion.value.clamp(0.0, 1.0);
                      final rect = Rect.lerp(_lensFrom, _lensTo, t)!;
                      final travel = (_lensTo!.center.dx - _lensFrom!.center.dx).abs();
                      final stretch = 1 + math.min(0.22, travel / 850) * math.sin(math.pi * t);
                      final width = rect.width * stretch;
                      return Positioned(
                        left: rect.center.dx - width / 2, top: rect.center.dy - rect.height / stretch / 2,
                        width: width, height: rect.height / stretch,
                        child: IgnorePointer(child: _NavLens(shader: _lensShader)),
                      );
                    }),
                  IgnorePointer(child: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (var i = 0; i < tabs.length; i++)
                      Opacity(opacity: tab == i ? 1 : 0,
                        child: _TabLabel(label: tabs[i].$1, icon: tabs[i].$2, selected: tab == i)),
                  ])),
                ]),
              ),
            ),
            const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.only(left: 24), child: StatusBadge())),
          ]),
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
  const _TabItem({super.key, required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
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
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 19, color: selected ? Colors.white : AppColors.text2),
          const SizedBox(width: 7),
          Text(label.tw, style: th(17, w: selected ? 500 : 400, color: selected ? Colors.white : AppColors.text2)),
        ]),
      );
}

class _NavLens extends StatelessWidget {
  const _NavLens({this.shader});
  final FragmentShader? shader;

  ImageFilter _filter(double width, double height) {
    if (shader != null && ImageFilter.isShaderFilterSupported) {
      shader!..setFloat(0, width)..setFloat(1, height);
      return ImageFilter.shader(shader!);
    }
    return ImageFilter.blur(sigmaX: 8, sigmaY: 8);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) => ClipRRect(
        borderRadius: BorderRadius.circular(34),
        child: BackdropFilter(
          filter: _filter(size.maxWidth, size.maxHeight),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(34),
              gradient: LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Colors.white.withValues(alpha: 0.29), Colors.white.withValues(alpha: 0.10), Colors.white.withValues(alpha: 0.20)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.44)),
              boxShadow: [BoxShadow(color: Colors.white.withValues(alpha: 0.20), blurRadius: 8, spreadRadius: -3)],
            ),
          ),
        ),
      ));
}

/// Small "updating…" / error badge.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Library.shared,
        builder: (context, _) {
          final lib = Library.shared;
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
            Row(mainAxisSize: MainAxisSize.min, textDirection: TextDirection.ltr, children: [
              const Icon(Icons.live_tv_rounded, size: 48, color: AppColors.accent),
              const SizedBox(width: 12),
              Text('FzyTV', style: th(46, w: 500)),
            ]),
            const SizedBox(height: 8),
            Text('أضف اشتراكك عشان تبدأ'.tw, style: th(22, color: AppColors.text2)),
            const SizedBox(height: 28),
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
      setState(() => error = 'تأكد من الرابط واسم المستخدم وكلمة السر');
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
        if (error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(error!, style: th(15, color: Colors.redAccent))),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: Text('حفظ', style: th(17, w: 500)))),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: () => restoreBackup(context),
            icon: const Icon(Icons.restore),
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
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          controller: controller,
          obscureText: obscure,
          autofocus: autofocus,
          onChanged: onChanged,
          textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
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
  Widget build(BuildContext context) => Center(
        child: SizedBox(
          width: 560,
          child: Glass(
            radius: 30,
            padding: const EdgeInsets.all(40),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.person_add_alt_1_rounded, size: 60, color: AppColors.purple),
              const SizedBox(height: 14),
              Text('وش نناديك؟'.tw, style: th(40, w: 500)),
              const SizedBox(height: 6),
              Text('يطلع اسمك في الشاشة الرئيسية، وتقدر تغيّره من الإعدادات', style: th(17, color: AppColors.text2)),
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
      );
}

/// Choose the competitions and clubs shown on the home match list.
class FollowSetupView extends StatefulWidget {
  const FollowSetupView({super.key, this.onDone});
  final VoidCallback? onDone;

  @override
  State<FollowSetupView> createState() => _FollowSetupViewState();
}

class _FollowSetupViewState extends State<FollowSetupView> {
  late final modes = {...AppStore.shared.settings.competitionModes};
  late final clubs = {...AppStore.shared.settings.followedClubs};
  final competitionSearch = TextEditingController(), clubSearch = TextEditingController();
  int step = 0;

  static const english = <String, String>{
    'ksa.1': 'Saudi Pro League', 'ksa.kings.cup': 'King’s Cup', 'afc.champions': 'AFC Champions League',
    'eng.1': 'Premier League', 'esp.1': 'La Liga', 'uefa.champions': 'UEFA Champions League',
    'ita.1': 'Serie A', 'ger.1': 'Bundesliga', 'fra.1': 'Ligue 1',
    'uefa.europa': 'Europa League', 'fifa.world': 'World Cup', 'fifa.worldq.afc': 'World Cup Qualifiers Asia',
  };

  @override
  void initState() {
    super.initState();
    MatchesService.shared.addListener(_matchesChanged);
    MatchesService.shared.refresh();
    ClubCatalog.shared.addListener(_matchesChanged);
    ClubCatalog.shared.load(modes.keys.toSet());
  }

  void _matchesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    MatchesService.shared.removeListener(_matchesChanged);
    ClubCatalog.shared.removeListener(_matchesChanged);
    competitionSearch.dispose();
    clubSearch.dispose();
    super.dispose();
  }

  void _save() {
    final store = AppStore.shared;
    store.settings
      ..competitionModes = {...modes}
      ..followedClubs = {...clubs}
      ..askedFollows = true;
    store.changed();
    widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final query = foldedWords(fold(competitionSearch.text)).toList();
    final visibleLeagues = MatchesService.leagues.where((league) {
      final text = fold('${league.$2} ${english[league.$1] ?? ''}');
      return query.every(text.contains);
    }).toList();
    final visibleClubs = searchClubs(ClubCatalog.shared.clubs, clubSearch.text, modes.keys.toSet());
    return Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: Glass(radius: 28, padding: const EdgeInsets.all(28), child: Column(children: [
        Text(step == 0 ? 'وش تتابع من بطولات؟' : 'وش أنديتك؟', style: th(30, w: 500)),
        const SizedBox(height: 8),
        Text(step == 0 ? 'اختر كل المباريات أو مباريات أنديتك لكل بطولة' : 'النادي اللي تتابعه يظهر في الدوري والكأس وآسيا',
            style: th(16, color: AppColors.text2)),
        const SizedBox(height: 14),
        Field(controller: step == 0 ? competitionSearch : clubSearch,
            label: step == 0 ? 'ابحث عن بطولة بالعربي أو الإنجليزي' : 'ابحث عن نادي بالعربي أو الإنجليزي',
            onChanged: (_) => setState(() {})),
        Expanded(child: ListView(children: step == 0 ? [
          for (final league in visibleLeagues)
            Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Glass(
              radius: 16, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(children: [
                Checkbox(value: modes.containsKey(league.$1), onChanged: (on) => setState(() {
                  if (on == true) { modes[league.$1] = 'all'; } else { modes.remove(league.$1); }
                })),
                Expanded(child: Text('${league.$2}\n${english[league.$1] ?? ''}', style: th(16))),
                if (modes.containsKey(league.$1)) SegmentedButton<String>(
                  segments: const [ButtonSegment(value: 'all', label: Text('كل المباريات')),
                    ButtonSegment(value: 'clubs', label: Text('أنديتي فقط'))],
                  selected: {modes[league.$1]!},
                  onSelectionChanged: (value) => setState(() => modes[league.$1] = value.first),
                ),
              ]),
            )),
        ] : [
          if (ClubCatalog.shared.loading) const LinearProgressIndicator(),
          if (!ClubCatalog.shared.loading && visibleClubs.isEmpty)
            Padding(padding: const EdgeInsets.all(20), child: Text('ما لقينا أندية. جرّب بحث ثاني أو تخطّ هذه الخطوة.', style: th(16))),
          for (final club in visibleClubs)
            ListTile(
              onTap: () => setState(() { clubs.contains(club.id) ? clubs.remove(club.id) : clubs.add(club.id); }),
              leading: SizedBox(width: 36, height: 36, child: NetImage(club.logo, fit: BoxFit.contain,
                fallback: const Icon(Icons.shield_outlined))),
              title: Text(club.arabic, style: th(16)),
              subtitle: Text(club.name, style: th(13, color: AppColors.text2)),
              trailing: Icon(clubs.contains(club.id) ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                color: clubs.contains(club.id) ? AppColors.accent : AppColors.text3),
            ),
        ])),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (step == 1) TextButton(onPressed: () => setState(() => step = 0), child: const Text('رجوع')),
          TextButton(onPressed: () => step == 0 ? setState(() => step = 1) : _save(), child: const Text('تخطي')),
          const SizedBox(width: 12),
          FilledButton(onPressed: () => step == 0 ? setState(() => step = 1) : _save(),
              child: Text(step == 0 ? 'التالي' : 'حفظ ومتابعة', style: th(17, w: 500))),
        ]),
      ])),
    ));
  }
}
