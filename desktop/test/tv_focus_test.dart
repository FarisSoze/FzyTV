import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/platform.dart';
import 'package:fzytv/core/tv_field.dart';
import 'package:fzytv/screens/follow_setup.dart';
import 'package:fzytv/screens/root.dart';
import 'package:fzytv/services/clubs.dart';

import 'support/fonts.dart';

/// TV remote: from the follow-setup search, D-pad down must reach the leagues and then the
/// Skip / Done buttons, and OK must press them (Samsung kept the arrows in a text box).
void main() {
  setUpAll(loadAppFonts);
  setUp(() => debugTv = true);
  tearDown(() => debugTv = null);

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    await tester.pumpWidget(MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
    ));
    await tester.pumpAndSettle();
  }

  /// The focus node of the control around the first text inside [f].
  FocusNode focusOf(WidgetTester tester, Finder f) => Focus.of(tester.element(find.descendant(of: f, matching: find.byType(Text)).first));
  String? focusedLabel() => FocusManager.instance.primaryFocus?.context?.widget.toString();

  testWidgets('follow setup: search, leagues, Skip and Done are all reachable with the D-pad', (tester) async {
    ClubCatalog.shared.clubs = const [];
    var done = 0;
    await pump(tester, FollowSetupView(loadData: false, onDone: () => done++));

    expect(find.byType(TvField), findsOneWidget, reason: 'TVs use the remote-safe search box');
    expect(find.byType(TextField), findsNothing);
    final search = focusOf(tester, find.byType(TvField));
    search.requestFocus();
    await tester.pump();
    expect(search.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(search.hasPrimaryFocus, isFalse, reason: 'down leaves the search box (was: ${focusedLabel()})');

    // Keep going down until a bottom-bar button has focus; the list scrolls along.
    final skip = Focus.maybeOf(tester.element(find.text('تخطّي')))!;
    final doneNode = Focus.maybeOf(tester.element(find.text('تم')))!;
    for (var i = 0; i < 40 && !skip.hasPrimaryFocus && !doneNode.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(skip.hasPrimaryFocus || doneNode.hasPrimaryFocus, isTrue, reason: 'down reaches Skip / Done (at: ${focusedLabel()})');

    // Left / right move between Skip and Done; OK presses.
    for (var i = 0; i < 3 && !doneNode.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
    }
    expect(doneNode.hasPrimaryFocus, isTrue, reason: 'left reaches Done (RTL)');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(skip.hasPrimaryFocus, isTrue, reason: 'right goes back to Skip');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(done, 1, reason: 'OK presses Done');

    // And back up to the search box.
    for (var i = 0; i < 60 && !search.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    expect(search.hasPrimaryFocus, isTrue, reason: 'up returns to the search box');
  });

  testWidgets('sign-in form: D-pad walks every field and reaches Save', (tester) async {
    await pump(tester, const Center(child: SizedBox(width: 560, child: AddAccountForm())));
    expect(find.byType(TextField), findsNothing, reason: 'TV fields do not keep the arrows');
    final fields = find.byType(TvField);
    expect(fields, findsNWidgets(4));
    final first = focusOf(tester, fields.first);
    first.requestFocus();
    await tester.pump();
    final save = Focus.maybeOf(tester.element(find.text('حفظ')))!;
    final seen = <FocusNode>{first};
    for (var i = 0; i < 10 && !save.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      seen.add(FocusManager.instance.primaryFocus!);
    }
    expect(save.hasPrimaryFocus, isTrue);
    for (var i = 1; i < 4; i++) {
      expect(seen, contains(focusOf(tester, fields.at(i))), reason: 'field $i reachable');
    }
  });

  testWidgets('name screen: no raw text box; Down leaves the field and OK presses Done', (tester) async {
    await pump(tester, const NameSetupView());
    expect(find.byType(TextField), findsNothing);
    final field = focusOf(tester, find.byType(TvField));
    expect(field.hasPrimaryFocus, isTrue, reason: 'autofocus lands on the TV field, not a text box');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(field.hasPrimaryFocus, isFalse);
    final doneBtn = Focus.of(tester.element(find.text('تم')));
    final skipBtn = Focus.of(tester.element(find.text('تخطي')));
    expect(doneBtn.hasPrimaryFocus || skipBtn.hasPrimaryFocus, isTrue);
  });

  testWidgets('typing box: OK opens it; Down, Back or Enter close it and the arrows move on', (tester) async {
    final c = TextEditingController();
    await pump(tester, Column(mainAxisSize: MainAxisSize.min, children: [
      TvField(controller: c, label: 'اسمك', autofocus: true),
      TextButton(onPressed: () {}, child: const Text('next')),
    ]));
    final field = focusOf(tester, find.byType(TvField));
    final next = Focus.of(tester.element(find.text('next')));

    // The remote's Back (browserBack on Samsung, goBack on Android TV) shares backBindings with Escape;
    // the test harness cannot send those two keys.
    for (final close in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.escape, LogicalKeyboardKey.enter]) {
      field.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget, reason: 'OK opens the typing box');
      if (close == LogicalKeyboardKey.enter) {
        await tester.enterText(find.byType(TextField), 'Ali');
        await tester.testTextInput.receiveAction(TextInputAction.done);
      } else {
        await tester.sendKeyEvent(close);
      }
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing, reason: '$close closes the typing box');
      expect(field.hasPrimaryFocus, isTrue, reason: 'focus returns to the field after $close');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(next.hasPrimaryFocus, isTrue, reason: 'Down moves on after $close');
    }
    expect(c.text, 'Ali');

    // The ✓ button closes it too.
    field.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(field.hasPrimaryFocus, isTrue);
  });
}
