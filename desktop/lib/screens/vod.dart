import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/platform.dart';
import '../core/models.dart';
import '../core/ui.dart';
import '../player/player_screen.dart';
import '../services/library.dart';
import '../services/store.dart';
import '../services/watch_progress.dart';
import '../services/xtream.dart';
import 'home.dart';
import 'live.dart';
import 'root.dart';

String? ratingBadge(String? r) {
  final v = double.tryParse(r ?? '');
  if (v == null || v <= 0) return null;
  final n = (v > 10 ? v / 10 : v).toStringAsFixed(1);
  // Android draws the star as an icon ([RatingLabel]); the font has no star of its own.
  return isAndroid ? n : '★ $n';
}

/// Android: a rating as a drawn star and the number, in one colour.
class RatingLabel extends StatelessWidget {
  const RatingLabel(this.text, {super.key, required this.size, required this.color});
  final String text;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.star_rounded, size: size + 2, color: color),
        const SizedBox(width: 3),
        Text(text, style: th(size, w: 500, color: color)),
      ]);
}

class PosterCard extends StatelessWidget {
  const PosterCard({super.key, required this.title, this.poster, this.badge, this.progress = 0, this.width = 170, this.showTitle = true});

  /// False on the detail pages (Android): the name is the page's heading, right beside the poster.
  final bool showTitle;
  final String title;
  final String? poster;
  final String? badge;
  final double progress;
  final double width;

  @override
  Widget build(BuildContext context) {
    final h = width * 1.5;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: width, height: h,
            child: Stack(fit: StackFit.expand, children: [
              Container(color: Colors.white.withValues(alpha: 0.06)),
              NetImage(poster, cacheWidth: (width * 2).round(),
                  // Android: the name is already under the picture, so a missing poster is a quiet film mark, not the name twice.
                  fallback: isAndroid
                      ? Center(child: Icon(Icons.movie_creation_outlined, size: width * 0.26, color: Colors.white.withValues(alpha: 0.16)))
                      : Center(child: Padding(padding: const EdgeInsets.all(10), child: Text(title, textAlign: TextAlign.center, style: th(15, color: AppColors.text2))))),
              if (badge != null)
                Positioned(
                  top: 8, left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(8)),
                    child: isAndroid
                        ? RatingLabel(badge!, size: 13, color: const Color(0xFFFFC94D))
                        : Text(badge!, style: th(12, w: 500, color: const Color(0xFFFFC94D))),
                  ),
                ),
              if (progress > 0)
                Positioned(left: 0, right: 0, bottom: 0, child: LinearProgressIndicator(value: progress, minHeight: 4, color: AppColors.accent, backgroundColor: Colors.black54)),
            ]),
          ),
        ),
        if (showTitle) ...[
          const SizedBox(height: 7),
          Text(title, style: th(15, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ]),
    );
  }
}

/// Category list + poster grid, shared by Movies and Series.
class _VodBrowser<T> extends StatelessWidget {
  const _VodBrowser({required this.cats, required this.selected, required this.onSelect, required this.items, required this.card, required this.emptyText, required this.icon, this.header, this.empty});

  /// Replaces the plain empty state (Android: placeholders while loading, retry after an error).
  final Widget? empty;
  final List<Category> cats;
  final String selected;
  final ValueChanged<String> onSelect;
  final List<T> items;
  final Widget Function(T) card;
  final String emptyText;
  final IconData icon;
  /// Shown above the grid (the Continue row).
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      SizedBox(width: 330, child: CategoryColumn(items: cats, selected: selected, onSelect: onSelect)),
      Expanded(
        child: items.isEmpty && header == null
            ? (empty ?? EmptyState(icon: icon, text: emptyText))
            : CustomScrollView(
                key: PageStorageKey('grid-$selected'),
                slivers: [
                  if (header != null) SliverToBoxAdapter(child: header),
                  if (items.isEmpty)
                    SliverFillRemaining(hasScrollBody: isAndroid, child: empty ?? EmptyState(icon: icon, text: emptyText))
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(30, 14, 20, 40),
                      sliver: SliverGrid.builder(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 196, mainAxisExtent: 300, crossAxisSpacing: 22, mainAxisSpacing: 22),
                        itemCount: items.length,
                        itemBuilder: (_, i) => card(items[i]),
                      ),
                    ),
                ],
              ),
      ),
    ]);
  }
}

/// "Continue" row: newest first, tap resumes, right-click / long-press removes.
class ContinueRow extends StatelessWidget {
  const ContinueRow({super.key, required this.title, required this.entries, required this.onOpen, required this.onRemove});
  final String title;
  final List<ContinueEntry> entries;
  final void Function(ContinueEntry) onOpen;
  final void Function(ContinueEntry) onRemove;

  static String subtitle(ContinueEntry e) {
    final ep = e.episode;
    final left = e.duration > 0 ? 'باقي ${((e.duration - e.position) / 60).ceil()} د' : null;
    if (ep == null) return left ?? '';
    final se = isAndroid ? 'م${ep.season} · ح${ep.number}' : 'S${ep.season} · E${ep.number}';
    return e.position > 0 ? '$se · ${ep.title}' : '$se · الحلقة التالية';
  }

  Future<void> _askRemove(BuildContext context, ContinueEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('إزالة «${e.name}» من «$title»؟', style: th(18, w: 500)),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text('إلغاء', style: th(15))),
          TextButton(autofocus: true, onPressed: () => Navigator.of(c).pop(true), child: Text('إزالة', style: th(15, color: AppColors.accent))),
        ],
      ),
    );
    if (ok == true) onRemove(e);
  }

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(30, 16, 30, 6), child: Text(title, style: th(22, w: 500))),
      SizedBox(
        height: 322,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 8),
          itemCount: entries.length,
          separatorBuilder: (_, __) => const SizedBox(width: 22),
          itemBuilder: (context, i) {
            final e = entries[i];
            return Tap(
              onTap: () => onOpen(e),
              onSecondary: () => _askRemove(context, e),
              radius: 14,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PosterCard(title: e.name, poster: e.poster, progress: e.fraction, width: 170),
                SizedBox(width: 170, child: Text(subtitle(e), style: th(13, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis)),
              ]),
            );
          },
        ),
      ),
    ]);
  }
}

class MoviesView extends StatefulWidget {
  const MoviesView({super.key});
  @override
  State<MoviesView> createState() => _MoviesViewState();
}

class _MoviesViewState extends State<MoviesView> {
  String selected = '__all';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Library.shared, AppStore.shared, WatchProgress.shared]),
      builder: (context, _) {
        final lib = Library.shared, store = AppStore.shared;
        final favs = store.favIds('movie').map((id) => lib.movieById[id]).whereType<Movie>().toList();
        final cats = [
          if (favs.isNotEmpty) favCategory,
          const Category('__all', 'كل الأفلام'),
          ...lib.catalog.movieCats,
        ];
        final list = switch (selected) { '__fav' => favs, '__all' => lib.catalog.movies, _ => lib.movies(selected) };
        final acc = store.active?.id ?? '', wp = WatchProgress.shared;
        return _VodBrowser<Movie>(
          header: selected == '__all'
              ? ContinueRow(
                  title: 'كمّل فيلمك',
                  entries: wp.row(acc, 'movie'),
                  onOpen: (e) => openPlayer(context, PlayMovie(lib.movieById[e.id] ?? Movie(id: e.id, name: e.name, poster: e.poster, categoryId: '', url: e.url))),
                  onRemove: (e) => wp.remove(acc, 'movie', e.id),
                )
              : null,
          cats: cats,
          selected: selected,
          onSelect: (id) => setState(() => selected = id),
          items: list,
          icon: Icons.movie_rounded,
          emptyText: lib.loading ? 'جاري تحميل الأفلام…' : 'ما فيه أفلام هنا',
          empty: libraryState(icon: Icons.movie_rounded, loadingText: 'جاري تحميل الأفلام…', emptyText: 'ما فيه أفلام هنا',
              skeleton: Skeleton.posters(padding: const EdgeInsets.fromLTRB(30, 14, 20, 40))),
          card: (m) => Tap(
            onTap: () => Navigator.of(context).push(fadeRoute(MovieDetailView(movie: m))),
            onSecondary: () => store.toggleFav('movie', m.id),
            radius: 14,
            child: PosterCard(title: m.name, poster: m.poster, badge: ratingBadge(m.rating), progress: store.resumeTime('movie-${m.id}') > 0 ? WatchProgress.shared.fraction(store.active?.id ?? '', 'movie-${m.id}') : 0),
          ),
        );
      },
    );
  }
}

class SeriesView extends StatefulWidget {
  const SeriesView({super.key});
  @override
  State<SeriesView> createState() => _SeriesViewState();
}

class _SeriesViewState extends State<SeriesView> {
  String selected = '__all';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Library.shared, AppStore.shared, WatchProgress.shared]),
      builder: (context, _) {
        final lib = Library.shared, store = AppStore.shared;
        final favs = store.favIds('series').map((id) => lib.seriesById[id]).whereType<Series>().toList();
        final cats = [
          if (favs.isNotEmpty) favCategory,
          const Category('__all', 'كل المسلسلات'),
          ...lib.catalog.seriesCats,
        ];
        final list = switch (selected) { '__fav' => favs, '__all' => lib.catalog.series, _ => lib.series(selected) };
        final acc = store.active?.id ?? '', wp = WatchProgress.shared;
        return _VodBrowser<Series>(
          header: selected == '__all'
              ? ContinueRow(
                  title: 'كمّل مسلسلك',
                  entries: wp.row(acc, 'series'),
                  onOpen: (e) => _resumeSeries(context, e),
                  onRemove: (e) => wp.remove(acc, 'series', e.id),
                )
              : null,
          cats: cats,
          selected: selected,
          onSelect: (id) => setState(() => selected = id),
          items: list,
          icon: Icons.video_library_rounded,
          emptyText: lib.loading ? 'جاري تحميل المسلسلات…' : 'ما فيه مسلسلات هنا',
          empty: libraryState(icon: Icons.video_library_rounded, loadingText: 'جاري تحميل المسلسلات…', emptyText: 'ما فيه مسلسلات هنا',
              skeleton: Skeleton.posters(padding: const EdgeInsets.fromLTRB(30, 14, 20, 40))),
          card: (s) => Tap(
            onTap: () => Navigator.of(context).push(fadeRoute(SeriesDetailView(series: s))),
            onSecondary: () => store.toggleFav('series', s.id),
            radius: 14,
            child: PosterCard(title: s.name, poster: s.poster, badge: ratingBadge(s.rating)),
          ),
        );
      },
    );
  }
}

/// Plays the episode a Continue card points at, with its season around it so "next" works.
Future<void> _resumeSeries(BuildContext context, ContinueEntry e) async {
  final saved = e.episode;
  if (saved == null) return;
  final lib = Library.shared, acc = AppStore.shared.active;
  final s = lib.seriesById[e.id] ?? Series(id: e.id, name: e.name, poster: e.poster, categoryId: '');
  var all = s.episodes;
  if (all == null && s.seriesId != null && acc != null) {
    try {
      all = await XtreamClient(acc).seriesEpisodes(s.seriesId!);
    } catch (_) {}
  }
  all ??= const [];
  final ep = all.firstWhere((x) => x.id == saved.id, orElse: () => saved);
  final season = all.where((x) => x.season == ep.season).toList();
  final list = season.any((x) => x.id == ep.id) ? season : [ep];
  if (!context.mounted) return;
  await openPlayer(context, PlayEpisode(ep, s, list, all: all.isEmpty ? null : all));
}

/// Page frame for detail pages: background, back button, Escape to go back.
class DetailFrame extends StatelessWidget {
  const DetailFrame({super.key, required this.child, this.backdrop});
  final Widget child;
  final String? backdrop;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AppBackground(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
              const SingleActivator(LogicalKeyboardKey.backspace): () => Navigator.of(context).maybePop(),
              if (isTv) const SingleActivator(LogicalKeyboardKey.browserBack): () => Navigator.of(context).maybePop(),
              if (isTv) const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).maybePop(),
            },
            child: Focus(
              autofocus: true,
              child: Stack(fit: StackFit.expand, children: [
                if (backdrop != null) ...[
                  NetImage(backdrop),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.centerRight, end: Alignment.centerLeft, colors: [Color(0xF2000000), Color(0x8C000000)]),
                    ),
                  ),
                ],
                child,
                PositionedDirectional(
                  top: 22, start: 26,
                  child: Tooltip(
                    message: isAndroid ? 'رجوع' : '',
                    child: Tap(
                      onTap: () => Navigator.of(context).maybePop(),
                      glass: true,
                      radius: iconButtonSize / 2,
                      child: SizedBox(width: iconButtonSize, height: iconButtonSize, child: const Icon(Icons.arrow_forward_rounded)),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
}

class MovieDetailView extends StatefulWidget {
  const MovieDetailView({super.key, required this.movie});
  final Movie movie;
  @override
  State<MovieDetailView> createState() => _MovieDetailViewState();
}

class _MovieDetailViewState extends State<MovieDetailView> {
  VodInfo info = VodInfo();

  @override
  void initState() {
    super.initState();
    final acc = AppStore.shared.active, sid = widget.movie.streamId;
    if (acc != null && sid != null && acc.kind == AccountKind.xtream) {
      XtreamClient(acc).vodInfo(sid).then((v) {
        if (mounted) setState(() => info = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.movie;
    return ListenableBuilder(
      listenable: Listenable.merge([AppStore.shared, WatchProgress.shared]),
      builder: (context, _) {
        final store = AppStore.shared;
        final resume = store.resumeTime('movie-${m.id}');
        final fav = store.isFav('movie', m.id);
        return DetailFrame(
          backdrop: info.backdrop ?? m.poster,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(70, 80, 70, 40),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Android: the poster is as tall as the screen allows (a phone in landscape is short), never taller.
              isAndroid
                  ? LayoutBuilder(builder: (context, box) => PosterCard(title: m.name, poster: m.poster, showTitle: false, width: (box.maxHeight / 1.5).clamp(120.0, 250.0)))
                  : PosterCard(title: m.name, poster: m.poster, width: 250),
              const SizedBox(width: 50),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.name, style: th(44, w: 500, height: isAndroid ? 1.3 : null), maxLines: 2, overflow: isAndroid ? TextOverflow.ellipsis : null),
                    const SizedBox(height: 10),
                    Wrap(spacing: 20, children: [
                      if (isAndroid && ratingBadge(m.rating) != null) RatingLabel(ratingBadge(m.rating)!, size: 17, color: const Color(0xFFFFC94D)),
                      for (final t in [if (!isAndroid) ratingBadge(m.rating), info.year, info.duration, info.genre])
                        if (t != null) Text(t, style: th(17, color: AppColors.text2)),
                    ]),
                    if (info.plot != null) Padding(padding: const EdgeInsets.only(top: 18), child: Text(info.plot!, style: th(18, color: AppColors.text2, height: 1.6))),
                    if (info.cast != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('بطولة: ${info.cast}', style: th(16, color: AppColors.text3), maxLines: 2)),
                    const SizedBox(height: 28),
                    Wrap(spacing: 14, runSpacing: 12, children: [
                      GlassButton(
                        icon: Icons.play_arrow_rounded,
                        label: resume > 0 ? 'متابعة من ${fmtClock(resume)}' : 'تشغيل',
                        tint: AppColors.accent,
                        autofocus: true,
                        onTap: () => openPlayer(context, PlayMovie(m)),
                      ),
                      if (resume > 0)
                        GlassButton(
                          icon: Icons.replay_rounded,
                          label: 'من البداية',
                          onTap: () {
                            store.setResume('movie-${m.id}', 0);
                            openPlayer(context, PlayMovie(m));
                          },
                        ),
                      GlassButton(
                        icon: fav ? Icons.star_rounded : Icons.star_border_rounded,
                        label: fav ? 'في المفضلة' : 'المفضلة',
                        onTap: () => store.toggleFav('movie', m.id),
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class SeriesDetailView extends StatefulWidget {
  const SeriesDetailView({super.key, required this.series});
  final Series series;
  @override
  State<SeriesDetailView> createState() => _SeriesDetailViewState();
}

class _SeriesDetailViewState extends State<SeriesDetailView> {
  List<Episode> episodes = [];
  int season = 1;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = widget.series;
    var eps = s.episodes;
    final acc = AppStore.shared.active;
    if (eps == null && s.seriesId != null && acc != null) {
      try {
        eps = await XtreamClient(acc).seriesEpisodes(s.seriesId!);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      episodes = eps ?? [];
      final seasons = _seasons;
      season = seasons.isEmpty ? 1 : seasons.first;
      loading = false;
    });
  }

  List<int> get _seasons => (episodes.map((e) => e.season).toSet().toList()..sort());

  @override
  Widget build(BuildContext context) {
    final s = widget.series;
    final seasonEps = episodes.where((e) => e.season == season).toList();
    return ListenableBuilder(
      listenable: Listenable.merge([AppStore.shared, WatchProgress.shared]),
      builder: (context, _) {
        final store = AppStore.shared;
        final fav = store.isFav('series', s.id);
        return DetailFrame(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(60, 80, 60, 20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 260,
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    PosterCard(title: s.name, poster: s.poster, width: 240, showTitle: !isAndroid),
                    if (s.plot != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(s.plot!, style: th(15, color: AppColors.text2, height: 1.5), maxLines: 10, overflow: TextOverflow.ellipsis)),
                    const SizedBox(height: 16),
                    GlassButton(
                      icon: fav ? Icons.star_rounded : Icons.star_border_rounded,
                      label: fav ? 'في المفضلة' : 'المفضلة',
                      onTap: () => store.toggleFav('series', s.id),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 40),
              Expanded(
                child: loading
                    ? (isAndroid ? Skeleton.rows(count: 5, height: 104, padding: const EdgeInsets.only(top: 100)) : const Center(child: CircularProgressIndicator()))
                    : episodes.isEmpty
                        ? EmptyState(
                            icon: Icons.video_library_rounded,
                            text: isAndroid ? 'ما وصلتنا حلقات هذا المسلسل.\nتأكد من الإنترنت وحاول مرة ثانية.' : 'ما فيه حلقات',
                            actionIcon: Icons.refresh_rounded,
                            actionLabel: 'حاول مرة ثانية',
                            onAction: () {
                              setState(() => loading = true);
                              _load();
                            })
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(s.name, style: th(34, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
                            const SizedBox(height: 12),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(children: [
                                for (final n in _seasons)
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(end: 10),
                                    child: GlassButton(label: 'الموسم $n', tint: n == season ? AppColors.accent : null, size: 15, onTap: () => setState(() => season = n)),
                                  ),
                              ]),
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: ListView.builder(
                                itemCount: seasonEps.length,
                                itemBuilder: (context, i) {
                                  final e = seasonEps[i];
                                  final r = store.resumeTime('ep-${e.id}');
                                  final pt = WatchProgress.shared.point(store.active?.id ?? '', 'ep-${e.id}');
                                  final seen = pt != null && isFinished(pt.position, pt.duration);
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: Tap(
                                      onTap: () => openPlayer(context, PlayEpisode(e, s, seasonEps, all: episodes)),
                                      radius: 16,
                                      scale: 1.01,
                                      child: Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
                                        child: Row(children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: SizedBox(
                                              width: 150, height: 84,
                                              child: NetImage(e.image, cacheWidth: 300,
                                                  fallback: Container(color: Colors.white10, alignment: Alignment.center, child: Text('${e.number}', style: th(30, w: 500)))),
                                            ),
                                          ),
                                          const SizedBox(width: 16),
                                          Expanded(
                                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                              Text('${e.number}. ${e.title}', style: th(17, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis),
                                              if (e.plot != null) Text(e.plot!, style: th(14, color: AppColors.text2), maxLines: 2, overflow: TextOverflow.ellipsis),
                                              if (r > 0) Text('متابعة من ${fmtClock(r)}', style: th(13, color: AppColors.accent))
                                              else if (seen) Text('تمت المشاهدة', style: th(13, color: AppColors.text3)),
                                              if (r > 0 && pt != null && pt.duration > 0)
                                                Padding(
                                                  padding: const EdgeInsets.only(top: 6),
                                                  child: ClipRRect(
                                                    borderRadius: BorderRadius.circular(2),
                                                    child: LinearProgressIndicator(value: progressFraction(r, pt.duration), minHeight: 3, color: AppColors.accent, backgroundColor: Colors.white12),
                                                  ),
                                                ),
                                            ]),
                                          ),
                                        ]),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}
