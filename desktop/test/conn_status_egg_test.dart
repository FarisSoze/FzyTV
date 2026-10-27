import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/conn_status.dart';
import 'package:fzytv/core/tap_burst.dart';
import 'package:fzytv/screens/egg.dart';

void main() {
  group('ConnStatus', () {
    test('free slot is normal', () {
      final s = ConnStatus.make(xtream: true, active: 0, max: 1)!;
      expect(s.text, '0 اتصال من 1');
      expect(s.tone, ConnTone.normal);
      expect(s.hint, isNull);
      expect(s.color, Colors.white);
    });
    test('full and not playing here is busy elsewhere', () {
      final s = ConnStatus.make(xtream: true, active: 1, max: 1)!;
      expect(s.text, '1 اتصال من 1');
      expect(s.tone, ConnTone.busy);
      expect(s.hint, 'مشغول في جهاز ثاني');
    });
    test('our own stream does not count as another device', () {
      final s = ConnStatus.make(xtream: true, active: 1, max: 1, playing: true)!;
      expect(s.tone, ConnTone.normal);
      expect(ConnStatus.make(xtream: true, active: 2, max: 1, playing: true)!.tone, ConnTone.busy);
    });
    test('401/403 is refused in red', () {
      final s = ConnStatus.make(xtream: true, httpError: 403)!;
      expect(s.text, 'الاشتراك مرفوض (403)');
      expect(s.tone, ConnTone.denied);
      expect(s.color, Colors.redAccent);
      expect(ConnStatus.make(xtream: true, httpError: 401, active: 0, max: 1)!.text, 'الاشتراك مرفوض (401)');
    });
    test('hidden for M3U, missing fields, other errors', () {
      expect(ConnStatus.make(xtream: false, active: 0, max: 1), isNull);
      expect(ConnStatus.make(xtream: true, active: null, max: 1), isNull);
      expect(ConnStatus.make(xtream: true, active: 0, max: null), isNull);
      expect(ConnStatus.make(xtream: true, httpError: 500), isNull);
      expect(ConnStatus.make(xtream: true, httpError: 500, active: 0, max: 2)!.tone, ConnTone.normal);
    });
  });

  group('TapBurst', () {
    final t0 = DateTime(2026, 1, 1);
    test('7 taps within 3 s fire once', () {
      final b = TapBurst();
      for (var i = 0; i < 6; i++) {
        expect(b.tap(t0.add(Duration(milliseconds: 300 * i))), isFalse);
      }
      expect(b.tap(t0.add(const Duration(milliseconds: 1900))), isTrue);
      expect(b.tap(t0.add(const Duration(milliseconds: 2000))), isFalse); // starts over
    });
    test('slow taps never fire', () {
      final b = TapBurst();
      for (var i = 0; i < 20; i++) {
        expect(b.tap(t0.add(Duration(milliseconds: 600 * i))), isFalse);
      }
    });
  });

  testWidgets('7 clicks on the logo open the card; Esc closes it', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: EggTrigger(child: Text('FzyTV'))))));
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('FzyTV'));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(EggCard), findsNothing);
    await tester.tap(find.text('FzyTV'));
    await tester.pumpAndSettle();
    expect(find.byType(EggCard), findsOneWidget);
    expect(find.text('العظيم ابو منور'), findsOneWidget);
    expect(eggLines().join(' '), eggText);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EggCard), findsNothing);
  });
}
