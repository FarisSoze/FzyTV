// Real-account timing. Runs only with FZYTV_REAL_BENCH=1 and FZYTV_XTREAM_HOST / _USER / _PASS in the environment (skipped otherwise);
// prints nothing about the server. FZYTV_GUIDE_DIR: where the downloaded guide goes (outside the repo).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/epg.dart';
import 'package:fzytv/services/match_channels.dart';
import 'package:fzytv/services/matches.dart';
import 'package:fzytv/services/xtream.dart';

void main() {
  final env = Platform.environment;
  // Opt-in: FZYTV_REAL_BENCH=1, so a plain `flutter test` never calls the server.
  final host = env['FZYTV_REAL_BENCH'] == '1' ? env['FZYTV_XTREAM_HOST'] : null;
  test('real account: sync, guide, cold and warm tap', () async {
    var server = host!.trim();
    if (!server.startsWith('http')) server = 'http://$server';
    while (server.endsWith('/')) {
      server = server.substring(0, server.length - 1);
    }
    final account = Account(name: 'bench', kind: AccountKind.xtream, server: server, username: env['FZYTV_XTREAM_USER']!, password: env['FZYTV_XTREAM_PASS']!);
    final tmp = env['FZYTV_GUIDE_DIR'] == null ? Directory.systemTemp.createTempSync('fzytv_bench_') : null;
    if (tmp != null) addTearDown(() => tmp.deleteSync(recursive: true)); // the downloaded guide never stays behind
    final epg = EpgService.shared..guideDir = env['FZYTV_GUIDE_DIR'] ?? tmp!.path;
    final sw = Stopwatch()..start();
    final catalog = await XtreamClient(account).loadCatalog();
    final syncMs = sw.elapsedMilliseconds;
    final rss0 = ProcessInfo.currentRss;
    MatchesService.shared.refresh(force: true);
    sw.reset();
    epg.prepare(catalog, account, force: true);
    await epg.guideLoading;
    final guideMs = sw.elapsedMilliseconds;
    final g = epg.guide;
    final progs = g.items.values.fold<int>(0, (a, l) => a + l.length);
    final guided = catalog.live.where(epg.inGuide).length;
    print('sync (catalog) $syncMs ms, live ${catalog.live.length}; full guide $guideMs ms '
        '(download ${g.downloadMs} ms, parse+index ${g.parseMs} ms, ${(g.fileBytes / 1e6).toStringAsFixed(1)} MB file), '
        '${g.items.length} guide ids, $progs programmes kept, ${g.words.length} index words, $guided channels covered, '
        'memory +${((ProcessInfo.currentRss - rss0) / 1e6).toStringAsFixed(0)} MB (RSS now ${(ProcessInfo.currentRss / 1e6).toStringAsFixed(0)} MB)');
    while (MatchesService.shared.loading) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final top = MatchesService.shared.top;
    final f = MatchChannelFinder(catalog: () => catalog, pickFor: (_) => null, savePick: (_, __) {});
    for (final m in top) {
      sw.reset();
      final shown = f.result(m);
      final shownMs = sw.elapsedMicroseconds / 1000;
      await f.ensure(m);
      final r = f.result(m);
      print('COLD ${m.leagueSlug} ${m.home.name} v ${m.away.name}: list ${shownMs.toStringAsFixed(1)} ms (sure ${shown.sure.length}), '
          'done ${sw.elapsedMilliseconds} ms, cands ${r.candidates.length}, sure ${r.sure.map((c) => c.name).toList()}, best ${r.best?.name}, maybe ${r.maybe.length}');
    }
    for (final m in top) {
      sw.reset();
      await f.ensure(m);
      f.result(m);
      print('WARM ${m.home.name}: ${(sw.elapsedMicroseconds / 1000).toStringAsFixed(2)} ms');
    }
    sw.reset();
    final again = await loadGuideFile(EpgService.guideUrl(catalog, account), '${epg.guideDir}${Platform.pathSeparator}${account.id}.xml',
        catalog.live.map((c) => c.epgId).whereType<String>().toSet());
    print('next launch (guide file reused: ${again.fromCache}): ${sw.elapsedMilliseconds} ms');
  }, skip: host == null ? 'set FZYTV_REAL_BENCH=1 and the FZYTV_XTREAM_* account to run' : false, timeout: const Timeout(Duration(minutes: 10)));
}
