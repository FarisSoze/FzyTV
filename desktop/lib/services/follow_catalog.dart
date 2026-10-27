import 'clubs.dart';
import 'matches.dart';

/// One competition in the "what do you follow" picker.
class FollowCompetition {
  const FollowCompetition(this.slug, this.arabic, this.english,
      {this.short, this.logoId, this.asset, this.badge = false, this.cup = false, this.national = false});
  final String slug, arabic, english;

  /// Bundled logo (used when ESPN's is unreadable on the dark cards).
  final String? asset;

  /// No usable logo anywhere: draw a clean trophy badge.
  final bool badge;

  /// National-team competition: its teams are not clubs and never show in the club picker.
  final bool national;

  /// Short Arabic name for the summary line ("الإنجليزي").
  final String? short;

  /// ESPN league logo id (a.espncdn.com/i/leaguelogos/soccer/500/<id>.png).
  final int? logoId;
  final bool cup;

  String? get logo => logoId == null ? null : 'https://a.espncdn.com/i/leaguelogos/soccer/500/$logoId.png';
  String get shortName => short ?? arabic;
}

/// Picker order: the five main leagues, the other leagues, then cups and continental competitions.
const followCompetitions = [
  FollowCompetition('ksa.1', 'دوري روشن السعودي', 'Saudi Pro League', short: 'روشن', asset: 'assets/art/league-roshn.png'),
  FollowCompetition('eng.1', 'الدوري الإنجليزي', 'Premier League', short: 'الإنجليزي', logoId: 23),
  FollowCompetition('esp.1', 'الدوري الإسباني', 'La Liga', short: 'الإسباني', logoId: 15),
  FollowCompetition('ita.1', 'الدوري الإيطالي', 'Serie A', short: 'الإيطالي', logoId: 12),
  FollowCompetition('fra.1', 'الدوري الفرنسي', 'Ligue 1', short: 'الفرنسي', logoId: 9),
  FollowCompetition('ger.1', 'الدوري الألماني', 'Bundesliga', short: 'الألماني', logoId: 10),
  FollowCompetition('ksa.kings.cup', 'كأس الملك', 'King’s Cup', badge: true, cup: true),
  FollowCompetition('afc.champions', 'دوري أبطال آسيا', 'AFC Champions League', short: 'أبطال آسيا', logoId: 2200, cup: true),
  FollowCompetition('uefa.champions', 'دوري أبطال أوروبا', 'UEFA Champions League', short: 'أبطال أوروبا', logoId: 2, cup: true),
  FollowCompetition('uefa.europa', 'الدوري الأوروبي', 'Europa League', short: 'الأوروبي', logoId: 2310, cup: true),
  FollowCompetition('fifa.world', 'كأس العالم', 'World Cup', logoId: 4, cup: true, national: true),
  FollowCompetition('fifa.worldq.afc', 'تصفيات كأس العالم - آسيا', 'World Cup Qualifiers Asia', short: 'تصفيات آسيا', logoId: 62, cup: true, national: true),
];

/// National-team competitions (World Cup, qualifiers): their teams are countries, not clubs.
bool isNationalCompetition(String slug) => slug.startsWith('fifa.');

/// Every league the match service fetches has a picker entry (checked by a test).
Set<String> get followSlugs => {for (final c in followCompetitions) c.slug};

/// Clubs that play in [slug], biggest first, then by Arabic name.
List<ClubOption> clubsIn(String slug, Iterable<ClubOption> clubs) {
  final out = clubs.where((c) => c.leagues.contains(slug)).toList();
  int boost(ClubOption c) => MatchesService.clubs[c.name]?.$2 ?? 0;
  out.sort((a, b) {
    final d = boost(b).compareTo(boost(a));
    return d != 0 ? d : a.arabic.compareTo(b.arabic);
  });
  return out;
}

/// How many followed clubs play in [slug].
int followedIn(String slug, Set<String> followed, Iterable<ClubOption> clubs) =>
    clubs.where((c) => c.leagues.contains(slug) && followed.contains(c.id)).length;

/// Keeps every competition not followed in full in step with the clubs:
/// 'clubs' when at least one followed club plays there, otherwise not followed.
void syncModes(Map<String, String> modes, Set<String> followed, Iterable<ClubOption> clubs) {
  final slugs = {...modes.keys, ...clubs.expand((c) => c.leagues)};
  for (final slug in slugs) {
    if (modes[slug] == 'all') continue;
    if (followedIn(slug, followed, clubs) > 0) {
      modes[slug] = 'clubs';
    } else {
      modes.remove(slug);
    }
  }
}

/// Tap on a competition card: follow it in full, or drop back to "only my clubs" / not followed.
void toggleWhole(String slug, Map<String, String> modes, Set<String> followed, Iterable<ClubOption> clubs) {
  if (modes[slug] == 'all') {
    modes.remove(slug);
  } else {
    modes[slug] = 'all';
  }
  syncModes(modes, followed, clubs);
}

/// Pick or drop one club. Picking it inside a league card makes that league "only my clubs".
void toggleClub(String id, Map<String, String> modes, Set<String> followed, Iterable<ClubOption> clubs, {String? inLeague}) {
  if (!followed.remove(id)) {
    followed.add(id);
    if (inLeague != null && modes[inLeague] == 'all') modes.remove(inLeague);
  }
  syncModes(modes, followed, clubs);
}

String clubCount(int n) => n == 1 ? 'نادي واحد' : n == 2 ? 'ناديين' : '$n أندية';

/// "دوري روشن كامل · 2 أندية من الإنجليزي"
String followSummary(Map<String, String> modes, Set<String> followed, Iterable<ClubOption> clubs) {
  final parts = <String>[];
  final counted = <String>{};
  for (final c in followCompetitions) {
    if (modes[c.slug] == 'all') {
      parts.add('${c.slug == 'ksa.1' ? 'دوري روشن' : c.arabic} كامل');
    } else if (!c.cup) {
      final ids = clubs.where((k) => k.leagues.contains(c.slug) && followed.contains(k.id)).map((k) => k.id).toSet()
        ..removeAll(counted);
      if (ids.isNotEmpty) parts.add('${clubCount(ids.length)} من ${c.shortName}');
      counted.addAll(ids);
    }
  }
  final rest = followed.difference(counted).length;
  if (rest > 0) parts.add(counted.isEmpty ? clubCount(rest) : '${clubCount(rest)} أخرى');
  return parts.isEmpty ? 'ما اخترت شي بعد' : parts.join(' · ');
}
