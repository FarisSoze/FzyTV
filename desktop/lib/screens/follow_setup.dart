import 'package:flutter/material.dart';

import '../core/platform.dart';
import '../core/tv_field.dart';
import '../core/ui.dart';
import '../services/clubs.dart';
import '../services/follow_catalog.dart';
import '../services/matches.dart';
import '../services/store.dart';
import 'follow_widgets.dart';

/// Choose the competitions and clubs shown on the home match list.
/// Used on first launch and from Settings ("Matches I follow").
class FollowSetupView extends StatefulWidget {
  const FollowSetupView({super.key, this.onDone, this.loadData = true, this.initialQuery, this.initialExpanded});
  final VoidCallback? onDone;

  /// False in tests: use ClubCatalog.shared.clubs as it is, no network.
  final bool loadData;
  final String? initialQuery, initialExpanded;

  @override
  State<FollowSetupView> createState() => _FollowSetupViewState();
}

class _FollowSetupViewState extends State<FollowSetupView> {
  late final modes = {...AppStore.shared.settings.competitionModes};
  late final clubs = {...AppStore.shared.settings.followedClubs};
  late final search = TextEditingController(text: widget.initialQuery ?? '');
  final searchFocus = FocusNode();
  final scroll = ScrollController();
  late String? expanded = widget.initialExpanded;

  List<ClubOption> get catalog => ClubCatalog.shared.clubs;

  @override
  void initState() {
    super.initState();
    ClubCatalog.shared.addListener(_changed);
    if (widget.loadData) {
      MatchesService.shared.refresh();
      ClubCatalog.shared.load(modes.keys.toSet());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ClubCatalog.shared.removeListener(_changed);
    search.dispose();
    searchFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _finish({required bool save}) {
    final store = AppStore.shared;
    if (save) {
      store.settings
        ..competitionModes = {...modes}
        ..followedClubs = {...clubs};
    }
    store.settings.askedFollows = true;
    store.changed();
    widget.onDone?.call();
  }

  void _escape() {
    if (search.text.isNotEmpty) {
      setState(search.clear);
    } else if (expanded != null) {
      setState(() => expanded = null);
    }
  }

  // Phone keyboard open: keep only the search box and the results, so nothing overflows.
  // Scaffold hides the keyboard inset from MediaQuery; the LayoutBuilder rebuilds when the keyboard
  // resizes the page, and the window says whether the keyboard is up.
  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, _) => _page(context, isAndroidPhone && View.of(context).viewInsets.bottom > 0));

  Widget _page(BuildContext context, bool typing) {
    final query = search.text.trim();
    return CallbackShortcuts(
      bindings: backBindings(_escape),
      child: FocusScope(
        // All the glass cards share one backdrop read.
        child: BackdropGroup(child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 26, 28, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // Same number of children either way, so the search box keeps its focus (and the keyboard).
              typing ? const SizedBox.shrink() : _header(),
              SizedBox(height: typing ? 0 : 16),
              KeyedSubtree(key: _searchKey, child: _searchField()),
              const SizedBox(height: 14),
              if (ClubCatalog.shared.loading && catalog.isEmpty)
                const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator(minHeight: 2)),
              Expanded(child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: query.isEmpty ? _competitions() : _results(query),
              )),
              SizedBox(height: typing ? 0 : 14),
              typing ? const SizedBox.shrink() : _bottomBar(),
            ]),
          ),
        ))),
      ),
    );
  }

  Widget _header() => Row(children: [
        Container(
          width: 52, height: 52,
          decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.accent.withValues(alpha: 0.16),
              border: Border.all(color: AppColors.accent.withValues(alpha: 0.5))),
          child: const Icon(Icons.sports_soccer_rounded, color: AppColors.accent, size: 28),
        ),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('وش تتابع؟'.tw, style: th(32, w: 500)),
          Text('اضغط البطاقة لمتابعة البطولة كاملة، أو «أندية» لمباريات أنديتك فقط. النادي اللي تتابعه يظهر في كل بطولة يلعبها.',
              style: th(15, color: AppColors.text2)),
        ])),
      ]);

  final _searchKey = GlobalKey();
  Widget _searchField() => isAndroidTv
      ? TvField(controller: search, label: 'ابحث عن نادي بالعربي أو الإنجليزي… الهلال، Real Madrid', onChanged: (_) => setState(() {}))
      : TextField(
        controller: search,
        focusNode: searchFocus,
        onChanged: (_) => setState(() {}),
        style: th(17),
        decoration: InputDecoration(
          hintText: 'ابحث عن نادي بالعربي أو الإنجليزي… الهلال، Real Madrid',
          hintStyle: th(16, color: AppColors.text3),
          prefixIcon: const Icon(Icons.search_rounded, color: AppColors.text2),
          suffixIcon: search.text.isEmpty ? null : IconButton(
            tooltip: 'مسح', icon: const Icon(Icons.close_rounded), onPressed: () => setState(search.clear)),
          filled: true,
          fillColor: Colors.black.withValues(alpha: 0.4),
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30),
              borderSide: const BorderSide(color: AppColors.accent, width: 1.6)),
        ),
      );

  Widget _competitions() {
    final leagues = followCompetitions.where((c) => !c.cup).toList();
    final cups = followCompetitions.where((c) => c.cup).toList();
    Widget grid(List<FollowCompetition> items) => CompetitionGrid(
          items: items,
          expanded: expanded,
          cardBuilder: (c, _) => CompetitionCard(
            competition: c,
            mode: modes[c.slug],
            clubCount: followedIn(c.slug, clubs, catalog),
            expanded: expanded == c.slug,
            onToggle: () => setState(() => toggleWhole(c.slug, modes, clubs, catalog)),
            onExpand: () => setState(() => expanded = expanded == c.slug ? null : c.slug),
          ),
          panelBuilder: _panel,
        );
    return ListView(key: const ValueKey('competitions'), controller: scroll, padding: const EdgeInsets.only(top: 4, bottom: 8), children: [
      const SectionTitle('الدوريات', icon: Icons.stadium_rounded),
      grid(leagues),
      const SizedBox(height: 6),
      const SectionTitle('الكؤوس والبطولات القارية', icon: Icons.emoji_events_rounded),
      grid(cups),
    ]);
  }

  Widget _panel(FollowCompetition c) {
    final list = clubsIn(c.slug, catalog);
    final all = modes[c.slug] == 'all';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: Colors.black.withValues(alpha: 0.42),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Crest(c.logo, size: 34, asset: c.asset, badge: c.badge, icon: c.cup ? Icons.emoji_events_rounded : Icons.sports_soccer_rounded),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('أندية ${c.arabic}', style: th(18, w: 500)),
            Text(all ? 'تتابع البطولة كاملة. اختر نادي لتصير «أنديتي فقط».' : 'اختر الأندية اللي تبي مبارياتها',
                style: th(13.5, color: AppColors.text2)),
          ])),
          IconButton(tooltip: 'إغلاق', onPressed: () => setState(() => expanded = null), icon: const Icon(Icons.expand_less_rounded)),
        ]),
        const SizedBox(height: 10),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(ClubCatalog.shared.loading ? 'جاري تحميل الأندية…' : 'ما لقينا أندية لهذه البطولة الحين.',
                textAlign: TextAlign.center, style: th(15, color: AppColors.text3)),
          )
        else
          ClubGrid(clubs: list, selected: clubs,
              onTap: (k) => setState(() => toggleClub(k.id, modes, clubs, catalog, inLeague: c.slug))),
      ]),
    );
  }

  Widget _results(String query) {
    final found = searchClubs(catalog, query, {...modes.keys}).take(80).toList();
    return ListView(key: const ValueKey('results'), padding: const EdgeInsets.only(top: 4, bottom: 8), children: [
      SectionTitle(found.isEmpty ? 'ما فيه نتائج' : 'الأندية (${found.length})', icon: Icons.search_rounded),
      if (found.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(ClubCatalog.shared.loading ? 'جاري تحميل الأندية…' : 'جرّب اسم ثاني، بالعربي أو الإنجليزي.',
              textAlign: TextAlign.center, style: th(16, color: AppColors.text3)),
        )
      else
        ClubGrid(clubs: found, selected: clubs, onTap: (k) => setState(() => toggleClub(k.id, modes, clubs, catalog))),
    ]);
  }

  Widget _bottomBar() => Glass(
        radius: 26,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(children: [
          const Icon(Icons.playlist_add_check_rounded, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Text(followSummary(modes, clubs, catalog), key: ValueKey(followSummary(modes, clubs, catalog)),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: th(15.5, color: Colors.white)),
          )),
          const SizedBox(width: 12),
          TextButton(onPressed: () => _finish(save: false), child: Text('تخطّي', style: th(16, color: AppColors.text2))),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => _finish(save: true),
            icon: const Icon(Icons.check_rounded),
            label: Text('تم', style: th(17, w: 500)),
            style: FilledButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14)),
          ),
        ]),
      );
}
