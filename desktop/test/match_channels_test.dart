// Times the match -> channel lookup: the old per-tap scan against MatchChannelFinder.
// The IPTV server is simulated: every guide request waits [latency], like get_short_epg over the internet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/match_channels.dart';
import 'package:fzytv/services/epg.dart';
import 'package:fzytv/services/fold.dart';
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
  fullGuideTests();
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

    expect(first.candidates.length, 160); // no full guide: broadcaster first, then sports, capped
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
    // The broadcaster comes first but never shuts the others out: the match may be on another channel.
    expect(f.candidates(match).map((ch) => ch.id), ['thmanyah', 'ssc', 'other']);
    expect(f.regionalOf(match, f.candidates(match)).map((ch) => ch.id), ['thmanyah', 'ssc']);
  });
}

// MARK: Full guide (XMLTV), word index, whole words, tiers, picks

EpgItem prog(String title, Duration fromKickoff, {String sub = '', String desc = '', Duration length = const Duration(hours: 2)}) =>
    EpgItem(title: title, sub: sub, desc: desc, start: kickoff.add(fromKickoff), end: kickoff.add(fromKickoff).add(length));

final afcMatch = Match(
  id: 'm2', league: 'AFC', leagueSlug: 'afc.champions', date: kickoff, state: MatchState.live, clock: "30'",
  home: const Team(name: 'Al-Shamal'), away: const Team(name: 'Al Hilal'),
);

MatchChannelFinder finderWith(Catalog c, Map<String, List<EpgItem>> items, {List<String>? asked}) => MatchChannelFinder(
      fetchGuide: (ch) async {
        asked?.add(ch.name);
        return const [];
      },
      catalog: () => c,
      fullGuide: () => GuideData(items, indexGuide(items)),
      pickFor: (_) => null,
      savePick: (_, __) {},
    );

/// A real-sized playlist: 54k channels; SSC and Thamanya have no XMLTV guide (as on the real account).
(Catalog, GuideData) realShape() {
  final c = Catalog();
  c.liveCats = [const Category('1', 'General'), const Category('2', 'Sports')];
  var n = 0;
  Channel ch(String name, String cat, String? epg) => Channel(id: '${n++}', name: name, categoryId: cat, url: 'x', number: n, streamId: n, epgId: epg);
  final items = <String, List<EpgItem>>{};
  for (var i = 0; i < 54000; i++) {
    final id = 'g${i % 3400}';
    c.live.add(ch('General $i', i % 5 == 0 ? '2' : '1', id));
    items[id] ??= [prog('Magazine ${i % 3400}', const Duration(minutes: -30)), prog('Al Hilal classics', const Duration(hours: 6))];
  }
  for (var i = 1; i <= 6; i++) {
    c.live.add(ch('AR: SSC $i HD', '2', 'ssc$i'));
  }
  for (var i = 1; i <= 3; i++) {
    c.live.add(ch('SA: THAMANYA $i', '2', null));
  }
  c.live.add(ch('beIN SPORTS 1 HD', '2', 'beINSports1.qa'));
  c.live.add(ch('QA: beIN SPORTS 1', '2', 'beINSports1.qa')); // same guide id, second stream
  items['beINSports1.qa'] = [prog('Al Shamal SC (QAT) vs Al Hilal SFC (KSA) - AFC Champions League Elite - MD 3', const Duration(minutes: -15))];
  c.live.add(ch('SportKlub 6 HR', '2', 'sportklub6.hr'));
  items['sportklub6.hr'] = [prog('LIVE: Nogomet - LP Azije ELITE: Shamal - Hilal', const Duration(minutes: -15))];
  c.live.add(ch('Event 3: Hilal vs Shamal', '1', null)); // no guide, named after the match
  return (c, GuideData(items, indexGuide(items)));
}

void fullGuideTests() {
  test('full guide: finds the match on any channel, asks the server only for broadcaster channels without a guide', () async {
    final (c, g) = realShape();
    final asked = <String>[];
    final f = MatchChannelFinder(
      fetchGuide: (ch) async {
        asked.add(ch.name);
        return const [];
      },
      catalog: () => c,
      fullGuide: () => g,
      pickFor: (_) => null,
      savePick: (_, __) {},
    );
    final sw = Stopwatch()..start();
    final first = f.result(afcMatch); // index build + score, cold
    final coldMs = sw.elapsedMilliseconds;
    await f.ensure(afcMatch);
    final r = f.result(afcMatch);
    sw.reset();
    f.result(afcMatch);
    final again = sw.elapsedMicroseconds;
    // ignore: avoid_print
    print('full guide: cold ${coldMs} ms (index + score over ${c.live.length} channels), reopen $again us, '
        'candidates ${r.candidates.length}, asked ${asked.length}');

    expect(first.fromFullGuide, isTrue);
    expect(r.sure.map((c) => c.name), ['beIN SPORTS 1 HD', 'QA: beIN SPORTS 1', 'SportKlub 6 HR', 'Event 3: Hilal vs Shamal']);
    expect(r.candidates.take(9).map((c) => c.name), [for (var i = 1; i <= 6; i++) 'AR: SSC $i HD', for (var i = 1; i <= 3; i++) 'SA: THAMANYA $i']);
    expect(asked.toSet(), {for (var i = 1; i <= 6; i++) 'AR: SSC $i HD', for (var i = 1; i <= 3; i++) 'SA: THAMANYA $i'});
    expect(r.done, isTrue);
    expect(r.best?.name, isNull, reason: 'beIN 1 and SportKlub 6 tie at the top');
    expect(r.regional.length, 9);
    expect(coldMs, lessThan(1500));
  });

  test('broadcaster channel ranks first and is the confident pick', () {
    final c = Catalog()..liveCats = [const Category('1', 'Sports')];
    c.live.addAll([
      const Channel(id: 'o', name: 'Sport TV 1', categoryId: '1', url: 'x', number: 1, streamId: 1, epgId: 'o'),
      const Channel(id: 's', name: 'AR: SSC 1 HD', categoryId: '1', url: 'x', number: 2, streamId: 2, epgId: 's'),
    ]);
    final f = finderWith(c, {
      'o': [prog('Al Hilal v Al Nassr', Duration.zero)],
      's': [prog('دوري روشن: الهلال × النصر', const Duration(minutes: -10))],
    });
    final r = f.result(match);
    expect(r.sure.map((c) => c.id), ['s', 'o']);
    expect(r.best?.id, 's');
  });

  test('streams of one guide channel (SD / HD) are not a tie for the one-tap pick', () {
    final c = Catalog()..liveCats = [const Category('1', 'Sports')];
    c.live.addAll([
      const Channel(id: 'sd', name: 'beIN SPORTS 1 SD', categoryId: '1', url: 'x', number: 1, streamId: 1, epgId: 'b1'),
      const Channel(id: 'hd', name: 'beIN SPORTS 1 HD', categoryId: '1', url: 'x', number: 2, streamId: 2, epgId: 'b1'),
    ]);
    final f = finderWith(c, {'b1': [prog('Al Shamal vs Al Hilal', Duration.zero)]});
    final r = f.result(afcMatch);
    expect(r.sure.length, 2);
    expect(r.best?.id, 'sd');
  });

  test('whole words only: "بالنصر" (to victory) is not Al Nassr, "international" is not Inter', () {
    final home = MatchChannelFinder.teamTokens('Al Hilal'), away = MatchChannelFinder.teamTokens('Al Nassr');
    expect(MatchChannelFinder.matchHit([prog('الهلال: الظفر بالنصر', Duration.zero)], ' ', home, away, kickoff).tier, 0);
    final inter = MatchChannelFinder.teamTokens('Inter Milan');
    expect(MatchChannelFinder.hasAny(fold('Football International'), inter), isFalse);
    expect(MatchChannelFinder.hasAny(fold('Inter - Juventus'), inter), isTrue);
    expect(MatchChannelFinder.hasAny(fold('Al-Nasr v Damac'), away), isTrue, reason: 'spelling alias');
    expect(fold('الأهلي'), fold('الاهلي'));
    expect(fold('Atlético'), ' atletico ');
  });

  test('kick-off window: starts 2 h before to 30 min after, or on air at kick-off', () {
    final h = MatchChannelFinder.teamTokens('Al Hilal'), a = MatchChannelFinder.teamTokens('Al Nassr');
    int tier(EpgItem p) => MatchChannelFinder.matchHit([p], ' ', h, a, kickoff).tier;
    expect(tier(prog('Hilal v Nassr', const Duration(minutes: 20))), 1);
    expect(tier(prog('Hilal v Nassr', const Duration(minutes: 45))), 0);
    expect(tier(prog('Hilal v Nassr', const Duration(minutes: -150), length: const Duration(hours: 3))), 1, reason: 'on air at kick-off');
    expect(tier(prog('Hilal v Nassr', const Duration(hours: -3), length: const Duration(hours: 1))), 0, reason: 'earlier replay slot');
  });

  test('tiers: sub-title, split title/sub-title, description, channel name', () {
    final h = MatchChannelFinder.teamTokens('Al Hilal'), a = MatchChannelFinder.teamTokens('Al Nassr');
    MatchHit hit(EpgItem p) => MatchChannelFinder.matchHit([p], ' ', h, a, kickoff);
    expect(hit(prog('Roshn League', Duration.zero, sub: 'Al Hilal v Al Nassr')).tier, 1);
    expect(hit(prog('Al Hilal', Duration.zero, sub: 'against Al Nassr')).tier, 2);
    expect(hit(prog('Saudi football live', Duration.zero, desc: 'Al Hilal host Al Nassr')).tier, 3);
    expect(MatchChannelFinder.matchHit(const [], fold('EVENT 3: Hilal vs Nassr'), h, a, kickoff).tier, 4);
    expect(hit(prog('Al Hilal TV magazine', Duration.zero)).oneTeam, isTrue);
  });

  test('one team counts as "maybe" only on a broadcaster channel', () {
    final c = Catalog()..liveCats = [const Category('1', 'Sports')];
    c.live.addAll([
      const Channel(id: 'o', name: 'Sport TV 1', categoryId: '1', url: 'x', number: 1, streamId: 1, epgId: 'o'),
      const Channel(id: 's', name: 'AR: SSC 2', categoryId: '1', url: 'x', number: 2, streamId: 2, epgId: 's'),
    ]);
    final f = finderWith(c, {'o': [prog('Al Hilal magazine', Duration.zero)], 's': [prog('Al Hilal pre-match', Duration.zero)]});
    final r = f.result(match);
    expect(r.sure, isEmpty);
    expect(r.maybe.map((c) => c.id), ['s']);
  });

  test('the channel picked last time for a competition comes first', () {
    final c = Catalog()..liveCats = [const Category('1', 'General')];
    c.live.addAll([
      const Channel(id: 'a', name: 'AR: SSC 1', categoryId: '1', url: 'x', number: 1, streamId: 1),
      const Channel(id: 'mine', name: 'My channel', categoryId: '1', url: 'x', number: 2, streamId: 2),
    ]);
    final picks = <String, String>{};
    final f = MatchChannelFinder(fetchGuide: (_) async => const [], catalog: () => c, pickFor: (l) => picks[l], savePick: (l, id) => picks[l] = id);
    expect(f.result(match).picked, isNull);
    f.remember(match, c.live[1]);
    expect(picks, {'ksa.1': 'mine'});
    final r = f.result(match);
    expect(r.picked?.id, 'mine');
    expect(r.candidates.first.id, 'mine');
  });

  test('XMLTV file: streamed, gzip or plain, sub-title kept, window and channel filters, cached file reused', () async {
    final dir = Directory.systemTemp.createTempSync('fzytv_guide_');
    addTearDown(() => dir.deleteSync(recursive: true));
    String d(Duration x) {
      final t = DateTime.now().toUtc().add(x);
      String p(int v) => v.toString().padLeft(2, '0');
      return '${t.year}${p(t.month)}${p(t.day)}${p(t.hour)}${p(t.minute)}${p(t.second)} +0000';
    }

    final xml = '<?xml version="1.0" encoding="UTF-8"?><tv>'
        '<channel id="beINSports1.qa"><display-name>beIN 1</display-name></channel>'
        '<programme start="${d(const Duration(hours: 1))}" stop="${d(const Duration(hours: 3))}" channel="beINSports1.qa">'
        '<title>Al Shamal SC vs Al Hilal SFC</title><sub-title>AFC Champions League &amp; more</sub-title><desc>${'x' * 500}</desc></programme>'
        '<programme start="${d(const Duration(hours: 40))}" stop="${d(const Duration(hours: 42))}" channel="beINSports1.qa"><title>Too late</title></programme>'
        '<programme start="${d(const Duration(hours: -6))}" stop="${d(const Duration(hours: -5))}" channel="beINSports1.qa"><title>Too old</title></programme>'
        '<programme start="${d(Duration.zero)}" stop="${d(const Duration(hours: 1))}" channel="unused.de"><title>Not in the playlist</title></programme>'
        '<programme start="${d(Duration.zero)}" stop="${d(const Duration(hours: 1))}" channel="beINSports1.qa"><title><![CDATA[الهلال × النصر]]></title></programme>'
        '</tv>';
    final plain = File('${dir.path}/plain.xml')..writeAsStringSync(xml);
    final gz = File('${dir.path}/gz.xml')..writeAsBytesSync(gzip.encode(utf8.encode(xml)));
    for (final f in [plain, gz]) {
      final items = await parseXmltvFile(f.path, {'beINSports1.qa'});
      expect(items.keys, ['beINSports1.qa']);
      final l = items['beINSports1.qa']!;
      expect(l.map((e) => e.title), ['الهلال × النصر', 'Al Shamal SC vs Al Hilal SFC']);
      expect(l[1].sub, 'AFC Champions League & more');
      expect(l[1].desc.length, 300);
      final words = indexGuide(items);
      expect(words['hilal'], ['beINSports1.qa']);
      expect(words['النصر'], ['beINSports1.qa']);
    }
    // A fresh file is reused: the (unreachable) server is not asked.
    final g = await loadGuideFile('http://127.0.0.1:9/xmltv.php', plain.path, {'beINSports1.qa'});
    expect(g.fromCache, isTrue);
    expect(g.items['beINSports1.qa']!.length, 2);
    // No file and no server: empty, no crash.
    final none = await loadGuideFile('http://127.0.0.1:9/xmltv.php', '${dir.path}/none.xml', {'x'});
    expect(none.items, isEmpty);
  });
}
