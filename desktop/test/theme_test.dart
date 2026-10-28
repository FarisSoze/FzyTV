// Colour themes: saved setting, backup field, live switch.
// Screenshots of the wallpaper and accent widgets per theme are opt in:
//   FZYTV_SCREENSHOTS=<output dir> flutter test test/theme_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/theme.dart';
import 'package:fzytv/core/ui.dart';
import 'package:fzytv/screens/follow_widgets.dart';
import 'package:fzytv/screens/root.dart';
import 'package:fzytv/services/store.dart';

import 'support/fonts.dart';

final _out = Platform.environment['FZYTV_SCREENSHOTS'];

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) => ColoredBox(color: AppColors.accent, child: const SizedBox(width: 10, height: 10));
}

void main() {
  tearDown(() => AppTheme.apply('orange'));

  test('missing or unknown theme is orange; known ids round-trip', () {
    expect(Settings.fromJson({}).theme, 'orange');
    expect(Settings.fromJson(null).theme, 'orange');
    expect(Settings.fromJson({'theme': 'pink'}).theme, 'orange');
    expect(Settings.fromJson({'theme': 7}).theme, 'orange');
    for (final id in ['orange', 'navy', 'emerald', 'purple']) {
      final s = Settings()..theme = id;
      expect(Settings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>).theme, id);
    }
    expect(AppTheme.all.map((t) => t.name), ['برتقالي', 'أزرق غامق', 'أخضر زمردي', 'بنفسجي']);
  });

  test('backup carries settings.theme and restoring applies it', () async {
    final dir = await Directory.systemTemp.createTemp('fzytv-theme-test-');
    final store = AppStore.shared;
    store.dataDir = dir;
    try {
      store.settings = Settings()..theme = 'emerald';
      final backup = jsonDecode(store.exportJson()) as Map<String, dynamic>;
      expect((backup['settings'] as Map)['theme'], 'emerald');
      store.settings = Settings();
      AppTheme.apply('orange');
      expect(store.importJson(jsonEncode(backup)), isTrue);
      expect(store.settings.theme, 'emerald');
      expect(AppColors.accent, AppTheme.emerald.accent);
      expect(backup['theme'], 'emerald');
      // Apple TV backup: top-level wins over settings.theme.
      expect(store.importJson(jsonEncode({...backup, 'theme': 'navy'})), isTrue);
      expect(store.settings.theme, 'navy');
      // Older backup with no theme anywhere: orange.
      final old = {...backup}..remove('theme');
      old['settings'] = {...(backup['settings'] as Map)}..remove('theme');
      expect(store.importJson(jsonEncode(old)), isTrue);
      expect(store.settings.theme, 'orange');
      expect(AppColors.accent, AppTheme.orange.accent);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('switching theme repaints const widgets without restart', (tester) async {
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.rtl, child: Center(child: _Dot())));
    Color dot() => tester.widget<ColoredBox>(find.byType(ColoredBox)).color;
    expect(dot(), AppTheme.orange.accent);
    AppTheme.apply('purple');
    await tester.pump();
    expect(dot(), AppTheme.purple.accent);
    AppTheme.apply('nonsense');
    await tester.pump();
    expect(dot(), AppTheme.orange.accent);
  });

  testWidgets('theme screenshots', (tester) async {
    await loadAppFonts();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Thmanyah'),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: RepaintBoundary(
          key: key,
          child: Scaffold(
            body: AppBackground(
              child: Builder(builder: (context) => Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('مبـاشر', style: th(40, w: 500, color: AppColors.accent)),
                  const SizedBox(height: 16),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const CheckBadge(on: true, size: 30),
                    const SizedBox(width: 16),
                    GlassButton(icon: Icons.play_arrow_rounded, label: 'تشغيل', tint: AppColors.accent, onTap: () {}),
                    const SizedBox(width: 16),
                    Icon(Icons.person_add_alt_1_rounded, size: 40, color: AppColors.purple),
                  ]),
                  const SizedBox(height: 16),
                  SizedBox(width: 400, child: LinearProgressIndicator(value: 0.6, minHeight: 5, color: AppColors.accent, backgroundColor: Colors.white24)),
                ]),
              )),
            ),
          ),
        ),
      ),
    ));
    for (final t in AppTheme.all) {
      AppTheme.apply(t.id);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1500)));
      await tester.pumpAndSettle();
      if (_out == null) continue;
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await boundary.toImage()).toByteData(format: ui.ImageByteFormat.png);
        File('$_out/theme-${t.id}.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  }, skip: _out == null);
}
