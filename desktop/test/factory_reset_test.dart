import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/screens/root.dart';
import 'package:fzytv/services/factory_reset.dart';
import 'package:fzytv/services/store.dart';
import 'package:fzytv/services/watch_progress.dart';

void main() {
  testWidgets('erasing app data clears the store and returns to first run', (tester) async {
    final dir = Directory('build/reset_test_data');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final store = AppStore.shared;
    store.dataDir = dir;
    store.accounts = [Account(id: 'test', name: 'Test', kind: AccountKind.m3u, server: 'https://example.invalid/list')];
    store.activeId = 'test';
    store.favorites = ['test|live|123'];
    store.resume = {'test|movie': 10};
    store.recents = ['123'];
    store.settings = Settings()
      ..askedName = true
      ..askedFollows = true
      ..userName = 'Test'
      ..competitionModes = {'eng.1': 'all'}
      ..followedClubs = {'359'}
      ..matchPicks = {'eng.1': '123'};
    File('${dir.path}/state.json').writeAsStringSync(store.exportJson());
    final guides = Directory('${dir.path}/guides')..createSync();
    File('${guides.path}/test.xml').writeAsStringSync('guide');
    File('${dir.path}/espn-clubs.json').writeAsStringSync('clubs');
    WatchProgress.shared.load(dir);
    WatchProgress.shared.recordMovie('test', const Movie(id: 'movie', name: 'Movie', categoryId: 'c', url: 'u'), 600, 2400);
    File('${dir.path}/watch_progress.json').writeAsStringSync('progress');

    await tester.runAsync(FactoryReset.run);

    expect(store.accounts, isEmpty);
    expect(store.activeId, isNull);
    expect(store.favorites, isEmpty);
    expect(store.resume, isEmpty);
    expect(store.recents, isEmpty);
    expect(store.settings.askedName, isFalse);
    expect(store.settings.askedFollows, isFalse);
    expect(store.settings.userName, isEmpty);
    expect(store.settings.competitionModes, isEmpty);
    expect(store.settings.followedClubs, isEmpty);
    expect(store.settings.matchPicks, isEmpty);
    expect(WatchProgress.shared.points, isEmpty);
    expect(WatchProgress.shared.entries, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(dir.listSync(), isEmpty);

    await tester.pumpWidget(const MaterialApp(home: RootView()));
    expect(find.byType(WelcomeView), findsOneWidget);
    expect(find.byType(AddAccountForm), findsOneWidget);
    expect(find.byType(NameSetupView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    dir.deleteSync(recursive: true);
  });
}
