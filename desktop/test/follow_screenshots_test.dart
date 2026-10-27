// Screenshots of the follow picker with real ESPN crests. Opt in:
//   FZYTV_SCREENSHOTS=<output dir> flutter test test/follow_screenshots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/ui.dart';
import 'package:fzytv/screens/follow_setup.dart';
import 'package:fzytv/screens/follow_widgets.dart';
import 'package:fzytv/services/clubs.dart';
import 'package:fzytv/services/follow_catalog.dart';
import 'package:fzytv/services/store.dart';

import 'support/fonts.dart';

final _out = Platform.environment['FZYTV_SCREENSHOTS'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real network for crests

  setUpAll(() async {
    if (_out == null) return;
    await loadAppFonts();
    final lists = await Future.wait(followCompetitions.map((c) => ClubCatalog.fetchLeague(c.slug)));
    final merged = <String, ClubOption>{};
    for (final k in lists.expand((l) => l)) {
      final old = merged[k.id];
      merged[k.id] = ClubOption(id: k.id, name: k.name, logo: k.logo ?? old?.logo, leagues: {...?old?.leagues, ...k.leagues});
    }
    ClubCatalog.shared.clubs = merged.values.toList();
  });

  // Crests are drawn through ResizeImage (Crest asks for twice its size: 44, 42 and 34 px), so warm those exact keys for real.
  Future<void> warmCrests(WidgetTester tester) => tester.runAsync(() async {
        final urls = {...followCompetitions.map((c) => c.logo), ...ClubCatalog.shared.clubs.map((k) => k.logo)}
            .whereType<String>().expand((u) => [u, Crest.darkLogo(u)!]);
        await Future.wait([
          for (final u in urls)
            for (final w in [88, 84, 68])
              () async {
                final done = Completer<void>();
                final stream = ResizeImage(NetworkImage(u), width: w).resolve(ImageConfiguration.empty);
                late ImageStreamListener l;
                l = ImageStreamListener((_, __) { if (!done.isCompleted) done.complete(); },
                    onError: (_, __) { if (!done.isCompleted) done.complete(); });
                stream.addListener(l);
                await done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
              }(),
        ]);
      });

  Future<void> shot(WidgetTester tester, String name, Settings settings, {String? query, String? expanded}) async {
    AppStore.shared.settings = settings;
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    final key = GlobalKey();
    await warmCrests(tester);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Thmanyah',
          colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark, primary: AppColors.accent)),
      home: Directionality(textDirection: TextDirection.rtl, child: RepaintBoundary(key: key, child: Scaffold(body: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Colors.black),
        Image.file(File('assets/art/bg-home.jpg'), fit: BoxFit.cover),
        FollowSetupView(loadData: false, initialQuery: query, initialExpanded: expanded),
      ])))),
    ));
    // Let crests and the background load for real, then settle animations.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name').writeAsBytesSync(png!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Settings picked() => Settings()
    ..competitionModes = {'ksa.1': 'all', 'uefa.champions': 'all'}
    ..followedClubs = {for (final k in ClubCatalog.shared.clubs.where((k) => ['Arsenal', 'Liverpool'].contains(k.name))) k.id};

  testWidgets('leagues grid', (t) async {
    final s = picked();
    syncModes(s.competitionModes, s.followedClubs, ClubCatalog.shared.clubs);
    await shot(t, 'follow-1.png', s);
  }, skip: _out == null);

  testWidgets('expanded league', (t) async {
    final s = picked();
    syncModes(s.competitionModes, s.followedClubs, ClubCatalog.shared.clubs);
    await shot(t, 'follow-2.png', s, expanded: 'eng.1');
  }, skip: _out == null);

  testWidgets('search results', (t) async {
    final s = picked();
    syncModes(s.competitionModes, s.followedClubs, ClubCatalog.shared.clubs);
    await shot(t, 'follow-3.png', s, query: 'ال');
  }, skip: _out == null);
}
