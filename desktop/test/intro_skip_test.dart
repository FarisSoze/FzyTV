import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/player/intro_skip.dart';
import 'package:fzytv/services/intro_marks.dart';
import 'package:fzytv/services/store.dart';

/// Plays [from]..[to] seconds in 0.25 s steps on a clock that runs with the playhead.
class _Sim {
  _Sim(this.s);
  final IntroSkip s;
  double t = 0, wall = 0;
  void play(double seconds) {
    for (var i = 0; i < seconds * 4; i++) {
      t += 0.25;
      wall += 0.25;
      s.tick(t, wall, playing: true);
    }
  }

  void seek(double by) {
    t += by;
    wall += 0.25;
    s.tick(t, wall, playing: true);
  }
}

void main() {
  test('chapter titles', () {
    for (final t in ['Intro', 'Opening', 'OP', 'المقدمة', 'شارة البداية', 'Title Sequence']) {
      expect(IntroSkip.looksLikeIntro(t), isTrue, reason: t);
    }
    for (final t in ['Chapter 1', 'Recap', 'Ending', 'Top', 'Episode']) {
      expect(IntroSkip.looksLikeIntro(t), isFalse, reason: t);
    }
    final m = IntroSkip.introFromChapters([(0, 'Recap'), (300, 'Chapter 2'), (40, 'Intro')])!;
    expect((m.start, m.end), (40, 300));
    expect(IntroSkip.introFromChapters([(0, 'Intro')]), isNull); // no end
  });

  test('saved mark shows the button inside the intro and 3 s after it', () {
    final s = IntroSkip(seriesId: 'a', fromStart: true, marks: {'a': const IntroMark(10, 70)});
    expect(s.tick(5, 5, playing: true), isFalse);
    expect(s.tick(10, 10, playing: true), isTrue);
    expect(s.visible, isTrue);
    s.tick(72.5, 72.5, playing: true);
    expect(s.visible, isTrue);
    s.tick(73.5, 73.5, playing: true);
    expect(s.visible, isFalse);
  });

  test('skip jumps to the end and hides', () {
    final s = IntroSkip(seriesId: 'a', fromStart: true, marks: {'a': const IntroMark(0, 60)});
    s.tick(20, 20, playing: true);
    expect(s.skip(20), 60);
    expect(s.visible, isFalse);
    s.tick(21, 21, playing: true);
    expect(s.visible, isFalse);
  });

  test('learns one forward skip of 30-180 s in the first 5 minutes', () {
    final marks = <String, IntroMark>{};
    var saved = 0;
    final s = IntroSkip(seriesId: 'a', fromStart: true, marks: marks)..onLearned = () => saved++;
    final sim = _Sim(s);
    sim.play(20);
    for (var i = 0; i < 9; i++) {
      sim.seek(10); // nine presses of the 10 s key
    }
    sim.play(5);
    expect(saved, 1);
    expect(marks['a']!.start, closeTo(20, 0.5));
    expect(marks['a']!.end, closeTo(110.25 + 0.0, 2.5));
    expect(s.visible, isFalse); // already skipped this time
    // the next episode gets the button
    final next = IntroSkip(seriesId: 'a', fromStart: true, marks: marks);
    next.tick(30, 30, playing: true);
    expect(next.visible, isTrue);
  });

  test('phone double-tap seeks (5 s steps, taps 0.5 s apart) count as one skip', () {
    final marks = <String, IntroMark>{};
    final sim = _Sim(IntroSkip(seriesId: 'a', fromStart: true, marks: marks));
    sim.play(20);
    for (var i = 0; i < 8; i++) {
      sim.seek(5);
      sim.play(0.5);
    }
    sim.play(5);
    expect(marks['a']!.start, closeTo(20, 0.5));
    expect(marks['a']!.end - marks['a']!.start, closeTo(44, 3));
  });

  test('ignores short, long, late and resumed skips', () {
    for (final (fromStart, playFirst, by) in [(true, 10.0, 15.0), (true, 10.0, 400.0), (true, 320.0, 60.0), (false, 10.0, 60.0)]) {
      final marks = <String, IntroMark>{};
      final sim = _Sim(IntroSkip(seriesId: 'a', fromStart: fromStart, marks: marks));
      sim.play(playFirst);
      sim.seek(by);
      sim.play(5);
      expect(marks, isEmpty, reason: '$fromStart $playFirst $by');
    }
  });

  test('pausing is not a seek', () {
    final marks = <String, IntroMark>{};
    final s = IntroSkip(seriesId: 'a', fromStart: true, marks: marks);
    s.tick(10, 10, playing: true);
    s.tick(10, 100, playing: false);
    s.tick(10.25, 100.25, playing: true);
    s.tick(11, 110, playing: true);
    expect(marks, isEmpty);
  });

  test('chapters win over a saved mark', () {
    final s = IntroSkip(seriesId: 'a', fromStart: true, marks: {'a': const IntroMark(0, 30)});
    s.setChapters([(0, 'Prologue'), (100, 'Opening'), (190, 'Part A')]);
    expect((s.mark!.start, s.mark!.end), (100, 190));
  });

  test('introMarks round trip in settings, bad entries dropped', () {
    final st = Settings.fromJson({
      'introMarks': {
        's1': {'start': 5, 'end': 65.5},
        's2': {'start': 50, 'end': 10},
        's3': 'x',
      }
    });
    expect(st.introMarks.keys, ['s1']);
    final back = Settings.fromJson(st.toJson());
    expect(back.introMarks['s1']!.end, 65.5);
    expect(Settings.fromJson({}).introMarks, isEmpty);
  });
}
