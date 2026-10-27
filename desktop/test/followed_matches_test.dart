import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/services/matches.dart';
import 'package:fzytv/services/store.dart';

void main() {
  test('follow settings survive a backup and filter all matches', () {
    final original = AppStore.shared.settings;
    final service = MatchesService.shared;
    final previous = service.all;
    try {
      final settings = Settings()
        ..askedFollows = true
        ..onlyMyClubs = true
        ..followedLeagues = {'eng.1'}
        ..followedClubs = {'Arsenal'};
      final restored = Settings.fromJson(settings.toJson());
      expect(restored.askedFollows, isTrue);
      expect(restored.followedLeagues, {'eng.1'});
      expect(restored.followedClubs, {'Arsenal'});
      AppStore.shared.settings = restored;
      Match match(String league, String home) => Match(
        id: '$league-$home', league: league, leagueSlug: league,
        date: DateTime(2026), state: MatchState.pre, clock: '',
        home: Team(name: home), away: const Team(name: 'Other'),
      );
      service.all = [match('eng.1', 'Arsenal'), match('eng.1', 'Chelsea'), match('esp.1', 'Arsenal')];
      expect(service.followed.map((m) => m.id), ['eng.1-Arsenal']);
      restored.onlyMyClubs = false;
      expect(service.followed.map((m) => m.id), ['eng.1-Arsenal', 'eng.1-Chelsea']);
    } finally {
      AppStore.shared.settings = original;
      service.all = previous;
    }
  });
}
