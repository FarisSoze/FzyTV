import 'package:flutter/material.dart';

import '../core/platform.dart';
import '../core/models.dart';
import '../core/ui.dart';
import '../player/player_screen.dart';
import '../services/epg.dart';
import '../services/library.dart';
import '../services/quality.dart';
import '../services/store.dart';
import 'home.dart';
import 'root.dart';

/// The two built-in categories. Android draws their icon in the row (see [CategoryColumn]); the other
/// platforms keep the emoji in the name.
Category get favCategory => Category('__fav', isAndroid ? 'المفضلة' : '⭐ المفضلة');
Category get recentCategory => Category('__recent', isAndroid ? 'شاهدتها مؤخراً' : '🕘 شاهدتها مؤخراً');

IconData? _categoryIcon(String id) => switch (id) { '__fav' => Icons.star_rounded, '__recent' => Icons.history_rounded, _ => null };

/// What a library page shows when it has nothing to list. Android tells loading, a failed load and a truly
/// empty category apart: placeholders while loading, and a way to try again after an error.
Widget libraryState({required IconData icon, required String loadingText, required String emptyText, Widget? skeleton}) {
  final lib = Library.shared;
  if (!isAndroid) return EmptyState(icon: icon, text: lib.loading ? loadingText : emptyText);
  if (lib.loading && lib.catalog.isEmpty) return skeleton ?? EmptyState(icon: icon, text: loadingText);
  if (lib.error != null && lib.catalog.isEmpty) {
    return EmptyState(
      icon: Icons.wifi_off_rounded,
      title: 'القوائم ما تحمّلت',
      text: lib.error!,
      actionIcon: Icons.refresh_rounded,
      actionLabel: 'حاول مرة ثانية',
      onAction: () => lib.load(AppStore.shared.active, force: true),
    );
  }
  return EmptyState(icon: icon, text: lib.loading ? loadingText : emptyText);
}

/// Category list on the side. Clicking a category shows it right away.
class CategoryColumn extends StatelessWidget {
  const CategoryColumn({super.key, required this.items, required this.selected, required this.onSelect, this.header});
  final List<Category> items;
  final String selected;
  final ValueChanged<String> onSelect;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      if (header != null) header!,
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 8, 18, 30),
          itemCount: items.length,
          // Phone: a taller row, so the touch target is not smaller than the finger.
          itemExtent: isAndroidPhone ? 60 : 52,
          itemBuilder: (context, i) {
            final c = items[i];
            final on = c.id == selected;
            final lead = isAndroid ? _categoryIcon(c.id) : null;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Tap(
                onTap: () => onSelect(c.id),
                radius: 14,
                scale: 1.02,
                // Android TV: a white ring on the white selected row could not be seen.
                ringColor: isAndroid && on ? AppColors.accent : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: on ? Colors.white.withValues(alpha: 0.9) : Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    if (lead != null) ...[
                      Icon(lead, size: 20, color: on ? Colors.black : AppColors.text2),
                      const SizedBox(width: Gap.s),
                    ],
                    Expanded(
                      child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: th(17, w: on ? 500 : 400, color: on ? Colors.black : Colors.white)),
                    ),
                    if (on) Container(width: 8, height: 8, decoration: BoxDecoration(color: AppColors.accent, shape: BoxShape.circle)),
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

/// "4K · 50" badge next to the channel logo.
class QualityBadge extends StatelessWidget {
  const QualityBadge({super.key, required this.q});
  final Quality q;

  @override
  Widget build(BuildContext context) {
    final label = q.label;
    if (label.isEmpty) return const SizedBox.shrink();
    final color = switch (q.tier) { 3 => const Color(0xFFFFC94D), 2 => const Color(0xFF6FD3FF), 1 => const Color(0xFFB7E37A), _ => AppColors.text2 };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: q.source == 'guessed' ? 0.4 : 0.9)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(label, style: th(12, w: 500, color: color.withValues(alpha: q.source == 'guessed' ? 0.6 : 1))),
      ),
    );
  }
}

/// One channel in a list: number, logo, name, what's on now, quality and favorite.
/// Guide and quality update by themselves, so a huge list never redraws as a whole.
class ChannelRow extends StatefulWidget {
  const ChannelRow({super.key, required this.channel, required this.onTap});
  final Channel channel;
  final VoidCallback onTap;
  @override
  State<ChannelRow> createState() => _ChannelRowState();
}

class _ChannelRowState extends State<ChannelRow> {
  @override
  void initState() {
    super.initState();
    EpgService.shared.request(widget.channel);
  }

  @override
  Widget build(BuildContext context) {
    final ch = widget.channel;
    final store = AppStore.shared;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Tap(
        onTap: widget.onTap,
        onSecondary: () => store.toggleFav('live', ch.id),
        onFocus: (on) {
          if (on) QualityStore.shared.request(ch);
        },
        radius: 16,
        scale: 1.015,
        child: MouseRegion(
          onEnter: (_) => QualityStore.shared.request(ch),
          child: Container(
            height: 70,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              SizedBox(width: isAndroid ? 60 : 50, child: Text('${ch.number}', maxLines: 1, softWrap: false, style: th(16, color: AppColors.text2))),
              SizedBox(
                width: 76, height: 46,
                child: NetImage(ch.logo, fit: BoxFit.contain, cacheWidth: 160, fallback: const Icon(Icons.tv_rounded, color: AppColors.text3)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Row(children: [
                    Flexible(child: Text(ch.name, style: th(17, w: 500), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    ListenableBuilder(
                      listenable: QualityStore.shared,
                      builder: (_, __) {
                        final q = QualityStore.shared.quality(ch);
                        return q == null ? const SizedBox.shrink() : QualityBadge(q: q);
                      },
                    ),
                  ]),
                  ListenableBuilder(
                    listenable: EpgService.shared,
                    builder: (_, __) {
                      final n = EpgService.shared.now(ch);
                      if (n == null) return const SizedBox.shrink();
                      return Row(children: [
                        Flexible(child: Text(n.title, style: th(14, color: AppColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 90,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(value: n.progress, minHeight: 3, color: AppColors.accent, backgroundColor: Colors.white12),
                          ),
                        ),
                      ]);
                    },
                  ),
                ]),
              ),
              ListenableBuilder(
                listenable: store,
                builder: (_, __) => IconButton(
                  tooltip: store.isFav('live', ch.id) ? 'إزالة من المفضلة' : 'إضافة للمفضلة',
                  onPressed: () => store.toggleFav('live', ch.id),
                  icon: Icon(store.isFav('live', ch.id) ? Icons.star_rounded : Icons.star_border_rounded,
                      color: store.isFav('live', ch.id) ? AppColors.accent : AppColors.text3),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class LiveView extends StatefulWidget {
  const LiveView({super.key});
  @override
  State<LiveView> createState() => _LiveViewState();
}

class _LiveViewState extends State<LiveView> {
  String? selected;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Library.shared, AppStore.shared]),
      builder: (context, _) {
        final lib = Library.shared, store = AppStore.shared;
        final favs = store.favIds('live').map((id) => lib.channelById[id]).whereType<Channel>().toList();
        final recents = store.recents.map((id) => lib.channelById[id]).whereType<Channel>().take(30).toList();
        final cats = [
          if (favs.isNotEmpty) favCategory,
          if (recents.isNotEmpty) recentCategory,
          ...lib.catalog.liveCats,
        ];
        // Android: with no channels at all the page is one clear state, not an empty side list beside it.
        if (isAndroid && lib.catalog.live.isEmpty) {
          return libraryState(
            icon: Icons.live_tv_rounded, loadingText: 'جاري تحميل القنوات…', emptyText: 'ما فيه قنوات في هذا الاشتراك',
            skeleton: Row(children: [
              SizedBox(width: 330, child: Skeleton.rows(count: 8, height: 46, padding: const EdgeInsets.fromLTRB(8, 14, 18, 30))),
              Expanded(child: Skeleton.rows(padding: const EdgeInsets.fromLTRB(30, 10, 10, 30))),
            ]),
          );
        }
        var sel = selected;
        if (sel == null || !cats.any((c) => c.id == sel)) sel = cats.isEmpty ? null : cats.first.id;
        final list = switch (sel) { '__fav' => favs, '__recent' => recents, null => const <Channel>[], _ => lib.channels(sel) };

        return Row(children: [
          SizedBox(
            width: 330,
            child: CategoryColumn(
              items: cats,
              selected: sel ?? '',
              onSelect: (id) => setState(() => selected = id),
              header: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 26, 6),
                child: SizedBox(
                  width: double.infinity,
                  child: GlassButton(
                    icon: Icons.grid_view_rounded,
                    label: 'كل القنوات (${fmtCount(lib.catalog.live.length)})',
                    onTap: () => Navigator.of(context).push(fadeRoute(const AllChannelsView())),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? libraryState(icon: Icons.live_tv_rounded, loadingText: 'جاري تحميل القنوات…', emptyText: 'ما فيه قنوات هنا')
                : ListView.builder(
                    key: PageStorageKey('live-$sel'),
                    padding: const EdgeInsets.fromLTRB(30, 10, 10, 30),
                    itemCount: list.length,
                    itemBuilder: (context, i) => ChannelRow(
                      key: ValueKey(list[i].id),
                      channel: list[i],
                      onTap: () => openPlayer(context, PlayLive(list[i], list)),
                    ),
                  ),
          ),
        ]);
      },
    );
  }
}

/// Every channel in one list, with a search box.
class AllChannelsView extends StatefulWidget {
  const AllChannelsView({super.key});
  @override
  State<AllChannelsView> createState() => _AllChannelsViewState();
}

class _AllChannelsViewState extends State<AllChannelsView> {
  final q = TextEditingController();
  String query = '';

  @override
  Widget build(BuildContext context) {
    final all = Library.shared.catalog.live;
    final needle = query.trim().toLowerCase();
    final list = needle.isEmpty ? all : all.where((c) => c.name.toLowerCase().contains(needle)).toList();
    return Scaffold(
      body: AppBackground(
        child: CallbackShortcuts(
          bindings: backBindings(() => Navigator.of(context).maybePop()),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 28, 40, 0),
            child: Column(children: [
              Row(children: [
                Text('كل القنوات'.tw, style: th(32, w: 500)),
                const SizedBox(width: 16),
                Text(fmtCount(list.length), style: th(18, color: AppColors.text2)),
                const SizedBox(width: 24),
                Expanded(child: Field(controller: q, label: 'ابحث عن قناة', autofocus: true, onChanged: (v) => setState(() => query = v))),
                const SizedBox(width: 16),
                const CloseButtonX(),
              ]),
              const SizedBox(height: 10),
              Expanded(
                child: isAndroid && list.isEmpty
                    ? EmptyState(
                        icon: Icons.search_off_rounded,
                        text: all.isEmpty ? 'ما فيه قنوات في هذا الاشتراك' : 'ما لقينا قناة بهذا الاسم.\nجرّب جزء من الاسم، بالعربي أو الإنجليزي.')
                    : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) => ChannelRow(
                    key: ValueKey(list[i].id),
                    channel: list[i],
                    onTap: () => openPlayer(context, PlayLive(list[i], list)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
