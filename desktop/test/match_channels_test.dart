// Times the match -> channel lookup: the old per-tap scan against MatchChannelFinder.
// The IPTV server is simulated: every guide request waits [latency], like get_short_epg over the internet.
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/match_channels.dart';
import 'package:fzytv/services/matches.dart';

const latency = Duration(milliseconds: 150);
final kickoff = DateTime.now().subtract(const Duration(minutes: 30)); // live, 30 minutes in

Catalog bigCatalog() {
  final c = Catalog();
  c.liveCats = [const Category('1', 'News'), const Category('2', 'Sports'), const Category('3', 'Movies')];
  var n = 0;
  Channel ch(String name, String cat) => Channel(id: '${n++}', name: name, categoryId: cat, url: 'x', number: n, streamId: n);
  for (var i = 0; i < 30000; i++) {
    c.live.add(ch('General $i', i.isEven ? '1' : '3'));
  }
  for (var i = 1; i <= 30; i++) {
    c.live.add(ch('AR: SSC $i HD', '2'));
  }
  for (var i = 1; i <= 160; i++) {
    c.live.add(ch('Sport TV $i', '2'));
  }
  return c;
}

List<EpgItem> guideFor(Channel c) {
  // SSC 3 carries the match; Sport TV 7 shows a programme naming one team.
  final title = c.name == 'AR: SSC 3 HD'
      ? 'دوري روشن: الهلال × النصر'
      : c.name == 'Sport TV 7'
          ? 'Al Hilal highlights'
          : 'Magazine';
  return [EpgItem(title: title, start: kickoff.subtract(const Duration(minutes: 10)), end: kickoff.add(const Duration(hours: 2)))];
}

Future<List<EpgItem>> slowGuide(Channel c) async {
  await Future<void>.delayed(latency);
  return guideFor(c);
}

final match = Match(
  id: 'm1', league: 'دوري روشن السعودي', leagueSlug: 'ksa.1', date: kickoff, state: MatchState.live, clock: "30'",
  home: const Team(name: 'Al Hilal'), away: const Team(name: 'Al Nassr'),
);

/// The lookup as it was: rank the whole playlist per tap, then ask the server 6 channels at a time.
Future<(List<Channel>, List<Channel>)> oldLookup(Catalog catalog) async {
  const sportWords = [
    'sport', 'رياض', 'bein', 'ssc', 'alkass', 'الكاس', 'ad sport', 'dubai sport', 'abu dhabi sport', 'shahid', 'thmanyah', 'ثمانية',
    'espn', 'sky sport', 'tnt sport', 'dazn', 'canal+ sport', 'supersport', 'eleven', 'arena sport', 'sport tv', 'football', 'كرة',
  ];
  final cats = {for (final c in catalog.liveCats) c.id: c.name.toLowerCase()};
  const regional = ['ssc', 'اس اس سي'];
  int score(Channel c) {
    final name = c.name.toLowerCase(), cat = cats[c.categoryId] ?? '';
    var s = 0;
    if (regional.any(name.contains)) s += 300;
    if (sportWords.any((w) => name.contains(w) || cat.contains(w))) s += 100;
    return s;
  }

  final cands = ([for (final c in catalog.live) (c, score(c))].where((e) => e.$2 >= 100).toList()..sort((a, b) => b.$2.compareTo(a.$2)))
      .take(160)
      .map((e) => e.$1)
      .toList();
  final home = MatchChannelFinder.teamTokens(match.home.name), away = MatchChannelFinder.teamTokens(match.away.name);
  final sure = <Channel>[], maybe = <Channel>[];
  for (var i = 0; i < cands.length; i += 6) {
    final batch = cands.sublist(i, i + 6 > cands.length ? cands.length : i + 6);
    final results = await Future.wait(batch.map((ch) async {
      final items = await slowGuide(ch);
      var best = 0;
      for (final it in items) {
        if (it.start.isAfter(match.date.add(const Duration(minutes: 15))) || it.end.isBefore(match.date.add(const Duration(minutes: 20)))) continue;
        final text = '${it.title} ${it.desc}'.toLowerCase();
        final h = home.any(text.contains), a = away.any(text.contains);
        final s = h && a ? 2 : (h || a ? 1 : 0);
        if (s > best) best = s;
      }
      return (ch, best);
    }));
    for (final (ch, s) in results) {
      if (s == 2) sure.add(ch);
      if (s == 1) maybe.add(ch);
    }
  }
  return (sure, maybe);
}

void main() {
  shortWordsStandAlone();
  final catalog = bigCatalog();

  test('old and new find the same channels; new is faster', () async {
    final sw = Stopwatch()..start();
    final (oldSure, oldMaybe) = await oldLookup(catalog);
    final oldMs = sw.elapsedMilliseconds;

    // Cold tap, nothing loaded before.
    final cold = MatchChannelFinder(fetchGuide: slowGuide, catalog: () => catalog);
    sw.reset();
    final first = cold.result(match); // what the screen shows the moment it opens
    final firstListMs = sw.elapsedMicroseconds / 1000;
    var firstSureMs = -1;
    cold.addListener(() {
      if (firstSureMs < 0 && cold.result(match).sure.isNotEmpty) firstSureMs = sw.elapsedMilliseconds;
    });
    await cold.ensure(match);
    final coldMs = sw.elapsedMilliseconds;
    final r = cold.result(match);
    await Future<void>.delayed(const Duration(milliseconds: 200)); // let the coalesced notification fire

    // Warm tap: the home screen prefetched while the user looked at it.
    final warm = MatchChannelFinder(fetchGuide: slowGuide, catalog: () => catalog);
    warm.prefetch([match]);
    await Future<void>.delayed(const Duration(milliseconds: 400 + 150 * 25 + 500));
    sw.reset();
    await warm.ensure(match);
    final w = warm.result(match);
    final warmMs = sw.elapsedMicroseconds / 1000;

    // Second open of the same match (back from the player).
    sw.reset();
    warm.result(match);
    final againUs = sw.elapsedMicroseconds;

    // ignore: avoid_print
    print('candidates=${r.candidates.length} sure=${r.sure.map((c) => c.name)} maybe=${r.maybe.map((c) => c.name)}\n'
        'OLD per-tap scan:        ${oldMs} ms until done\n'
        'NEW cold tap:            list on screen in ${firstListMs.toStringAsFixed(1)} ms, first sure channel at ${firstSureMs} ms, done in ${coldMs} ms\n'
        'NEW after home prefetch: done in ${warmMs.toStringAsFixed(1)} ms\n'
        'NEW reopen:              ${againUs} us');

    expect(first.candidates.length, 30);
    expect(r.sure.map((c) => c.id), oldSure.map((c) => c.id));
    expect(r.maybe, isEmpty);
    expect(w.done, isTrue);
    expect(w.sure.single.name, 'AR: SSC 3 HD');
    expect(coldMs, lessThan(oldMs));
    expect(warmMs, lessThan(50));
  });
}

void shortWordsStandAlone() {
  test('"ssc" is a whole word: TAGESSCHAU and Van Assche are not SSC channels', () {
    expect(hasWord('ar: ssc 1 hd', 'ssc'), isTrue);
    expect(hasWord('ssc1', 'ssc'), isTrue);
    expect(hasWord('de: tagesschau24 hd', 'ssc'), isFalse);
    expect(hasWord('van assche, luca vs tien', 'ssc'), isFalse);
    expect(hasWord('beinsports 1', 'bein'), isTrue);

    final c = Catalog();
    c.liveCats = [const Category('1', 'News')];
    c.live.addAll([
      const Channel(id: 'a', name: 'DE: TAGESSCHAU24 HD', categoryId: '1', url: 'x', number: 1, streamId: 1),
      const Channel(id: 'b', name: 'AR: SSC 1 HD', categoryId: '1', url: 'x', number: 2, streamId: 2),
    ]);
    final f = MatchChannelFinder(fetchGuide: (_) async => const [], catalog: () => c);
    expect(f.candidates(match).map((c) => c.name), ['AR: SSC 1 HD']);
  });

  test('Saudi competitions search SSC and Thmanyah before unrelated sports', () {
    final c = Catalog();
    c.liveCats = [const Category('1', 'Sports')];
    c.live.addAll([
      const Channel(id: 'other', name: 'beIN SPORTS 1', categoryId: '1', url: 'x', number: 1, streamId: 1),
      const Channel(id: 'thmanyah', name: 'SA: THAMANYA 1', categoryId: '1', url: 'x', number: 2, streamId: 2),
      const Channel(id: 'ssc', name: 'AR: SSC 1 HD', categoryId: '1', url: 'x', number: 3, streamId: 3),
    ]);
    final f = MatchChannelFinder(fetchGuide: (_) async => const [], catalog: () => c);
    expect(match.regional, 'SSC / Thmanyah');
    expect(f.candidates(match).map((ch) => ch.id), ['thmanyah', 'ssc']);
    expect(f.regionalOf(match, f.candidates(match)).map((ch) => ch.id), ['thmanyah', 'ssc']);
  });
}
