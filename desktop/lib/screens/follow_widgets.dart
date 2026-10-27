import 'package:flutter/material.dart';

import '../core/ui.dart';
import '../services/clubs.dart';
import '../services/follow_catalog.dart';

const _fast = Duration(milliseconds: 200);
const _expand = Duration(milliseconds: 320);

/// Round crest: the logo on a soft disc, or an icon when there is none.
class Crest extends StatelessWidget {
  const Crest(this.url, {super.key, this.size = 56, this.icon = Icons.shield_outlined});
  final String? url;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.14),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.04)]),
        ),
        child: NetImage(darkLogo(url), fit: BoxFit.contain, cacheWidth: (size * 2).round(),
            fallback: NetImage(url, fit: BoxFit.contain, cacheWidth: (size * 2).round(),
                fallback: Icon(icon, size: size * 0.5, color: AppColors.text3))),
      );

  /// ESPN keeps a dark-background version of each logo; dark crests (Premier League, Spurs) stay visible.
  static String? darkLogo(String? url) => url?.replaceFirst('/soccer/500/', '/soccer/500-dark/');
}

/// Small round check that pops in when [on].
class CheckBadge extends StatelessWidget {
  const CheckBadge({super.key, required this.on, this.color = AppColors.accent, this.size = 24});
  final bool on;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: on ? 1 : 0,
        duration: _fast,
        curve: on ? Curves.easeOutBack : Curves.easeIn,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 10)]),
          child: Icon(Icons.check_rounded, size: size * 0.7, color: Colors.black),
        ),
      );
}

/// A competition card. Tap follows it in full; the "اختر أندية" pill opens its clubs.
class CompetitionCard extends StatelessWidget {
  const CompetitionCard({super.key, required this.competition, required this.mode, required this.clubCount,
    required this.expanded, required this.onToggle, required this.onExpand});
  final FollowCompetition competition;
  final String? mode;
  final int clubCount;
  final bool expanded;
  final VoidCallback onToggle, onExpand;

  @override
  Widget build(BuildContext context) {
    final all = mode == 'all';
    final some = !all && clubCount > 0;
    final edge = all ? AppColors.accent : some ? AppColors.purple : Colors.white.withValues(alpha: expanded ? 0.4 : 0.12);
    return Tap(
      onTap: onToggle,
      radius: 22,
      scale: 1.03,
      child: AnimatedContainer(
        duration: _fast,
        curve: Curves.easeOut,
        height: 176,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
            all ? AppColors.accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.09),
            Colors.black.withValues(alpha: 0.45),
          ]),
          border: Border.all(color: edge, width: all || some ? 2 : 1.2),
          boxShadow: [
            if (all) BoxShadow(color: AppColors.accent.withValues(alpha: 0.35), blurRadius: 26, spreadRadius: -4),
            if (some) BoxShadow(color: AppColors.purple.withValues(alpha: 0.28), blurRadius: 22, spreadRadius: -6),
          ],
        ),
        child: Stack(children: [
          Positioned.fill(child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
            child: Column(children: [
              Crest(competition.logo, size: 58, icon: competition.cup ? Icons.emoji_events_rounded : Icons.sports_soccer_rounded),
              const SizedBox(height: 8),
              Text(competition.arabic, maxLines: 1, overflow: TextOverflow.ellipsis, style: th(16.5, w: 500)),
              Text(competition.english, maxLines: 1, overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr, style: th(12, color: AppColors.text3)),
              const Spacer(),
              Row(children: [
                Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: AnimatedSwitcher(
                  duration: _fast,
                  child: all
                      ? _Chip(key: const ValueKey('all'), text: 'كامل', color: AppColors.accent)
                      : some
                          ? _Chip(key: ValueKey('n$clubCount'), text: countLabel(clubCount), color: AppColors.purple)
                          : const SizedBox(key: ValueKey('none'), height: 22),
                ))),
                const SizedBox(width: 6),
                _ExpandPill(expanded: expanded, onTap: onExpand),
              ]),
            ]),
          )),
          PositionedDirectional(top: 10, start: 10, child: CheckBadge(on: all)),
        ]),
      ),
    );
  }

  static String countLabel(int n) => n == 1 ? 'نادي' : '$n أندية';
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.6))),
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: th(12.5, w: 500, color: Colors.white)),
      );
}

class _ExpandPill extends StatelessWidget {
  const _ExpandPill({required this.expanded, required this.onTap});
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: 20,
        scale: 1.06,
        child: AnimatedContainer(
          duration: _fast,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: expanded ? 0.22 : 0.1),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('اختر أندية', maxLines: 1, style: th(12.5, color: Colors.white)),
            const SizedBox(width: 2),
            AnimatedRotation(turns: expanded ? 0.5 : 0, duration: _expand,
                child: const Icon(Icons.expand_more_rounded, size: 18, color: Colors.white)),
          ]),
        ),
      );
}

/// A club crest tile with a check when picked.
class ClubTile extends StatelessWidget {
  const ClubTile({super.key, required this.club, required this.selected, required this.onTap, this.width = 124});
  final ClubOption club;
  final bool selected;
  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(width: width, child: Tap(
        onTap: onTap,
        radius: 18,
        scale: 1.05,
        child: AnimatedContainer(
          duration: _fast,
          curve: Curves.easeOut,
          height: 134,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: selected ? AppColors.accent.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.06),
            border: Border.all(color: selected ? AppColors.accent : Colors.white.withValues(alpha: 0.1), width: selected ? 2 : 1),
            boxShadow: selected ? [BoxShadow(color: AppColors.accent.withValues(alpha: 0.3), blurRadius: 18, spreadRadius: -4)] : null,
          ),
          child: Stack(children: [
            Positioned.fill(child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
              child: Column(children: [
                AnimatedScale(scale: selected ? 1.06 : 1, duration: _fast, child: Crest(club.logo, size: 58)),
                const SizedBox(height: 8),
                Text(club.arabic, maxLines: 1, overflow: TextOverflow.ellipsis, style: th(14.5, w: 500)),
                Text(club.name, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr,
                    style: th(11.5, color: AppColors.text3)),
              ]),
            )),
            PositionedDirectional(top: 8, start: 8, child: CheckBadge(on: selected, size: 20)),
          ]),
        ),
      ));
}

/// Wrap of club tiles that stretches each tile to fill the row.
class ClubGrid extends StatelessWidget {
  const ClubGrid({super.key, required this.clubs, required this.selected, required this.onTap});
  final List<ClubOption> clubs;
  final Set<String> selected;
  final ValueChanged<ClubOption> onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 12.0, minW = 118.0;
        final cols = ((box.maxWidth + gap) / (minW + gap)).floor().clamp(1, 20);
        final w = (box.maxWidth - gap * (cols - 1)) / cols - 0.5; // rounding must not push the last tile to a new row
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final c in clubs) ClubTile(key: ValueKey(c.id), club: c, selected: selected.contains(c.id), onTap: () => onTap(c), width: w),
        ]);
      });
}

/// Grid of competition cards. The clubs panel of the expanded card opens under that card's row.
class CompetitionGrid extends StatelessWidget {
  const CompetitionGrid({super.key, required this.items, required this.cardBuilder, required this.expanded, required this.panelBuilder});
  final List<FollowCompetition> items;
  final Widget Function(FollowCompetition, double width) cardBuilder;
  final String? expanded;
  final Widget Function(FollowCompetition) panelBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 14.0, minW = 196.0;
        final cols = ((box.maxWidth + gap) / (minW + gap)).floor().clamp(1, 8);
        final w = (box.maxWidth - gap * (cols - 1)) / cols - 0.5; // rounding must not push the last tile to a new row
        final rows = <Widget>[];
        for (var i = 0; i < items.length; i += cols) {
          final row = items.sublist(i, (i + cols).clamp(0, items.length));
          final open = row.where((c) => c.slug == expanded).firstOrNull;
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: gap),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var j = 0; j < row.length; j++) ...[
                if (j > 0) const SizedBox(width: gap),
                SizedBox(width: w, child: cardBuilder(row[j], w)),
              ],
            ]),
          ));
          rows.add(AnimatedSize(
            duration: _expand,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: _expand,
              transitionBuilder: (child, a) => FadeTransition(opacity: a,
                  child: SlideTransition(position: Tween(begin: const Offset(0, -0.04), end: Offset.zero).animate(a), child: child)),
              child: open == null
                  ? const SizedBox(key: ValueKey('closed'), width: double.infinity)
                  : Padding(key: ValueKey(open.slug), padding: const EdgeInsets.only(bottom: gap), child: panelBuilder(open)),
            ),
          ));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
      });
}

/// Section title with a thin rule.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 12),
        child: Row(children: [
          if (icon != null) ...[Icon(icon, size: 20, color: AppColors.accent), const SizedBox(width: 8)],
          Text(text, style: th(19, w: 500)),
          const SizedBox(width: 12),
          Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.1))),
        ]),
      );
}
