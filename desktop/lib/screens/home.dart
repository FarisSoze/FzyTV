import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/conn_status.dart';
import '../core/models.dart';
import '../core/ui.dart';
import '../player/controller.dart';
import '../player/player_screen.dart';
import '../services/library.dart';
import '../services/match_channels.dart';
import '../services/matches.dart';
import '../services/store.dart';
import 'follow_setup.dart';
import 'live.dart';
import 'root.dart';

class HomeView extends StatefulWidget {
  const HomeView({super.key});
  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final matches = MatchesService.shared;
  Timer? _timer, _connTimer;
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    matches.refresh();
    _timer = Timer.periodic(const Duration(seconds: 90), (_) => matches.refresh(force: matches.top.any((m) => m.state == MatchState.live)));
    // Load the guide for the matches' channels before anyone taps one.
    matches.addListener(_prefetch);
    Library.shared.addListener(_prefetch);
    AppStore.shared.addListener(_prefetch);
    _prefetch();
    // Connection count: every 60 s while home is on screen, and when the window comes back.
    _connTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && Shell.tab.value == 0 && (ModalRoute.of(context)?.isCurrent ?? true) && !PlayerController.anyOpen) {
        Library.shared.refreshConnections();
      }
    });
    _life = AppLifecycleListener(onResume: Library.shared.refreshConnections);
  }

  void _prefetch() => MatchChannelFinder.shared.prefetch(matches.followed.take(4).toList());

  @override
  void dispose() {
    matches.removeListener(_prefetch);
    Library.shared.removeListener(_prefetch);
    AppStore.shared.removeListener(_prefetch);
    _timer?.cancel();
    _connTimer?.cancel();
    _life?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Library.shared, matches, AppStore.shared]),
      builder: (context, _) {
        final lib = Library.shared;
        final followed = matches.followed;
        final top = followed.take(4).toList();
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(48, 26, 48, 40),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Greeting(),
            const SizedBox(height: 26),
            SizedBox(
              height: 270,
              child: Row(children: [
                Expanded(
                    child: BigCard(
                        title: 'البث المباشر', subtitle: 'قنواتك في مكان واحد', detail: '${lib.catalog.live.length} قناة',
                        icon: Icons.live_tv_rounded, image: 'card-live.jpg', badge: 'مباشر الآن', onTap: () => Shell.tab.value = 1)),
                const SizedBox(width: 26),
                Expanded(
                    child: BigCard(
                        title: 'المسلسلات', subtitle: 'حكايات تستحق المتابعة', detail: '${lib.catalog.series.length} مسلسل',
                        icon: Icons.video_library_rounded, image: 'card-series.jpg', onTap: () => Shell.tab.value = 3)),
                const SizedBox(width: 26),
                Expanded(
                    child: BigCard(
                        title: 'الأفلام', subtitle: 'أفلام لكل الأذواق', detail: '${lib.catalog.movies.length} فيلم',
                        icon: Icons.movie_rounded, image: 'card-movies.jpg', onTap: () => Shell.tab.value = 2)),
              ]),
            ),
            const SizedBox(height: 30),
            Row(children: [
              Text('المباريات القادمة'.tw, style: th(26, w: 500)),
              const SizedBox(width: 12),
              if (matches.loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const Spacer(),
              if (followed.isNotEmpty)
                Tap(
                  onTap: () => _showAll(context),
                  glass: true,
                  radius: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('عرض الكل', style: th(16, w: 500)),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_left_rounded, size: 20),
                  ]),
                ),
            ]),
            const SizedBox(height: 14),
            if (top.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(matches.loading ? 'جاري جلب المباريات…' : 'ما فيه مباريات لأنديتك وبطولاتك خلال اليومين الجاية',
                      style: th(17, color: AppColors.text3)),
                  if (!matches.loading) Padding(padding: const EdgeInsets.only(top: 12), child:
                    OutlinedButton.icon(onPressed: () => Navigator.of(context).push(fadeRoute(
                        Scaffold(body: AppBackground(child: FollowSetupView(onDone: () => Navigator.of(context).pop()))))),
                      icon: const Icon(Icons.tune_rounded), label: const Text('غيّر البطولات والأندية'))),
                ]),
              )
            else
              SizedBox(
                height: 170,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                  itemCount: top.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 20),
                  itemBuilder: (_, i) => Tap(onTap: () => openMatch(context, top[i]), glass: true, radius: 22, child: MatchCard(match: top[i])),
                ),
              ),
          ]),
        );
      },
    );
  }

  Future<void> _showAll(BuildContext context) async {
    final m = await Navigator.of(context).push<Match>(fadeRoute(const AllMatchesView()));
    if (m != null && context.mounted) openMatch(context, m);
  }
}

PageRoute<T> fadeRoute<T>(Widget page) => PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    );

/// Opens the channel finder for a match; after the player closes it comes back to the same list.
Future<void> openMatch(BuildContext context, Match m) async {
  while (context.mounted) {
    final pick = await Navigator.of(context).push<(Channel, List<Channel>)>(fadeRoute(MatchChannelPicker(match: m)));
    if (pick == null || !context.mounted) return;
    await openPlayer(context, PlayLive(pick.$1, pick.$2));
  }
}

// MARK: Greeting

class Greeting extends StatelessWidget {
  const Greeting({super.key});

  @override
  Widget build(BuildContext context) {
    final h = DateTime.now().hour;
    final (text, icon) = h >= 4 && h < 12
        ? ('صــبـاح الـخــــيـر', Icons.wb_sunny_rounded)
        : h >= 12 && h < 18
            ? ('مــسـاء الـخــــيـر', Icons.wb_twilight_rounded)
            : ('مــسـاء الـخــــيـر', Icons.nightlight_round);
    return ListenableBuilder(
      listenable: Listenable.merge([AppStore.shared, Library.shared]),
      builder: (context, _) {
        final store = AppStore.shared, lib = Library.shared;
        final name = store.settings.userName.trim();
        final acc = store.active;
        return Row(children: [
          Icon(icon, size: 34, color: AppColors.accent),
          const SizedBox(width: 14),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name.isEmpty ? text : '$text ، ${name.stretched(5)}', style: th(34, w: 500)),
            const SizedBox(height: 2),
            Row(children: [
              Text('كل ما تحب، في مكان واحد', style: th(16, color: AppColors.text2)),
              if (acc != null) ...[
                Text('  ·  ', style: th(16, color: AppColors.text3)),
                Builder(builder: (_) {
                  final s = SubscriptionStatus.make(lib.accountInfo?.expiry ?? lib.catalog.expiry,
                      isM3u: acc.kind == AccountKind.m3u, known: lib.accountInfo != null || acc.kind == AccountKind.m3u);
                  return Text('اشتراكك: ${s.text}', style: th(16, color: s.color.withValues(alpha: 0.9)));
                }),
              ],
            ]),
          ]),
          const Spacer(),
          if (acc != null)
            Builder(builder: (_) {
              final s = ConnStatus.make(
                  xtream: acc.kind == AccountKind.xtream,
                  active: lib.accountInfo?.activeConnections,
                  max: lib.accountInfo?.maxConnections,
                  httpError: lib.accountError,
                  playing: PlayerController.anyOpen);
              return s == null ? const SizedBox.shrink() : ConnPill(status: s);
            }),
        ]);
      },
    );
  }
}

/// "N اتصال من M" pill at the far end of the greeting line.
class ConnPill extends StatelessWidget {
  const ConnPill({super.key, required this.status});
  final ConnStatus status;

  @override
  Widget build(BuildContext context) {
    final c = status.color;
    return Glass(
      radius: 30,
      tint: status.tone == ConnTone.normal ? null : c.withValues(alpha: 0.35),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(status.tone == ConnTone.denied ? Icons.block_rounded : Icons.people_alt_rounded, size: 18, color: c),
        const SizedBox(width: 8),
        Text(status.text, style: th(16, w: 500, color: c)),
        if (status.hint != null) ...[
          Text('  ·  ', style: th(14, color: AppColors.text3)),
          Text(status.hint!, style: th(14, color: c.withValues(alpha: 0.85))),
        ],
      ]),
    );
  }
}

class SubscriptionStatus {
  SubscriptionStatus(this.text, this.color);
  final String text;
  final Color color;

  static const _months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

  static SubscriptionStatus make(DateTime? expiry, {required bool isM3u, required bool known}) {
    if (isM3u) return SubscriptionStatus('قائمة M3U', AppColors.text2);
    if (expiry == null) return known ? SubscriptionStatus('بدون تاريخ انتهاء', Colors.greenAccent) : SubscriptionStatus('…', AppColors.text2);
    final days = expiry.difference(DateTime.now()).inHours / 24;
    final date = '${expiry.day} ${_months[expiry.month - 1]}';
    if (days < 0) return SubscriptionStatus('منتهي · $date', Colors.redAccent);
    final d = days.ceil();
    return SubscriptionStatus('باقي $d يوم · $date', d <= 7 ? Colors.orangeAccent : Colors.greenAccent);
  }
}

// MARK: Cards

class BigCard extends StatelessWidget {
  const BigCard({super.key, required this.title, required this.subtitle, required this.detail, required this.icon, required this.image, this.badge, required this.onTap});
  final String title, subtitle, detail, image;
  final IconData icon;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const r = 26.0;
    return Tap(
      onTap: onTap,
      radius: r,
      scale: 1.03,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(r),
        child: Stack(fit: StackFit.expand, children: [
          Image.asset('assets/art/$image', fit: BoxFit.cover),
          // soft black fade around the edges: gives the picture depth
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(radius: 0.95, colors: [Colors.transparent, Color(0x33000000), Color(0xCC000000)], stops: [0.45, 0.75, 1]),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0x22000000), Color(0xCC000000)]),
            ),
          ),
          Positioned(
            left: 22, right: 22, bottom: 18,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Icon(icon, size: 32, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(title.tw, style: th(30, w: 500), maxLines: 1)),
                  Text(subtitle, style: th(15, color: Colors.white.withValues(alpha: 0.85)), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              Text(detail, style: th(12, color: Colors.white.withValues(alpha: 0.55))),
            ]),
          ),
          if (badge != null)
            Positioned(
              top: 16, left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.sensors_rounded, size: 16, color: Colors.white),
                  const SizedBox(width: 5),
                  Text(badge!, style: th(14, w: 500)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

class MatchCard extends StatelessWidget {
  const MatchCard({super.key, required this.match});
  final Match match;

  String get _day {
    final now = DateTime.now(), d = match.date;
    final today = DateTime(now.year, now.month, now.day), day = DateTime(d.year, d.month, d.day);
    final diff = day.difference(today).inDays;
    if (diff == 0) return 'اليوم';
    if (diff == 1) return 'غداً';
    if (diff == -1) return 'أمس';
    const names = ['الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
    return names[d.weekday - 1];
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 370,
      height: 140,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(children: [
          Row(children: [
            SizedBox(width: 20, height: 20, child: NetImage(match.leagueLogo, fit: BoxFit.contain)),
            const SizedBox(width: 6),
            Expanded(child: Text(match.league, style: th(13, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis)),
            Transform.scale(scale: 0.8, child: BroadcasterBadge(name: match.regional)),
          ]),
          const SizedBox(height: 8),
          Expanded(
            child: Row(children: [
              _team(match.home),
              SizedBox(width: 110, child: _center()),
              _team(match.away),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _center() {
    if (match.state == MatchState.live) {
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        // Follows the card's direction, so each score sits on its own team's side.
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(match.home.score ?? '0', style: th(26, w: 500)),
          Text(' - ', style: th(26, w: 500)),
          Text(match.away.score ?? '0', style: th(26, w: 500)),
        ]),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 7, height: 7, decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle)),
            const SizedBox(width: 5),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(match.clock.isEmpty ? 'مباشر' : match.clock, style: th(13, w: 500, color: Colors.redAccent)),
            ),
          ]),
        ),
      ]);
    }
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Text(fmtTime(match.date), style: th(22, w: 500)),
      Text(_day, style: th(13, color: AppColors.text2)),
    ]);
  }

  Widget _team(Team t) => Expanded(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(
            width: 38, height: 38,
            child: NetImage(t.logo, fit: BoxFit.contain, fallback: const Icon(Icons.shield_rounded, size: 28, color: AppColors.text3)),
          ),
          const SizedBox(height: 4),
          Text(MatchesService.arabic(t.name), style: th(14, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      );
}

/// The channel that carries the match: "SSC", "beIN SPORTS".
class BroadcasterBadge extends StatelessWidget {
  const BroadcasterBadge({super.key, required this.name});
  final String? name;

  @override
  Widget build(BuildContext context) {
    final n = name;
    if (n == null) return const SizedBox.shrink();
    if (n.toLowerCase().contains('bein')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          color: const Color(0xFF8C40BF),
          child: Row(mainAxisSize: MainAxisSize.min, textDirection: TextDirection.ltr, children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text('bein', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14))),
            Container(
              color: const Color(0xFF5C218C),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: const Text('SPORTS', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
            ),
          ]),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(20)),
      child: Text(n, style: const TextStyle(fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, fontSize: 15)),
    );
  }
}

/// Window close (×) button used on full-window pages.
class CloseButtonX extends StatelessWidget {
  const CloseButtonX({super.key});
  @override
  Widget build(BuildContext context) => Tap(
        onTap: () => Navigator.of(context).maybePop(),
        glass: true,
        radius: 22,
        child: const SizedBox(width: 44, height: 44, child: Icon(Icons.close_rounded, size: 22)),
      );
}

class AllMatchesView extends StatelessWidget {
  const AllMatchesView({super.key});

  @override
  Widget build(BuildContext context) {
    final matches = MatchesService.shared;
    return Scaffold(
      body: AppBackground(
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
          child: Focus(
            autofocus: true,
            child: ListenableBuilder(
              listenable: Listenable.merge([matches, AppStore.shared]),
              builder: (context, _) => SingleChildScrollView(
                padding: const EdgeInsets.all(44),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Text('كل المباريات القادمة'.tw, style: th(34, w: 500)), const Spacer(), const CloseButtonX()]),
                  const SizedBox(height: 24),
                  Wrap(spacing: 20, runSpacing: 20, children: [
                    for (final m in matches.followed)
                      Tap(
                        onTap: () => Navigator.of(context).pop(m),
                        glass: true,
                        radius: 22,
                        child: MatchCard(match: m),
                      ),
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// MARK: Which channels show this match?

/// Shows the channels that carry the match (found by [MatchChannelFinder]):
/// the channel picked last time for this competition; "sure" = both team names in a programme at kick-off
/// (or in the channel name); then the regional broadcaster's channels; "maybe" = one team on a broadcaster
/// channel; then other sports channels.
/// The list shows at once; the guide groups fill in as the guide arrives.
class MatchChannelPicker extends StatefulWidget {
  const MatchChannelPicker({super.key, required this.match});
  final Match match;
  @override
  State<MatchChannelPicker> createState() => _MatchChannelPickerState();
}

class _MatchChannelPickerState extends State<MatchChannelPicker> {
  final finder = MatchChannelFinder.shared;
  bool scanning = true;

  Match get match => widget.match;

  @override
  void initState() {
    super.initState();
    finder.ensure(match).whenComplete(() {
      if (mounted) setState(() => scanning = false);
    });
  }

  String _status(MatchChannels r) {
    final sure = r.sure;
    if (scanning && !r.done) return 'أدوّر في دليل البرامج عن القنوات اللي تنقلها… (${r.checked})';
    if (r.best != null) return 'لقيتها مؤكدة على ${sure.length} قناة، والأنسب ${r.best!.name}';
    if (sure.isNotEmpty) return 'لقيتها مؤكدة على ${sure.length} قناة';
    if (match.regional != null) return 'ما لقيتها مؤكدة في الدليل. الناقل الرسمي ${match.regional}، وقنواته تحت.';
    return 'ما لقيتها في دليل البرامج. هذي القنوات الرياضية في اشتراكك.';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: finder, builder: (context, _) => _build(context, finder.result(match)));

  Widget _build(BuildContext context, MatchChannels r) {
    final cands = r.candidates, sure = r.sure, maybe = r.maybe, regionalChannels = r.regional, others = r.others;
    final sections = <(String, List<Channel>)>[
      if (r.picked != null) ('قناتك المعتادة لهذي البطولة', [r.picked!]),
      if (sure.isNotEmpty) ('✓ تنقل المباراة حسب دليل البرامج', sure),
      if (regionalChannels.isNotEmpty && match.regional != null) ('قنوات ${match.regional} (الناقل الرسمي)', regionalChannels),
      if (maybe.isNotEmpty) ('ممكن تنقلها (فريق واحد في الدليل)', maybe),
      if (others.isNotEmpty) ('قنوات رياضية أخرى', others),
    ];

    return Scaffold(
      body: AppBackground(
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
          child: Padding(
            padding: const EdgeInsets.all(36),
            child: Glass(
              radius: 30,
              padding: const EdgeInsets.fromLTRB(34, 22, 34, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Align(alignment: AlignmentDirectional.centerEnd, child: CloseButtonX()),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _crest(match.home),
                  const SizedBox(width: 30),
                  Column(children: [
                    Text('${MatchesService.arabic(match.home.name)} × ${MatchesService.arabic(match.away.name)}', style: th(28, w: 500)),
                    Text('${match.league} · ${fmtTime(match.date)}', style: th(17, color: AppColors.text2)),
                    const SizedBox(height: 6),
                    BroadcasterBadge(name: match.regional),
                  ]),
                  const SizedBox(width: 30),
                  _crest(match.away),
                ]),
                const SizedBox(height: 14),
                Row(children: [
                  if (scanning && !r.done) const Padding(padding: EdgeInsets.only(left: 10), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
                  Expanded(child: Text(_status(r), style: th(16, color: AppColors.text2))),
                ]),
                const SizedBox(height: 8),
                Expanded(
                  child: cands.isEmpty
                      ? const EmptyState(icon: Icons.sports_soccer, text: 'ما لقيت قنوات رياضية في اشتراكك.\nدوّرها من تبويب المباشر.')
                      : ListView(children: [
                          for (final (title, list) in sections) ...[
                            Padding(padding: const EdgeInsets.fromLTRB(4, 16, 4, 6), child: Text(title, style: th(17, w: 500, color: AppColors.accent))),
                            for (final ch in list)
                              ChannelRow(channel: ch, onTap: () {
                                finder.remember(match, ch);
                                Navigator.of(context).pop((ch, list));
                              }),
                          ],
                        ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _crest(Team t) => SizedBox(
        width: 76, height: 76,
        child: NetImage(t.logo, fit: BoxFit.contain, fallback: const Icon(Icons.shield_rounded, size: 50, color: AppColors.text3)),
      );
}

