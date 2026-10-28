import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/ui.dart';
import '../services/clubs.dart';
import '../services/follow_catalog.dart';

const _fast = Duration(milliseconds: 200);
const _expand = Duration(milliseconds: 320);

/// Round crest: the logo on a soft disc, or an icon when there is none.
class Crest extends StatelessWidget {
  const Crest(this.url, {super.key, this.size = 44, this.icon = Icons.shield_outlined, this.asset, this.badge = false});
  final String? url;
  final double size;
  final IconData icon;

  /// Bundled logo, used instead of [url].
  final String? asset;

  /// Draw a clean trophy badge (no logo exists).
  final bool badge;

  @override
  Widget build(BuildContext context) {
    if (badge) return _TrophyBadge(size: size);
    final fallback = Icon(icon, size: size * 0.5, color: AppColors.text3);
    final cache = (size * 2).round();
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.12),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.04)]),
      ),
      child: asset != null
          ? Image.asset(asset!, fit: BoxFit.contain, cacheWidth: cache, filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => fallback)
          : NetImage(darkLogo(url), fit: BoxFit.contain, cacheWidth: cache,
              fallback: NetImage(url, fit: BoxFit.contain, cacheWidth: cache, fallback: fallback)),
    );
  }

  /// ESPN keeps a dark-background version of each logo; dark crests (Premier League, Spurs) stay visible.
  static String? darkLogo(String? url) => url?.replaceFirst('/soccer/500/', '/soccer/500-dark/');
}

/// Saudi-green disc with a gold rim and trophy, for cups without a usable logo (King's Cup).
class _TrophyBadge extends StatelessWidget {
  const _TrophyBadge({required this.size});
  final double size;

  static const _gold = Color(0xFFE7C66B);

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0xFF14A05A), Color(0xFF006C35)]),
          border: Border.all(color: _gold, width: size * 0.045),
          boxShadow: [BoxShadow(color: const Color(0xFF14A05A).withValues(alpha: 0.35), blurRadius: size * 0.25)],
        ),
        child: Icon(Icons.emoji_events_rounded, size: size * 0.56, color: _gold),
      );
}

/// Frosted glass card: blurred backdrop, faint fill, thin light rim and a soft top highlight.
/// Inside a [BackdropGroup] every card shares one backdrop read.
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.radius = 16, this.height, this.accent});
  final Widget child;
  final double radius;
  final double? height;

  /// Edge and glow colour when the card is picked.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final on = accent != null;
    return AnimatedContainer(
      duration: _fast,
      curve: Curves.easeOut,
      height: height,
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [
          if (on) BoxShadow(color: accent!.withValues(alpha: 0.32), blurRadius: 18, spreadRadius: -5)
          else BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter.grouped(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: AnimatedContainer(
            duration: _fast,
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [
                on ? accent!.withValues(alpha: 0.26) : Colors.white.withValues(alpha: 0.11),
                on ? accent!.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.035),
              ]),
              border: Border.all(color: on ? accent! : Colors.white.withValues(alpha: 0.16), width: on ? 1.6 : 0.8),
            ),
            child: Stack(children: [
              // Specular highlight along the top edge.
              Positioned(left: radius * 0.6, right: radius * 0.6, top: 0, height: 1.2, child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(colors: [
                  Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.55), Colors.white.withValues(alpha: 0),
                ])),
              )),
              Positioned(left: 0, right: 0, top: 0, height: 22, child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: [Colors.white.withValues(alpha: 0.07), Colors.white.withValues(alpha: 0)])),
              )),
              Positioned.fill(child: child),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A name that never gets cut: up to [lines] lines, shrunk until every word fits.
class FitName extends StatelessWidget {
  const FitName(this.text, {super.key, required this.style, this.lines = 2, this.ltr = false});
  final String text;
  final TextStyle style;
  final int lines;
  final bool ltr;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final dir = ltr ? TextDirection.ltr : Directionality.of(context);
        final scaler = MediaQuery.textScalerOf(context);
        double width(String t, double size, {int? maxLines, double max = double.infinity}) {
          final tp = TextPainter(text: TextSpan(text: t, style: style.copyWith(fontSize: size)),
              textDirection: dir, maxLines: maxLines, textScaler: scaler)..layout(maxWidth: max);
          return maxLines != null && tp.didExceedMaxLines ? double.infinity : tp.width;
        }
        var size = style.fontSize ?? 14;
        while (size > 8) {
          final fits = width(text, size, maxLines: lines, max: box.maxWidth).isFinite &&
              text.split(' ').every((w) => width(w, size) <= box.maxWidth);
          if (fits) break;
          size -= 0.5;
        }
        return Text(text, maxLines: lines, textAlign: TextAlign.center, textDirection: dir,
            style: style.copyWith(fontSize: size, height: 1.15));
      });
}

/// Small round check that pops in when [on].
class CheckBadge extends StatelessWidget {
  const CheckBadge({super.key, required this.on, this.color, this.size = 24});
  final bool on;
  final Color? color; // null: theme accent
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: on ? 1 : 0,
        duration: _fast,
        curve: on ? Curves.easeOutBack : Curves.easeIn,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color ?? AppColors.accent, shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: (color ?? AppColors.accent).withValues(alpha: 0.6), blurRadius: 10)]),
          child: Icon(Icons.check_rounded, size: size * 0.7, color: Colors.black),
        ),
      );
}

/// A competition card. Tap follows it in full; the "أندية" pill opens its clubs.
class CompetitionCard extends StatelessWidget {
  const CompetitionCard({super.key, required this.competition, required this.mode, required this.clubCount,
    required this.expanded, required this.onToggle, required this.onExpand});
  final FollowCompetition competition;
  final String? mode;
  final int clubCount;
  final bool expanded;
  final VoidCallback onToggle, onExpand;

  static const height = 132.0;

  @override
  Widget build(BuildContext context) {
    final all = mode == 'all';
    final some = !all && clubCount > 0;
    final c = competition;
    return Tap(
      onTap: onToggle,
      radius: 16,
      scale: 1.03,
      child: GlassCard(
        height: height,
        accent: all ? AppColors.accent : some ? AppColors.purple : expanded ? Colors.white.withValues(alpha: 0.45) : null,
        child: Stack(children: [
          Positioned.fill(child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 7),
            child: Column(children: [
              Crest(c.logo, size: 44, asset: c.asset, badge: c.badge,
                  icon: c.cup ? Icons.emoji_events_rounded : Icons.sports_soccer_rounded),
              const SizedBox(height: 5),
              Expanded(child: Center(child: FitName(c.arabic, style: th(14, w: 500), lines: 2))),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: AnimatedSwitcher(
                  duration: _fast,
                  child: all
                      ? _Chip(key: const ValueKey('all'), text: 'كامل', color: AppColors.accent)
                      : some
                          ? _Chip(key: ValueKey('n$clubCount'), text: countLabel(clubCount), color: AppColors.purple)
                          : const SizedBox(key: ValueKey('none'), height: 20),
                ))),
                if (!c.national) _ExpandPill(expanded: expanded, onTap: onExpand),
              ]),
            ]),
          )),
          PositionedDirectional(top: 7, start: 7, child: CheckBadge(on: all, size: 18)),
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
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.6))),
        child: Text(text, maxLines: 1, style: th(11.5, w: 500, color: Colors.white)),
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
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: expanded ? 0.22 : 0.1),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('أندية', maxLines: 1, style: th(11.5, color: Colors.white)),
            AnimatedRotation(turns: expanded ? 0.5 : 0, duration: _expand,
                child: const Icon(Icons.expand_more_rounded, size: 16, color: Colors.white)),
          ]),
        ),
      );
}

/// A club crest tile with a check when picked.
class ClubTile extends StatelessWidget {
  const ClubTile({super.key, required this.club, required this.selected, required this.onTap, this.width = 96});
  final ClubOption club;
  final bool selected;
  final VoidCallback onTap;
  final double width;

  static const height = 112.0;

  @override
  Widget build(BuildContext context) {
    final translated = club.arabic != club.name;
    return SizedBox(width: width, child: Tap(
        onTap: onTap,
        radius: 14,
        scale: 1.05,
        child: GlassCard(
          radius: 14,
          height: height,
          accent: selected ? AppColors.accent : null,
          child: Stack(children: [
            Positioned.fill(child: Padding(
              padding: const EdgeInsets.fromLTRB(5, 9, 5, 6),
              child: Column(children: [
                AnimatedScale(scale: selected ? 1.06 : 1, duration: _fast, child: Crest(club.logo, size: 42)),
                const SizedBox(height: 5),
                Expanded(child: Center(child: FitName(club.arabic, style: th(13, w: 500), lines: 2, ltr: !translated))),
                if (translated)
                  SizedBox(height: 13, child: FittedBox(fit: BoxFit.scaleDown, child: Text(club.name, maxLines: 1,
                      textDirection: TextDirection.ltr, style: th(10.5, color: AppColors.text3)))),
              ]),
            )),
            PositionedDirectional(top: 6, start: 6, child: CheckBadge(on: selected, size: 17)),
          ]),
        ),
      ));
  }
}

/// Wrap of club tiles that stretches each tile to fill the row.
class ClubGrid extends StatelessWidget {
  const ClubGrid({super.key, required this.clubs, required this.selected, required this.onTap});
  final List<ClubOption> clubs;
  final Set<String> selected;
  final ValueChanged<ClubOption> onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 8.0, minW = 92.0;
        final cols = ((box.maxWidth + gap) / (minW + gap)).floor().clamp(1, 24);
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
        const gap = 10.0, minW = 132.0;
        // A short list (6 leagues) fills the row instead of leaving empty slots.
        final cols = ((box.maxWidth + gap) / (minW + gap)).floor().clamp(1, items.length.clamp(1, 12));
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
