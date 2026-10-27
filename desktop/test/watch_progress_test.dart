import 'package:flutter_test/flutter_test.dart';
import 'package:fzytv/core/models.dart';
import 'package:fzytv/services/watch_progress.dart';

Episode ep(String id, int season, int number) => Episode(id: id, title: 'Ep $id', season: season, number: number, url: 'http://x/$id.mp4');

void main() {
  group('finished rule', () {
    test('over 92% is finished', () {
      expect(isFinished(5530, 6000), isTrue); // 92.2%
      expect(isFinished(5400, 6000), isFalse); // 90%, 10 min left
    });
    test('under 3 minutes left is finished', () {
      expect(isFinished(2400 - 179, 2400), isTrue);
      expect(isFinished(2400 - 200, 2400), isFalse);
    });
    test('unknown length or not started is never finished', () {
      expect(isFinished(100, 0), isFalse);
      expect(isFinished(0, 3000), isFalse);
    });
    test('fraction is real and clamped', () {
      expect(progressFraction(1500, 6000), 0.25);
      expect(progressFraction(7000, 6000), 1.0);
      expect(progressFraction(10, 0), 0);
    });
  });

  group('next episode', () {
    final all = [ep('b', 1, 2), ep('a', 1, 1), ep('c', 2, 1)];
    test('next in the same season', () => expect(nextEpisode(all, all[1])?.id, 'b'));
    test('last of a season goes to the next season', () => expect(nextEpisode(all, all[0])?.id, 'c'));
    test('last of the series has no next', () => expect(nextEpisode(all, all[2]), isNull));
  });

  group('rows', () {
    late WatchProgress wp;
    var clock = 1000;
    setUp(() {
      wp = WatchProgress()..now = () => clock;
      clock = 1000;
    });
    const movieA = Movie(id: 'm1', name: 'A', categoryId: 'c', url: 'u1');
    const movieB = Movie(id: 'm2', name: 'B', categoryId: 'c', url: 'u2');
    const show = Series(id: 's1', name: 'Show', categoryId: 'c');

    test('started movie appears with real progress; finished one leaves', () {
      wp.recordMovie('acc', movieA, 1200, 6000);
      final row = wp.row('acc', 'movie');
      expect(row.single.id, 'm1');
      expect(row.single.fraction, 0.2);
      wp.recordMovie('acc', movieA, 5900, 6000);
      expect(wp.row('acc', 'movie'), isEmpty);
    });

    test('under 30 seconds is not added', () {
      wp.recordMovie('acc', movieA, 20, 6000);
      expect(wp.row('acc', 'movie'), isEmpty);
    });

    test('most recent first', () {
      wp.recordMovie('acc', movieA, 600, 6000);
      clock = 2000;
      wp.recordMovie('acc', movieB, 600, 6000);
      expect(wp.row('acc', 'movie').map((e) => e.id), ['m2', 'm1']);
      clock = 3000;
      wp.recordMovie('acc', movieA, 700, 6000);
      expect(wp.row('acc', 'movie').map((e) => e.id), ['m1', 'm2']);
    });

    test('rows are per account', () {
      wp.recordMovie('acc', movieA, 600, 6000);
      expect(wp.row('other', 'movie'), isEmpty);
    });

    test('series shows the unfinished episode, then advances when it is finished', () {
      final all = [ep('e1', 1, 1), ep('e2', 1, 2), ep('e3', 2, 1)];
      wp.recordEpisode('acc', show, all[0], all, 600, 2400);
      var e = wp.row('acc', 'series').single;
      expect(e.episode?.id, 'e1');
      expect(e.fraction, 0.25);
      wp.recordEpisode('acc', show, all[0], all, 2300, 2400);
      e = wp.row('acc', 'series').single;
      expect(e.episode?.id, 'e2');
      expect(e.position, 0);
      wp.recordEpisode('acc', show, all[1], all, 2390, 2400);
      expect(wp.row('acc', 'series').single.episode?.id, 'e3');
      wp.recordEpisode('acc', show, all[2], all, 2390, 2400);
      expect(wp.row('acc', 'series'), isEmpty);
    });

    test('advancing to a half-watched next episode keeps its progress', () {
      final all = [ep('e1', 1, 1), ep('e2', 1, 2)];
      wp.recordEpisode('acc', show, all[1], all, 1200, 2400);
      wp.recordEpisode('acc', show, all[0], all, 2390, 2400);
      final e = wp.row('acc', 'series').single;
      expect(e.episode?.id, 'e2');
      expect(e.fraction, 0.5);
    });

    test('remove takes a card out of the row', () {
      wp.recordMovie('acc', movieA, 600, 6000);
      wp.remove('acc', 'movie', 'm1');
      expect(wp.row('acc', 'movie'), isEmpty);
      expect(wp.fraction('acc', 'movie-m1'), 0.1); // the point itself stays
    });

    test('survives a save/load round trip', () {
      final all = [ep('e1', 1, 1), ep('e2', 1, 2)];
      wp.recordEpisode('acc', show, all[0], all, 600, 2400);
      wp.recordMovie('acc', movieA, 600, 6000);
      final copy = WatchProgress()..applyJson(wp.toJson());
      expect(copy.row('acc', 'series').single.episode?.title, 'Ep e1');
      expect(copy.row('acc', 'movie').single.url, 'u1');
    });
  });
}
