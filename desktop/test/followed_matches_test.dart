import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/services/matches.dart';
import 'package:fzytv/services/store.dart';
import 'package:fzytv/services/clubs.dart';

void main() {
  test('follow settings survive a backup and filter all matches', () {
    final original = AppStore.shared.settings;
    final service = MatchesService.shared;
    final previous = service.all;
    try {
      final settings = Settings()
        ..askedFollows = true
        ..competitionModes = {'eng.1': 'clubs', 'esp.1': 'all'}
        ..followedClubs = {'359'};
      final restored = Settings.fromJson(settings.toJson());
      expect(restored.askedFollows, isTrue);
      expect(restored.competitionModes, {'eng.1': 'clubs', 'esp.1': 'all'});
      expect(restored.followedClubs, {'359'});
      AppStore.shared.settings = restored;
      Match match(String league, String home, String id) => Match(
        id: '$league-$home', league: league, leagueSlug: league,
        date: DateTime(2026), state: MatchState.pre, clock: '',
        home: Team(name: home, id: id), away: const Team(name: 'Other', id: '0'),
      );
      service.all = [match('eng.1', 'Arsenal', '359'), match('eng.1', 'Chelsea', '1'),
        match('esp.1', 'Barcelona', '2'), match('ksa.kings.cup', 'Arsenal', '359')];
      expect(service.followed.map((m) => m.id), ['eng.1-Arsenal', 'esp.1-Barcelona', 'ksa.kings.cup-Arsenal']);
      restored.competitionModes['eng.1'] = 'all';
      expect(service.followed.map((m) => m.id), ['eng.1-Arsenal', 'eng.1-Chelsea', 'esp.1-Barcelona', 'ksa.kings.cup-Arsenal']);
    } finally {
      AppStore.shared.settings = original;
      service.all = previous;
    }
  });

  test('Arabic club search folds spelling variants and ranks chosen competition first', () {
    const options = [
      ClubOption(id: '1', name: 'Al Ahli', leagues: {'ksa.1'}),
      ClubOption(id: '2', name: 'Al Ittihad', leagues: {'ksa.kings.cup'}),
    ];
    expect(searchClubs(options, 'الاهلي', {'ksa.1'}).map((c) => c.id), ['1']);
    expect(searchClubs(options, 'ittihad', {'ksa.1'}).map((c) => c.id), ['2']);
    expect(searchClubs(options, '', {'ksa.kings.cup'}).map((c) => c.id), ['2', '1']);
  });
}
