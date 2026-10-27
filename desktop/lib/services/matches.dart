import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/net.dart';
import 'club_names.dart';
import 'store.dart';

class Team {
  const Team({required this.name, this.id, this.logo, this.score, this.short});
  final String name;
  final String? id;

  /// ESPN short name ("Hilal"), another way the guide may write the team.
  final String? short;
  final String? logo;
  final String? score;
}

enum MatchState { pre, live, post }

class Match {
  const Match({
    required this.id, required this.league, required this.leagueSlug, required this.date, required this.state,
    required this.clock, required this.home, required this.away, this.leagueLogo,
  });
  final String id, league, leagueSlug;
  final DateTime date;
  final MatchState state;
  final String clock; // "65'" while live
  final Team home, away;
  final String? leagueLogo;

  /// Who shows it in Saudi Arabia / MENA (ESPN only lists US channels).
  String? get regional => MatchesService.regionalBroadcaster(leagueSlug);
}

/// Top matches now / in the next two days (ESPN public scoreboard, no key needed).
class MatchesService extends ChangeNotifier {
  MatchesService._();
  static final MatchesService shared = MatchesService._();

  List<Match> top = [];
  List<Match> all = [];
  List<Match> get followed {
    final s = AppStore.shared.settings;
    return all.where((m) =>
      s.competitionModes[m.leagueSlug] == 'all' ||
      s.followedClubs.contains(m.home.id ?? m.home.name) ||
      s.followedClubs.contains(m.away.id ?? m.away.name)
    ).toList();
  }
  bool loading = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  int _generation = 0;

  void clear() {
    _generation++;
    top = [];
    all = [];
    loading = false;
    _last = DateTime.fromMillisecondsSinceEpoch(0);
    notifyListeners();
  }

  static const leagues = [
    ('ksa.1', 'دوري روشن السعودي', 100),
    ('ksa.kings.cup', 'كأس خادم الحرمين', 75),
    ('afc.champions', 'دوري أبطال آسيا للنخبة', 85),
    ('eng.1', 'الدوري الإنجليزي', 80),
    ('esp.1', 'الدوري الإسباني', 78),
    ('ita.1', 'الدوري الإيطالي', 60),
    ('ger.1', 'الدوري الألماني', 58),
    ('fra.1', 'الدوري الفرنسي', 55),
    ('uefa.champions', 'دوري أبطال أوروبا', 95),
    ('uefa.europa', 'الدوري الأوروبي', 50),
    ('fifa.world', 'كأس العالم', 120),
    ('fifa.worldq.afc', 'تصفيات كأس العالم - آسيا', 70),
  ];

  /// Clubs that make a match "big" (English name -> Arabic name, boost).
  static const clubs = <String, (String, int)>{
    'Al Hilal': ('الهلال', 40), 'Al Nassr': ('النصر', 40), 'Al Ittihad': ('الاتحاد', 35), 'Al Ahli': ('الأهلي', 33),
    'Al Shabab': ('الشباب', 15), 'Al Ettifaq': ('الاتفاق', 15), 'Al Taawoun': ('التعاون', 12), 'Al Qadsiah': ('القادسية', 12),
    'Al Fateh': ('الفتح', 8), 'Al Fayha': ('الفيحاء', 8), 'Al Khaleej': ('الخليج', 8), 'Al Riyadh': ('الرياض', 6),
    'Damac': ('ضمك', 6), 'Al Okhdood': ('الأخدود', 6), 'Al Kholood': ('الخلود', 6), 'Al Wehda': ('الوحدة', 6),
    'Al Orobah': ('العروبة', 6), 'Al Raed': ('الرائد', 6), 'Al Feiha': ('الفيحاء', 8), 'Abha': ('أبها', 5),
    'Al Faisaly': ('الفيصلي', 5), 'Al Najma': ('النجمة', 5), 'Al Hazem': ('الحزم', 5), 'Neom': ('نيوم', 8),
    'Real Madrid': ('ريال مدريد', 38), 'Barcelona': ('برشلونة', 38), 'Atletico Madrid': ('أتلتيكو مدريد', 18),
    'Manchester City': ('مانشستر سيتي', 30), 'Liverpool': ('ليفربول', 30), 'Arsenal': ('آرسنال', 26),
    'Manchester United': ('مانشستر يونايتد', 26), 'Chelsea': ('تشيلسي', 22), 'Tottenham': ('توتنهام', 15),
    'Bayern Munich': ('بايرن ميونخ', 28), 'Borussia Dortmund': ('بوروسيا دورتموند', 15),
    'Paris Saint-Germain': ('باريس سان جيرمان', 26), 'Internazionale': ('إنتر ميلان', 20), 'Inter Milan': ('إنتر ميلان', 20),
    'Juventus': ('يوفنتوس', 20), 'AC Milan': ('ميلان', 18), 'Napoli': ('نابولي', 12),
    'Al Ain': ('العين', 12), 'Al Sadd': ('السد', 12), 'Saudi Arabia': ('السعودية', 45),
  };

  static String? regionalBroadcaster(String slug) {
    switch (slug) {
      case 'ksa.1':
      case 'ksa.kings.cup':
      case 'afc.champions':
        return 'SSC / Thmanyah';
      case 'eng.1':
      case 'esp.1':
      case 'fra.1':
      case 'uefa.champions':
      case 'uefa.europa':
      case 'fifa.world':
        return 'beIN SPORTS';
    }
    return null;
  }

  /// Whole name first, then a name that starts with the key ("Al Hilal SFC").
  /// Never a match in the middle: "Shabab Al Ahli" is not "Al Ahli".
  static V? _lookup<V>(Map<String, V> map, String name) {
    final hit = map[name];
    if (hit != null) return hit;
    for (final e in map.entries) {
      if (name.startsWith('${e.key} ')) return e.value;
    }
    return null;
  }

  static (String, int)? _club(String name) => _lookup(clubs, name);

  static String arabic(String name) => clubArabicNames[name] ?? _club(name)?.$1 ?? _lookup(clubArabicNames, name) ?? name;
  static int _boost(String name) => _club(name)?.$2 ?? 0;

  void refresh({bool force = false}) {
    if (!force && DateTime.now().difference(_last).inSeconds < 600) return;
    _last = DateTime.now();
    loading = true;
    notifyListeners();
    _load();
  }

  Future<void> _load() async {
    final generation = _generation;
    // ESPN days are US Eastern; asking yesterday..+2 covers every time zone.
    final now = DateTime.now();
    final days = [for (var d = -1; d <= 2; d++) now.toUtc().subtract(const Duration(hours: 5)).add(Duration(days: d))]
        .map((d) => '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}')
        .toList();
    final futures = <Future<List<Match>>>[];
    for (final l in leagues) {
      for (final d in days) {
        futures.add(_fetch(l.$1, l.$2, d));
      }
    }
    final lists = await Future.wait(futures);
    if (generation != _generation) return;
    final seen = <String>{};
    final horizon = now.add(const Duration(hours: 48));
    final candidates = <Match>[];
    for (final m in lists.expand((x) => x)) {
      if (!seen.add(m.id)) continue;
      if (m.state == MatchState.live ||
          (m.state == MatchState.pre && m.date.isAfter(now.subtract(const Duration(hours: 3))) && m.date.isBefore(horizon))) {
        candidates.add(m);
      }
    }
    int score(Match m) {
      final league = leagues.firstWhere((l) => l.$1 == m.leagueSlug, orElse: () => ('', '', 30)).$3;
      final live = m.state == MatchState.live ? 1000 : 0;
      final soon = 40 - m.date.difference(now).inHours;
      return live + league + _boost(m.home.name) + _boost(m.away.name) + (soon > 0 ? soon : 0);
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    List<Match> byTime(List<Match> l) => [...l]..sort((a, b) {
        final la = a.state == MatchState.live ? 0 : 1, lb = b.state == MatchState.live ? 0 : 1;
        return la != lb ? la.compareTo(lb) : a.date.compareTo(b.date);
      });
    top = byTime(candidates.take(4).toList());
    all = byTime(candidates);
    loading = false;
    notifyListeners();
  }

  static Future<List<Match>> _fetch(String league, String name, String day) async {
    try {
      final obj = await Net.json('https://site.api.espn.com/apis/site/v2/sports/soccer/$league/scoreboard?dates=$day');
      if (obj is! Map<String, dynamic>) return [];
      final events = obj['events'];
      if (events is! List) return [];
      String? leagueLogo;
      final ls = obj['leagues'];
      if (ls is List && ls.isNotEmpty) {
        final logos = (ls.first as Map<String, dynamic>)['logos'];
        if (logos is List && logos.isNotEmpty) leagueLogo = (logos.first as Map<String, dynamic>).s('href');
      }
      final out = <Match>[];
      for (final e in events.whereType<Map<String, dynamic>>()) {
        final id = e.s('id'), ds = e.s('date');
        final comps = e['competitions'];
        if (id == null || ds == null || comps is! List || comps.isEmpty) continue;
        final date = DateTime.tryParse(ds.length == 17 ? ds.replaceAll('Z', ':00Z') : ds)?.toLocal();
        final comp = comps.first as Map<String, dynamic>;
        final teams = comp['competitors'];
        if (date == null || teams is! List || teams.length != 2) continue;
        final status = e['status'] is Map<String, dynamic> ? e['status'] as Map<String, dynamic> : <String, dynamic>{};
        final type = status['type'] is Map<String, dynamic> ? status['type'] as Map<String, dynamic> : <String, dynamic>{};
        final st = type.s('state') ?? 'pre';
        final state = st == 'in' ? MatchState.live : st == 'post' ? MatchState.post : MatchState.pre;
        Team team(Map<String, dynamic> t) {
          final info = t['team'] is Map<String, dynamic> ? t['team'] as Map<String, dynamic> : <String, dynamic>{};
          return Team(name: info.s('displayName') ?? '?', id: info.s('id'), short: info.s('shortDisplayName'), logo: info.s('logo'), score: state == MatchState.pre ? null : t.s('score'));
        }

        final ts = teams.cast<Map<String, dynamic>>();
        final home = ts.firstWhere((t) => t.s('homeAway') == 'home', orElse: () => ts[0]);
        final away = ts.firstWhere((t) => t.s('homeAway') == 'away', orElse: () => ts[1]);
        out.add(Match(
            id: id, league: name, leagueSlug: league, date: date, state: state, clock: status.s('displayClock') ?? '',
            home: team(home), away: team(away), leagueLogo: leagueLogo));
      }
      return out;
    } catch (_) {
      return [];
    }
  }
}
