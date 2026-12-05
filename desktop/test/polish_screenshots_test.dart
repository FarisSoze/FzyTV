// Screenshots of the main screens as an Android phone, tablet and TV, with worst-case data
// (long Arabic names, missing posters, huge counts, loading, empty and error states). Opt in:
//   FZYTV_SCREENSHOTS=<output dir> flutter test test/polish_screenshots_test.dart
// Posters and logos are never fetched here, so every picture shows its fallback.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/cast/cast_sheet.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/core/platform.dart';
import 'package:fzytv/core/tv_scale.dart';
import 'package:fzytv/core/tv_theme.dart';
import 'package:fzytv/core/ui.dart';
import 'package:fzytv/screens/home.dart';
import 'package:fzytv/screens/root.dart';
import 'package:fzytv/screens/vod.dart';
import 'package:fzytv/services/library.dart';
import 'package:fzytv/services/matches.dart';
import 'package:fzytv/services/store.dart';

import 'support/fonts.dart';

final _out = Platform.environment['FZYTV_SCREENSHOTS'];

/// Logical screen sizes: a 20:9 phone in landscape, a 10 inch tablet, a 1080p Android TV.
const devices = {
  'phone': Size(915, 412),
  'tablet': Size(1280, 800),
  'tv': Size(960, 540),
};

const longChannel = 'قناة الجزيرة الإخبارية - البث المباشر على مدار الساعة بجودة عالية FHD 1080p';
const longMovie = 'مهمة مستحيلة: الحساب الميت - الجزء الأول (نسخة المخرج الممتدة) 2023';

Catalog worstCatalog() {
  final cats = [
    const Category('1', 'beIN SPORTS'),
    const Category('2', 'القنوات الرياضية السعودية SSC و ثمانية | بجودة 4K و FHD'),
    for (var i = 3; i <= 16; i++) Category('$i', ['الأخبار', 'أطفال', 'وثائقي', 'MBC', 'روتانا', 'OSN', 'قرآن كريم', 'مصر'][i % 8]),
  ];
  const names = ['beIN Sports 1 HD', longChannel, 'SSC 1', 'MBC مصر ٢', 'ثمانية 1', 'Al Arabiya', 'روتانا سينما', 'ق'];
  final live = [
    for (var i = 0; i < 12843; i++)
      Channel(id: 'c$i', name: i < 8 ? names[i] : '${names[i % 8]} ${i ~/ 8}', categoryId: '${1 + i % 16}', url: 'http://x/$i.ts', number: i + 1),
  ];
  const movieNames = [longMovie, 'الفيل الأزرق', 'Oppenheimer', 'ولاد رزق ٣: القاضية', 'Dune: Part Two', 'كيرة والجن', 'Interstellar', 'ع'];
  final movies = [
    for (var i = 0; i < 96; i++)
      Movie(id: 'm$i', name: movieNames[i % 8], categoryId: '${1 + i % 4}', url: 'http://x/m$i.mp4', rating: i % 3 == 0 ? null : '${6 + i % 4}.${i % 10}'),
  ];
  final series = [
    for (var i = 0; i < 40; i++)
      Series(
        id: 's$i',
        name: i == 0 ? 'الاختيار: رجال الظل - القصة الكاملة التي لم تُروَ من قبل' : ['Breaking Bad', 'باب الحارة', 'The Last of Us', 'جعفر العمدة'][i % 4],
        categoryId: '${1 + i % 4}',
        rating: '8.${i % 10}',
        plot: 'بعد أحداث الموسم الماضي يعود الأبطال إلى المدينة ليكتشفوا أن كل شيء تغيّر، وأن الطريق إلى الحقيقة أطول مما تخيّلوا. ' * 3,
        episodes: [
          for (var e = 1; e <= 12; e++)
            Episode(
              id: 's$i-e$e', season: e <= 8 ? 1 : 2, number: e, url: 'http://x/e$e.mp4',
              title: e == 2 ? 'الحلقة الثانية: حين يعود الماضي ليطرق الباب من جديد ولا أحد مستعد' : 'الحلقة $e',
              plot: e.isEven ? 'يواجه الفريق قراراً صعباً بعد أن انكشف السر الذي حاول الجميع إخفاءه طوال الموسم.' : null,
            ),
        ],
      ),
  ];
  return Catalog()
    ..liveCats = cats
    ..live = live
    ..movieCats = [for (var i = 1; i <= 4; i++) Category('$i', ['أكشن', 'دراما', 'كوميدي', 'أفلام عربية حديثة ومدبلجة بجودة عالية'][i - 1])]
    ..movies = movies
    ..seriesCats = [for (var i = 1; i <= 4; i++) Category('$i', ['رمضان 2026', 'تركي', 'أجنبي', 'خليجي'][i - 1])]
    ..series = series;
}

List<Match> worstMatches() {
  final now = DateTime.now();
  Match m(int i, String home, String away, MatchState st, {String clock = ''}) => Match(
        id: 'g$i', league: i == 1 ? 'دوري أبطال آسيا للنخبة - دور المجموعات' : 'دوري روشن السعودي', leagueSlug: 'ksa.1',
        date: now.add(Duration(hours: 3 * i)), state: st, clock: clock,
        home: Team(name: home, score: st == MatchState.live ? '2' : null), away: Team(name: away, score: st == MatchState.live ? '1' : null));
  return [
    m(0, 'الهلال', 'النصر', MatchState.live, clock: "67'"),
    m(1, 'بوروسيا مونشنغلادباخ', 'آينتراخت فرانكفورت', MatchState.pre),
    m(2, 'الاتحاد', 'الأهلي', MatchState.pre),
    m(3, 'الشباب', 'الاتفاق', MatchState.pre),
    m(9, 'التعاون', 'الفتح', MatchState.pre),
  ];
}

void main() {
  setUpAll(() async {
    if (_out == null) return;
    await loadAppFonts();
    Directory(_out!).createSync(recursive: true);
    final store = AppStore.shared;
    store.dataDir = Directory.systemTemp.createTempSync('fzytv-shots');
    store.accounts = [Account(id: 'a', name: 'اشتراكي', kind: AccountKind.xtream, server: 'http://example.invalid', username: 'u', password: 'p')];
    store.activeId = 'a';
    store.settings
      ..askedName = true
      ..askedFollows = true
      ..userName = 'عبدالرحمن'
      ..competitionModes = {'ksa.1': 'all'};
  });

  void seed({bool loading = false, String? error, bool empty = false}) {
    Library.shared.accountInfo = AccountInfo(expiry: DateTime.now().add(const Duration(days: 3, hours: 2)), maxConnections: 2, activeConnections: 1);
    Library.shared.debugSet(empty ? Catalog() : worstCatalog(), loading: loading, error: error);
    MatchesService.shared
      ..all = worstMatches()
      ..top = worstMatches();
  }

  Future<void> shot(WidgetTester tester, String device, String name, Widget page, {Future<void> Function()? after, bool save = true}) async {
    final size = devices[device]!;
    debugAndroid = true;
    debugTv = device == 'tv' ? true : null;
    FocusManager.instance.highlightStrategy = device == 'tv' ? FocusHighlightStrategy.alwaysTraditional : FocusHighlightStrategy.alwaysTouch;
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(() {
      tester.view.reset();
      debugAndroid = null;
      debugTv = null;
    });
    final key = GlobalKey();
    final base = ThemeData(
      brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Thmanyah',
      colorScheme: ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark, primary: AppColors.accent),
      scaffoldBackgroundColor: AppColors.bg,
    );
    // Same wrapping as FzyApp.build (lib/main.dart).
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: isTv ? tvTheme(base) : base,
        builder: (context, child) {
          final app = Directionality(textDirection: TextDirection.rtl, child: child!);
          return isAndroidPhone ? ColoredBox(color: Colors.black, child: SafeArea(top: false, bottom: false, child: TvScale(child: app))) : TvScale(child: app);
        },
        home: Scaffold(body: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Colors.black),
          Image.file(File('assets/art/bg-home.png'), fit: BoxFit.cover),
          page,
        ])),
      ),
    ));
    // The wallpaper is decoded for real; the first render of a test waits longer for it (see warm-up below).
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: save ? 300 : 2500)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    if (after != null) await after();
    final overflow = tester.takeException();
    if (save) await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await (await boundary.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$device-$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    if (overflow != null) {
      // Reported, not fatal: the picture of the broken layout is the point.
      // ignore: avoid_print
      print('LAYOUT $device-$name: ${overflow.toString().split('\n').first}');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  Widget tab(int i) {
    Shell.tab.value = i;
    return const Shell();
  }

  for (final device in devices.keys) {
    testWidgets('$device: main screens', (t) async {
      seed();
      await shot(t, device, 'warm-up', tab(6), save: false); // decodes the wallpaper once; later renders have it at once
      await shot(t, device, 'home', tab(0));
      await shot(t, device, 'live', tab(1), after: device != 'tv' ? null : () async {
        // Remote: down into the category list, so the focus ring is in the picture.
        for (var i = 0; i < 2; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await t.pump(const Duration(milliseconds: 300));
        }
      });
      await shot(t, device, 'movies', tab(2));
      await shot(t, device, 'series', tab(3));
      await shot(t, device, 'settings', tab(6));
      final lib = Library.shared;
      await shot(t, device, 'movie-detail', MovieDetailView(movie: lib.catalog.movies.first));
      await shot(t, device, 'series-detail', SeriesDetailView(series: lib.catalog.series.first));
      await shot(t, device, 'match-channels', MatchChannelPicker(match: worstMatches()[1]));
      // The TV welcome also starts the phone-link server (a real socket), so it is left out here.
      if (device != 'tv') await shot(t, device, 'welcome', const WelcomeView());
    }, skip: _out == null);

    testWidgets('$device: loading, empty and error states', (t) async {
      seed(empty: true, loading: true);
      await shot(t, device, 'warm-up', tab(6), save: false);
      await shot(t, device, 'home-loading', tab(0));
      await shot(t, device, 'live-loading', tab(1));
      await shot(t, device, 'movies-loading', tab(2));
      seed(empty: true, error: 'ما قدرت أحمّل القوائم. تأكد من الإنترنت والرابط.');
      await shot(t, device, 'live-error', tab(1));
      seed();
      await shot(t, device, 'favorites-empty', tab(4));
      await shot(t, device, 'search-empty', tab(5));
    }, skip: _out == null);
  }

  testWidgets('phone: cast sheet with no TV found', (t) async {
    seed();
    await shot(t, 'phone', 'warm-up', tab(6), save: false);
    await shot(t, 'phone', 'cast-sheet', Builder(builder: (context) => Center(child: FilledButton(
        onPressed: () => showCastSheet(context, url: 'http://x/1.ts', title: longChannel, live: true), child: const Text('cast')))), after: () async {
      await t.tap(find.text('cast'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    });
  }, skip: _out == null);
}
