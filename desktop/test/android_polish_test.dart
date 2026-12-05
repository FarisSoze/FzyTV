import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/core/platform.dart';
import 'package:fzytv/core/ui.dart';
import 'package:fzytv/player/player_screen.dart';
import 'package:fzytv/screens/home.dart';
import 'package:fzytv/screens/live.dart';
import 'package:fzytv/screens/root.dart';
import 'package:fzytv/screens/vod.dart';
import 'package:fzytv/services/library.dart';

/// The Android polish pass (1.5.0). Every change is gated on [isAndroid]: each group checks the Android
/// behaviour and that the Samsung TV / Windows builds still get what they had.
void main() {
  void android({bool tv = false}) {
    debugAndroid = true;
    debugTv = tv ? true : null;
    addTearDown(() {
      debugAndroid = null;
      debugTv = null;
    });
  }

  /// A Samsung TV: a TV, but not Android.
  void samsung() {
    debugAndroid = false;
    debugTv = true;
    addTearDown(() {
      debugAndroid = null;
      debugTv = null;
    });
  }

  Future<void> pump(WidgetTester tester, Widget child, {Size size = const Size(1155, 520)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
    ));
    await tester.pump();
  }

  group('type scale', () {
    test('Android snaps every size to eight steps, 13 at the smallest', () {
      android();
      const used = <double>[12, 13, 13.5, 14, 15, 15.5, 16, 17, 18, 19, 20, 21, 22, 24, 26, 28, 30, 32, 34, 40, 44, 46];
      final steps = used.map((s) => th(s).fontSize!).toSet();
      expect(steps, {13, 14, 16, 18, 22, 26, 32, 40});
      expect(th(12).fontSize, 13);
      expect(th(17).fontSize, 18);
      expect(th(34).fontSize, 32);
    });

    test('Samsung TV and Windows keep the sizes as written', () {
      samsung();
      for (final s in <double>[12, 13.5, 17, 34, 46]) {
        expect(th(s).fontSize, s);
      }
    });
  });

  group('counts in Arabic', () {
    test('Android: thousands separator and the right plural', () {
      android();
      expect(fmtCount(12843), '12,843');
      expect(fmtCount(999), '999');
      expect(fmtCount(1000000), '1,000,000');
      expect(countChannels(1), 'قناة واحدة');
      expect(countChannels(2), 'قناتين');
      expect(countChannels(3), '3 قنوات');
      expect(countChannels(10), '10 قنوات');
      expect(countChannels(11), '11 قناة');
      expect(countChannels(12843), '12,843 قناة');
      expect(countChannels(103), '103 قنوات');
      expect(countDays(4), '4 أيام');
      expect(SubscriptionStatus.make(DateTime.now().add(const Duration(days: 3, hours: 2)), isM3u: false, known: true).text, startsWith('باقي 4 أيام'));
    });

    test('other platforms keep the plain form', () {
      samsung();
      expect(fmtCount(12843), '12843');
      expect(countChannels(4), '4 قناة');
      expect(SubscriptionStatus.make(DateTime.now().add(const Duration(days: 3, hours: 2)), isM3u: false, known: true).text, startsWith('باقي 4 يوم'));
    });
  });

  group('built-in categories', () {
    testWidgets('Android draws an icon, no emoji in the name', (tester) async {
      android();
      expect(favCategory.name, 'المفضلة');
      expect(recentCategory.name, 'شاهدتها مؤخراً');
      await pump(tester, SizedBox(width: 330, child: CategoryColumn(items: [favCategory, recentCategory, const Category('1', 'رياضة')], selected: '1', onSelect: (_) {})));
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
      expect(find.textContaining('⭐'), findsNothing);
    });

    testWidgets('Android TV: the ring on the selected (white) row is the accent colour, so it can be seen', (tester) async {
      android(tv: true);
      await pump(tester, SizedBox(width: 330, child: CategoryColumn(items: const [Category('1', 'رياضة'), Category('2', 'أخبار')], selected: '1', onSelect: (_) {})));
      final taps = tester.widgetList<Tap>(find.byType(Tap)).toList();
      expect(taps[0].ringColor, AppColors.accent);
      expect(taps[1].ringColor, isNull);
    });

    testWidgets('Samsung TV keeps the emoji names and the white ring', (tester) async {
      samsung();
      expect(favCategory.name, '⭐ المفضلة');
      await pump(tester, SizedBox(width: 330, child: CategoryColumn(items: [favCategory, const Category('1', 'رياضة')], selected: '1', onSelect: (_) {})));
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(tester.widgetList<Tap>(find.byType(Tap)).every((t) => t.ringColor == null), isTrue);
    });
  });

  group('touch', () {
    testWidgets('Android phone: a glass button is at least 48 high and shrinks while pressed', (tester) async {
      android();
      await pump(tester, Center(child: GlassButton(label: 'تشغيل', size: 15, blur: 0, onTap: () {})));
      expect(tester.getSize(find.byType(Tap)).height, greaterThanOrEqualTo(48));

      double scale() => tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
      expect(scale(), 1);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(Tap)));
      await tester.pump();
      expect(scale(), 0.97);
      await gesture.up();
      await tester.pump();
      expect(scale(), 1);
    });

    testWidgets('Android: a button that cannot be pressed is dimmed', (tester) async {
      android();
      await pump(tester, const Center(child: GlassButton(label: 'مسح', size: 15, blur: 0, onTap: null)));
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.4);
    });

    testWidgets('Android: no press animation when the system turns animations off', (tester) async {
      android();
      await pump(tester, MediaQuery(data: const MediaQueryData(disableAnimations: true), child: Center(child: GlassButton(label: 'تشغيل', blur: 0, onTap: () {}))));
      final gesture = await tester.startGesture(tester.getCenter(find.byType(Tap)));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      await gesture.up();
    });

    testWidgets('Samsung TV: the glass button keeps its size and does not react to a pointer', (tester) async {
      samsung();
      await pump(tester, Center(child: GlassButton(label: 'تشغيل', size: 15, blur: 0, onTap: () {})));
      expect(tester.getSize(find.byType(Tap)).height, lessThan(48));
      expect(find.byType(Opacity), findsNothing);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(Tap)));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      await gesture.up();
    });

    test('round icon buttons are larger on a phone only', () {
      android();
      expect(iconButtonSize, 52);
      debugTv = true;
      expect(iconButtonSize, 44);
      debugAndroid = false;
      expect(iconButtonSize, 44);
    });
  });

  group('states', () {
    tearDown(() => Library.shared.debugSet(Catalog()));

    testWidgets('Android: loading shows placeholders, not an "empty" message', (tester) async {
      android();
      Library.shared.debugSet(Catalog(), loading: true);
      await pump(tester, libraryState(icon: Icons.live_tv_rounded, loadingText: 'جاري تحميل القنوات…', emptyText: 'ما فيه قنوات هنا', skeleton: Skeleton.rows()));
      expect(find.byType(SkeletonBox), findsWidgets);
      expect(find.text('ما فيه قنوات هنا'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink()); // stops the pulse
    });

    testWidgets('Android: a failed load says so and offers to try again', (tester) async {
      android();
      Library.shared.debugSet(Catalog(), error: 'ما قدرت أحمّل القوائم. تأكد من الإنترنت والرابط.');
      await pump(tester, libraryState(icon: Icons.live_tv_rounded, loadingText: 'جاري تحميل القنوات…', emptyText: 'ما فيه قنوات هنا'));
      expect(find.text('ما قدرت أحمّل القوائم. تأكد من الإنترنت والرابط.'), findsOneWidget);
      expect(find.text('حاول مرة ثانية'), findsOneWidget);
      expect(find.text('ما فيه قنوات هنا'), findsNothing);
    });

    testWidgets('Android: an empty state can carry a title and one action', (tester) async {
      android();
      var pressed = 0;
      await pump(tester, EmptyState(icon: Icons.star_border_rounded, title: 'مفضلتك فاضية', text: 'اضغط مطوّلاً على أي قناة', actionLabel: 'تصفّح القنوات', onAction: () => pressed++));
      expect(find.text('مفضلتك فاضية'), findsOneWidget);
      await tester.tap(find.text('تصفّح القنوات'));
      expect(pressed, 1);
    });

    testWidgets('Samsung TV: the same calls show the old plain state', (tester) async {
      samsung();
      Library.shared.debugSet(Catalog(), error: 'خطأ');
      await pump(tester, libraryState(icon: Icons.live_tv_rounded, loadingText: 'جاري تحميل القنوات…', emptyText: 'ما فيه قنوات هنا', skeleton: Skeleton.rows()));
      expect(find.text('ما فيه قنوات هنا'), findsOneWidget);
      expect(find.text('حاول مرة ثانية'), findsNothing);
      expect(find.byType(SkeletonBox), findsNothing);
      await pump(tester, EmptyState(icon: Icons.star_border_rounded, title: 'عنوان', text: 'نص', actionLabel: 'زر', onAction: () {}));
      expect(find.text('عنوان'), findsNothing);
      expect(find.text('زر'), findsNothing);
    });

    testWidgets('phone: the status mark explains the error and offers a retry when tapped', (tester) async {
      android();
      Library.shared.debugSet(Catalog(), error: 'ما قدرت أحمّل القوائم.');
      await pump(tester, const Center(child: StatusBadge(compact: true)));
      expect(tester.getSize(find.byType(Tap)).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(find.byIcon(Icons.warning_amber_rounded));
      await tester.pump();
      expect(find.text('ما قدرت أحمّل القوائم.'), findsOneWidget);
      expect(find.text('حاول مرة ثانية'), findsOneWidget);
    });
  });

  group('long names (Android)', () {
    const long = 'قناة الجزيرة الإخبارية - البث المباشر على مدار الساعة بجودة عالية FHD 1080p';

    testWidgets('the channel banner shortens a long name instead of overflowing', (tester) async {
      android();
      await pump(tester, const Center(child: ZapBanner(channel: Channel(id: 'c', name: long, categoryId: '1', url: 'http://x', number: 12843))), size: const Size(700, 400));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(ZapBanner)).width, lessThanOrEqualTo(700));
    });

    testWidgets('a poster without a picture shows a film mark, not the name twice', (tester) async {
      android();
      await pump(tester, const Center(child: PosterCard(title: long, poster: null, badge: '8.2')));
      expect(find.text(long), findsOneWidget);
      expect(find.byIcon(Icons.movie_creation_outlined), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget, reason: 'the rating star is drawn, not a font glyph');
      expect(ratingBadge('8.2'), '8.2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long category on a glass button shortens', (tester) async {
      android();
      await pump(tester, Center(child: SizedBox(width: 220, child: GlassButton(label: long, blur: 0, onTap: () {}))));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Android: the wallpaper covers a screen wider than 16:9 (no black bands at the sides)', (tester) async {
    android();
    await pump(tester, const AppBackground(), size: const Size(1155, 520));
    expect(tester.getSize(find.byType(Image)), const Size(1155, 520));
  });

  testWidgets('Samsung TV: the wallpaper is laid out as before', (tester) async {
    samsung();
    await pump(tester, const AppBackground(), size: const Size(1155, 520));
    expect(tester.getSize(find.byType(Image)).width, lessThan(1155));
  });

  test('Samsung TV: the rating keeps its text star', () {
    samsung();
    expect(ratingBadge('8.2'), '★ 8.2');
  });
}
