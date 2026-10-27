import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/screens/follow_setup.dart';
import 'package:fzytv/services/clubs.dart';
import 'package:fzytv/services/follow_catalog.dart';
import 'package:fzytv/services/matches.dart';
import 'package:fzytv/services/store.dart';

import 'support/fonts.dart';

const _clubs = [
  ClubOption(id: '1', name: 'Al Hilal', leagues: {'ksa.1', 'ksa.kings.cup', 'afc.champions'}),
  ClubOption(id: '2', name: 'Al Nassr', leagues: {'ksa.1', 'afc.champions'}),
  ClubOption(id: '359', name: 'Arsenal', leagues: {'eng.1', 'uefa.champions'}),
  ClubOption(id: '363', name: 'Chelsea', leagues: {'eng.1'}),
  ClubOption(id: '86', name: 'Real Madrid', leagues: {'esp.1', 'uefa.champions'}),
];

void main() {
  setUpAll(loadAppFonts);

  test('picker order: five main leagues, other leagues, then cups; every fetched league is listed', () {
    expect(followCompetitions.take(5).map((c) => c.slug), ['ksa.1', 'eng.1', 'esp.1', 'ita.1', 'fra.1']);
    final firstCup = followCompetitions.indexWhere((c) => c.cup);
    expect(followCompetitions.skip(firstCup).every((c) => c.cup), isTrue);
    expect(followSlugs, containsAll(MatchesService.leagues.map((l) => l.$1)));
  });

  test('whole league, picked clubs and summary stay in step', () {
    final modes = <String, String>{};
    final followed = <String>{};
    toggleWhole('ksa.1', modes, followed, _clubs);
    expect(modes, {'ksa.1': 'all'});
    toggleClub('359', modes, followed, _clubs, inLeague: 'eng.1');
    toggleClub('363', modes, followed, _clubs, inLeague: 'eng.1');
    expect(modes['eng.1'], 'clubs');
    expect(modes['uefa.champions'], 'clubs'); // Arsenal also plays there
    expect(followedIn('eng.1', followed, _clubs), 2);
    expect(followSummary(modes, followed, _clubs), 'دوري روشن كامل · ناديين من الإنجليزي');

    // Picking a club inside a fully followed league makes it "only my clubs".
    toggleClub('1', modes, followed, _clubs, inLeague: 'ksa.1');
    expect(modes['ksa.1'], 'clubs');
    // Tapping the card follows it in full again; dropping the last club unfollows a league.
    toggleWhole('ksa.1', modes, followed, _clubs);
    expect(modes['ksa.1'], 'all');
    toggleClub('359', modes, followed, _clubs);
    toggleClub('363', modes, followed, _clubs);
    expect(modes.containsKey('eng.1'), isFalse);
    expect(modes.containsKey('uefa.champions'), isFalse);
    // Search picks keep a full league full.
    toggleClub('86', modes, followed, _clubs);
    expect(modes['ksa.1'], 'all');
    expect(modes['esp.1'], 'clubs');
    expect(followSummary({}, {}, _clubs), 'ما اخترت شي بعد');
  });

  testWidgets('tap a card, open its clubs, search and save', (tester) async {
    final original = AppStore.shared.settings;
    final previous = ClubCatalog.shared.clubs;
    AppStore.shared.settings = Settings();
    ClubCatalog.shared.clubs = [..._clubs];
    var done = false;
    try {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl,
          child: Scaffold(body: FollowSetupView(loadData: false, onDone: () => done = true)))));
      await tester.tap(find.text('دوري روشن السعودي'));
      await tester.pumpAndSettle();
      expect(find.text('دوري روشن كامل'), findsOneWidget);

      await tester.tap(find.text('اختر أندية').at(1)); // Premier League
      await tester.pumpAndSettle();
      expect(find.text('أندية الدوري الإنجليزي'), findsOneWidget);
      await tester.tap(find.text('Arsenal'));
      await tester.pumpAndSettle();
      expect(find.text('نادي'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'ريال');
      await tester.pumpAndSettle();
      expect(find.text('Real Madrid'), findsOneWidget);
      await tester.tap(find.text('Real Madrid'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('تم'));
      await tester.pumpAndSettle();
      final s = AppStore.shared.settings;
      expect(done, isTrue);
      expect(s.askedFollows, isTrue);
      expect(s.competitionModes['ksa.1'], 'all');
      expect(s.competitionModes['eng.1'], 'clubs');
      expect(s.followedClubs, {'359', '86'});
    } finally {
      AppStore.shared.settings = original;
      ClubCatalog.shared.clubs = previous;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
