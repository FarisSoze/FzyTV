import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/net.dart';
import 'fold.dart';
import 'follow_catalog.dart';
import 'matches.dart';
import 'store.dart';

class ClubOption {
  const ClubOption({required this.id, required this.name, this.logo, required this.leagues});
  final String id, name;
  final String? logo;
  final Set<String> leagues;

  String get arabic => MatchesService.arabic(name);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'logo': logo, 'leagues': leagues.toList()};

  static ClubOption? fromJson(dynamic value) {
    if (value is! Map || value['id'] is! String || value['name'] is! String) return null;
    return ClubOption(id: value['id'] as String, name: value['name'] as String,
      logo: value['logo'] as String?, leagues: (value['leagues'] is List ? value['leagues'] as List : []).whereType<String>().toSet());
  }
}

/// One local search over the cached ESPN team catalog. Selected competitions rank first.
List<ClubOption> searchClubs(Iterable<ClubOption> clubs, String query, Set<String> selectedLeagues) {
  final words = foldedWords(fold(query)).toList();
  final found = clubs.where((club) {
    final text = fold('${club.name} ${club.arabic}');
    return words.every((word) => text.contains(word));
  }).toList();
  found.sort((a, b) {
    final aSelected = a.leagues.any(selectedLeagues.contains) ? 0 : 1;
    final bSelected = b.leagues.any(selectedLeagues.contains) ? 0 : 1;
    if (aSelected != bSelected) return aSelected.compareTo(bSelected);
    return a.arabic.compareTo(b.arabic);
  });
  return found;
}

class ClubCatalog extends ChangeNotifier {
  ClubCatalog._();
  static final shared = ClubCatalog._();
  List<ClubOption> clubs = [];
  bool loading = false;
  Future<void>? _pending;
  int _generation = 0;

  File get _cache => File('${AppStore.shared.dataDir.path}${Platform.pathSeparator}espn-clubs.json');

  Future<void> load(Set<String> selected) => _pending ??= _load(selected).whenComplete(() => _pending = null);

  Future<void> _load(Set<String> selected) async {
    final generation = _generation;
    DateTime? saved;
    try {
      final data = jsonDecode(await _cache.readAsString()) as Map<String, dynamic>;
      saved = DateTime.tryParse(data['savedAt'] as String? ?? '');
      clubs = withoutNationalTeams((data['clubs'] as List).map(ClubOption.fromJson).whereType<ClubOption>());
      notifyListeners();
    } catch (_) {}
    if (saved != null && clubs.isNotEmpty && DateTime.now().difference(saved).inDays < 7) return;

    loading = true;
    notifyListeners();
    final slugs = <String>{...selected, ...MatchesService.leagues.map((league) => league.$1)}
      ..removeWhere(isNationalCompetition);
    final fetched = await Future.wait(slugs.map(fetchLeague));
    if (generation != _generation) return;
    final merged = <String, ClubOption>{for (final club in clubs) club.id: club};
    for (final club in fetched.expand((list) => list)) {
      final old = merged[club.id];
      merged[club.id] = ClubOption(id: club.id, name: club.name, logo: club.logo ?? old?.logo,
        leagues: {...?old?.leagues, ...club.leagues});
    }
    if (merged.isNotEmpty) {
      clubs = merged.values.toList();
      try {
        final tmp = File('${_cache.path}.tmp');
        await tmp.writeAsString(jsonEncode({'savedAt': DateTime.now().toIso8601String(), 'clubs': clubs.map((c) => c.toJson()).toList()}));
        await tmp.rename(_cache.path);
      } catch (_) {}
    }
    loading = false;
    notifyListeners();
  }

  Future<void> stopAndClear() async {
    _generation++;
    try { await _pending; } catch (_) {}
    clubs = [];
    loading = false;
    notifyListeners();
  }

  /// Drops national-team competitions from every club, and the teams that only play in those (Saudi Arabia).
  static List<ClubOption> withoutNationalTeams(Iterable<ClubOption> clubs) => [
        for (final c in clubs)
          if (c.leagues.any((l) => !isNationalCompetition(l)))
            c.leagues.any(isNationalCompetition)
                ? ClubOption(id: c.id, name: c.name, logo: c.logo, leagues: c.leagues.where((l) => !isNationalCompetition(l)).toSet())
                : c,
      ];

  static Future<List<ClubOption>> fetchLeague(String slug) async {
    if (isNationalCompetition(slug)) return [];
    try {
      final data = await Net.json('https://site.api.espn.com/apis/site/v2/sports/soccer/$slug/teams');
      if (data is! Map) return [];
      final out = <ClubOption>[];
      for (final sport in (data['sports'] as List? ?? []).whereType<Map>()) {
        for (final league in (sport['leagues'] as List? ?? []).whereType<Map>()) {
          for (final entry in (league['teams'] as List? ?? []).whereType<Map>()) {
            final team = entry['team'];
            if (team is! Map || team['id'] is! String || team['displayName'] is! String) continue;
            final logos = team['logos'];
            final logo = logos is List && logos.isNotEmpty && logos.first is Map ? (logos.first as Map)['href'] as String? : null;
            out.add(ClubOption(id: team['id'] as String, name: team['displayName'] as String, logo: logo, leagues: {slug}));
          }
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }
}
