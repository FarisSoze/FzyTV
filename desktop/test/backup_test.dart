import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/store.dart';
import 'package:fzytv/services/watch_progress.dart';

void main() {
  test('backup restores follows, channel picks, and Continue watching', () async {
    final dir = await Directory.systemTemp.createTemp('fzytv-backup-test-');
    final store = AppStore.shared;
    final progress = WatchProgress.shared;
    store.dataDir = dir;
    progress.load(dir);
    try {
      store.accounts = [Account(id: 'test', name: 'Test', kind: AccountKind.m3u, server: 'https://example.invalid/list')];
      store.activeId = 'test';
      store.settings = Settings()
        ..askedFollows = true
        ..competitionModes = {'eng.1': 'clubs'}
        ..followedClubs = {'359'}
        ..matchPicks = {'eng.1': 'channel-1'};
      progress.recordMovie('test', const Movie(id: 'movie-1', name: 'Movie', categoryId: 'films', url: 'https://example.invalid/movie'), 600, 2400);
      final backup = store.exportJson();

      store.settings = Settings();
      progress.replaceJson({});
      expect(store.importJson(backup), isTrue);
      expect(store.settings.competitionModes, {'eng.1': 'clubs'});
      expect(store.settings.followedClubs, {'359'});
      expect(store.settings.matchPicks, {'eng.1': 'channel-1'});
      expect(progress.point('test', 'movie-movie-1')?.position, 600);
      expect(progress.row('test', 'movie').single.id, 'movie-1');

      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(jsonDecode(File('${dir.path}/watch_progress.json').readAsStringSync()), jsonDecode(jsonEncode(progress.toJson())));

      final oldBackup = jsonDecode(backup) as Map<String, dynamic>..remove('watchProgress');
      expect(store.importJson(jsonEncode(oldBackup)), isTrue);
      expect(progress.points, isEmpty);
      expect(progress.entries, isEmpty);
    } finally {
      progress.clear();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });
}
