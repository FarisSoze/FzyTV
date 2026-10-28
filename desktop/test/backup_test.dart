import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/store.dart';
import 'package:fzytv/services/watch_progress.dart';

void main() {
  test('backup restores follows, channel picks, and Continue watching',
      () async {
    final dir = await Directory.systemTemp.createTemp('fzytv-backup-test-');
    final store = AppStore.shared;
    final progress = WatchProgress.shared;
    store.dataDir = dir;
    progress.load(dir);
    try {
      store.accounts = [
        Account(
            id: 'test',
            name: 'Test',
            kind: AccountKind.m3u,
            server: 'https://example.invalid/list')
      ];
      store.activeId = 'test';
      store.settings = Settings()
        ..askedFollows = true
        ..competitionModes = {'eng.1': 'clubs'}
        ..followedClubs = {'359'}
        ..seekStep = 15
        ..matchPicks = {'eng.1': 'channel-1'};
      progress.recordMovie(
          'test',
          const Movie(
              id: 'movie-1',
              name: 'Movie',
              categoryId: 'films',
              url: 'https://example.invalid/movie'),
          600,
          2400);
      final backup = store.exportJson();
      final exported = jsonDecode(backup) as Map<String, dynamic>;
      expect(exported['backupVersion'], 2);
      expect((exported['settings'] as Map)['askedFollows'], isTrue);
      expect((exported['settings'] as Map)['competitionModes'],
          {'eng.1': 'clubs'});
      expect((exported['settings'] as Map)['followedClubs'], ['359']);
      expect((exported['settings'] as Map)['seekStep'], 15);
      expect(
          (exported['settings'] as Map)['matchPicks'], {'eng.1': 'channel-1'});
      expect(exported['watchProgress'], isA<Map>());

      store.settings = Settings();
      progress.replaceJson({});
      var homeRefreshes = 0;
      var continueRefreshes = 0;
      void onHome() => homeRefreshes++;
      void onContinue() => continueRefreshes++;
      store.addListener(onHome);
      progress.addListener(onContinue);
      expect(store.importJson(backup), isTrue);
      expect(homeRefreshes, 1);
      expect(continueRefreshes, 1);
      store.removeListener(onHome);
      progress.removeListener(onContinue);
      expect(store.settings.askedFollows, isTrue);
      expect(store.settings.competitionModes, {'eng.1': 'clubs'});
      expect(store.settings.followedClubs, {'359'});
      expect(store.settings.seekStep, 15);
      expect(store.settings.matchPicks, {'eng.1': 'channel-1'});
      expect(progress.point('test', 'movie-movie-1')?.position, 600);
      expect(progress.row('test', 'movie').single.id, 'movie-1');

      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(
          jsonDecode(
              File('${dir.path}/watch_progress.json').readAsStringSync()),
          jsonDecode(jsonEncode(progress.toJson())));

      final oldBackup = jsonDecode(backup) as Map<String, dynamic>
        ..remove('backupVersion')
        ..remove('watchProgress');
      (oldBackup['settings'] as Map)
        ..remove('askedFollows')
        ..remove('competitionModes')
        ..remove('followedClubs')
        ..remove('matchPicks');
      expect(store.importJson(jsonEncode(oldBackup)), isTrue);
      expect(store.settings.askedFollows, isTrue);
      expect(store.settings.competitionModes, {'eng.1': 'clubs'});
      expect(store.settings.followedClubs, {'359'});
      expect(store.settings.matchPicks, {'eng.1': 'channel-1'});
      expect(progress.point('test', 'movie-movie-1')?.position, 600);
      expect(progress.row('test', 'movie').single.id, 'movie-1');

      final before = store.exportJson();
      final corrupt = jsonDecode(backup) as Map<String, dynamic>;
      corrupt['favorites'] = ['valid', 42];
      expect(store.importJson(jsonEncode(corrupt)), isFalse);
      expect(store.exportJson(), before);
      final corruptProgress = jsonDecode(backup) as Map<String, dynamic>;
      ((corruptProgress['watchProgress'] as Map)['points'] as Map)
          .values
          .first['p'] = 'invalid';
      expect(store.importJson(jsonEncode(corruptProgress)), isFalse);
      expect(store.exportJson(), before);
      expect(store.importJson('{invalid json'), isFalse);
      expect(store.exportJson(), before);
    } finally {
      progress.clear();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });
}
