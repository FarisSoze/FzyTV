// Screenshots of the connection pill on the greeting line and the hidden card (fake states, no account). Opt in:
//   FZYTV_SCREENSHOTS=<output dir> flutter test test/conn_status_screenshots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/conn_status.dart';
import 'package:fzytv/core/ui.dart';
import 'package:fzytv/screens/egg.dart';
import 'package:fzytv/screens/home.dart';

import 'support/fonts.dart';

final _out = Platform.environment['FZYTV_SCREENSHOTS'];

void main() {
  setUpAll(() async {
    if (_out != null) await loadAppFonts();
  });

  Future<void> shot(WidgetTester tester, String name, Size size, Widget body) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Thmanyah'),
      home: Directionality(textDirection: TextDirection.rtl, child: RepaintBoundary(key: key, child: Scaffold(body: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Colors.black),
        Image.file(File('assets/art/bg-home.png'), fit: BoxFit.cover),
        body,
      ])))),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await (await boundary.toImage()).toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Widget line(ConnStatus s) => Padding(
        padding: const EdgeInsets.fromLTRB(48, 18, 48, 18),
        child: Row(children: [
          const Icon(Icons.nightlight_round, size: 34, color: AppColors.accent),
          const SizedBox(width: 14),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('مــسـاء الـخــــيـر', style: th(34, w: 500)),
            Row(children: [
              Text('كل ما تحب، في مكان واحد', style: th(16, color: AppColors.text2)),
              Text('  ·  ', style: th(16, color: AppColors.text3)),
              Text('اشتراكك: باقي 23 يوم · 19 نوفمبر', style: th(16, color: Colors.greenAccent.withValues(alpha: 0.9))),
            ]),
          ]),
          const Spacer(),
          ConnPill(status: s),
        ]),
      );

  testWidgets('greeting line states', (t) async {
    await shot(t, 'conn-status.png', const Size(1440, 330), Column(children: [
      line(ConnStatus.make(xtream: true, active: 0, max: 1)!),
      line(ConnStatus.make(xtream: true, active: 1, max: 1)!),
      line(ConnStatus.make(xtream: true, httpError: 403)!),
    ]));
  }, skip: _out == null);

  testWidgets('hidden card', (t) async {
    await shot(t, 'egg.png', const Size(1440, 860), const EggCard());
  }, skip: _out == null);
}
