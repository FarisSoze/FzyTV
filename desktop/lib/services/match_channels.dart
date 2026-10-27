import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import 'epg.dart';
import 'library.dart';
import 'matches.dart';

/// Which channels show a match.
///
/// 1. Index: the sports channels are picked out of the playlist once per catalog, names lower-cased once.
///    Opening a match never scans the whole playlist.
/// 2. Guide: the programme guide for those channels is loaded once, in the background, as soon as the
///    matches list is known (the live match first, its broadcaster's channels first, 8 at a time).
///    Every match shares it, so the second match costs nothing.
/// 3. Match: team names are looked up in memory in that guide. Opening a match shows its channels at once
///    and fills the "sure / maybe" groups as the guide arrives.
class MatchChannelFinder extends ChangeNotifier {
  MatchChannelFinder({Future<List<EpgItem>> Function(Channel)? fetchGuide, Catalog Function()? catalog, this.parallel = 8})
      : _fetchGuide = fetchGuide ?? EpgService.shared.fetch,
        _catalog = catalog ?? (() => Library.shared.catalog);

  static final MatchChannelFinder shared = MatchChannelFinder().._listenToGuide();

  void _listenToGuide() => EpgService.shared.addListener(guideChanged);

  final Future<List<EpgItem>> Function(Channel) _fetchGuide;
  final Catalog Function() _catalog;
  final int parallel;

  /// How long a channel's guide is trusted (same as the guide service's own cache).
  static const guideLife = Duration(minutes: 15);

  /// At most this many channels are searched per match.
  static const maxCandidates = 160;

  // MARK: Index

  Catalog? _indexedFor;
  List<_SportChannel> _sports = const [];

  List<_SportChannel> get _index {
    final c = _catalog();
    if (!identical(c, _indexedFor)) {
      _indexedFor = c;
      _sports = _SportChannel.build(c);
      _guide.clear();
      _memo.clear();
    }
    return _sports;
  }

  /// Search known broadcasters' channels first. Unknown leagues use the sports list.
  List<Channel> candidates(Match m) {
    final r = _Regional.of(m);
    final first = <Channel>[], rest = <Channel>[];
    for (final s in _index) {
      if (r != null && s.isRegional(r)) {
        first.add(s.channel);
      } else if (s.sport) {
        rest.add(s.channel);
      }
    }
    if (first.isNotEmpty) return first;
    return rest.take(maxCandidates).toList();
  }

  /// The match's regional broadcaster's channels among [list].
  List<Channel> regionalOf(Match m, List<Channel> list) {
    final r = _Regional.of(m);
    if (r == null) return const [];
    return [for (final c in list) if (r.inName(c.name.toLowerCase())) c];
  }

  // MARK: Guide

  final Map<String, ({DateTime at, List<_Prog> progs})> _guide = {};
  final Map<String, Future<void>> _inflight = {};
  int _gen = 0;
  bool _notifyPending = false;

  bool _fresh(Channel c) {
    final g = _guide[c.id];
    return g != null && DateTime.now().difference(g.at) < guideLife;
  }

  Future<void> _load(Channel c) {
    if (_fresh(c)) return Future.value();
    return _inflight[c.id] ??= _fetch(c);
  }

  Future<void> _fetch(Channel c) async {
    try {
      final items = await _fetchGuide(c);
      _guide[c.id] = (at: DateTime.now(), progs: [for (final i in items) _Prog(i)]);
      _gen++;
      _notifySoon();
    } catch (_) {
    } finally {
      _inflight.remove(c.id);
    }
  }

  /// Loads the guide for [channels] that are not fresh yet, [parallel] at a time, in the given order.
  Future<void> _loadAll(List<Channel> channels) async {
    final todo = [for (final c in channels) if (!_fresh(c)) c];
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        await _load(todo[next++]);
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
  }

  void _notifySoon() {
    if (_notifyPending) return;
    _notifyPending = true;
    Timer(const Duration(milliseconds: 150), () {
      _notifyPending = false;
      notifyListeners();
    });
  }

  /// The guide service has new data. Channels read from a local XMLTV file (M3U, no stream id)
  /// are read again; server guides (Xtream) keep their own 15-minute life.
  void guideChanged() {
    final local = [for (final s in _sports) if (s.channel.streamId == null && _guide.containsKey(s.channel.id)) s.channel];
    if (local.isEmpty) return;
    for (final c in local) {
      _guide.remove(c.id);
    }
    _loadAll(local);
  }

  // MARK: Matching

  final Map<String, ({int gen, MatchChannels result})> _memo = {};
  Timer? _prefetchTimer;

  /// Warm the guide for the matches on the home screen, live ones first. Coalesced, runs in the background.
  void prefetch(List<Match> matches) {
    _prefetchTimer?.cancel();
    _prefetchTimer = Timer(const Duration(milliseconds: 400), () {
      final ordered = [...matches.where((m) => m.state == MatchState.live), ...matches.where((m) => m.state != MatchState.live)];
      final seen = <String>{};
      final channels = [for (final m in ordered) ...candidates(m)].where((c) => seen.add(c.id)).toList();
      if (channels.isNotEmpty) _loadAll(channels);
    });
  }

  /// Make sure the guide for [m]'s channels is loading (joins work already running).
  Future<void> ensure(Match m) => _loadAll(candidates(m));

  /// What is known now for [m]. Cheap: in memory, cached until new guide data arrives.
  MatchChannels result(Match m) {
    final cands = candidates(m);
    final hit = _memo[m.id];
    if (hit != null && hit.gen == _gen) return hit.result;
    final home = teamTokens(m.home.name), away = teamTokens(m.away.name);
    final sure = <Channel>[], maybe = <Channel>[];
    var checked = 0;
    for (final c in cands) {
      final g = _guide[c.id];
      if (g == null) continue;
      checked++;
      final s = matchScore(g.progs, home, away, m.date);
      if (s == 2) sure.add(c);
      if (s == 1) maybe.add(c);
    }
    final regional = regionalOf(m, cands);
    final shown = {...sure, ...maybe, ...regional}.map((c) => c.id).toSet();
    final r = MatchChannels(
      candidates: cands,
      sure: sure,
      maybe: maybe,
      regional: regional,
      others: [for (final c in cands) if (!shown.contains(c.id)) c],
      checked: checked,
    );
    _memo[m.id] = (gen: _gen, result: r);
    return r;
  }

  /// 2 = both teams in a programme that covers kick-off, 1 = one team, 0 = none.
  static int matchScore(List<_Prog> progs, List<String> home, List<String> away, DateTime kickoff) {
    final a0 = kickoff.add(const Duration(minutes: 15)), a1 = kickoff.add(const Duration(minutes: 20));
    var best = 0;
    for (final p in progs) {
      if (p.start.isAfter(a0) || p.end.isBefore(a1)) continue;
      final h = home.any(p.text.contains), a = away.any(p.text.contains);
      final s = h && a ? 2 : (h || a ? 1 : 0);
      if (s > best) best = s;
    }
    return best;
  }

  /// Ways a team may be written in the guide: "Al Hilal", "Hilal", "الهلال", "هلال".
  static List<String> teamTokens(String name) {
    final t = <String>{};
    final en = name.toLowerCase();
    t.add(en);
    final stripped = en.replaceAll('al-', '').replaceAll('al ', '');
    const common = {'united', 'city', 'club', 'real', 'sporting', 'athletic', 'fc', 'saudi'};
    for (final w in stripped.split(' ')) {
      if (w.length >= 4 && !common.contains(w)) t.add(w);
    }
    final ar = MatchesService.arabic(name);
    if (ar != name) {
      t.add(ar);
      if (ar.startsWith('ال') && ar.length > 4) t.add(ar.substring(2));
    }
    return t.toList();
  }
}

/// [word] appears in [text]. A short word (3 letters or fewer) must not touch other letters,
/// so "ssc" finds "AR: SSC 1" but not "TAGESSCHAU24" or "Van Assche".
bool hasWord(String text, String word) {
  if (word.length > 3) return text.contains(word);
  bool letter(int i) => i >= 0 && i < text.length && _letter.hasMatch(text[i]);
  for (var i = text.indexOf(word); i >= 0; i = text.indexOf(word, i + 1)) {
    if (!letter(i - 1) && !letter(i + word.length)) return true;
  }
  return false;
}

final _letter = RegExp(r'[a-z]');

/// Channels for one match, grouped the way the picker shows them.
class MatchChannels {
  const MatchChannels({required this.candidates, required this.sure, required this.maybe, required this.regional, required this.others, required this.checked});
  final List<Channel> candidates, sure, maybe, regional, others;

  /// How many of [candidates] have their guide loaded.
  final int checked;
  bool get done => checked >= candidates.length;
}

/// One programme, its text lower-cased once.
class _Prog {
  _Prog(EpgItem i)
      : start = i.start,
        end = i.end,
        text = '${i.title} ${i.desc}'.toLowerCase();
  final DateTime start, end;
  final String text;
}

enum _Regional {
  bein(['bein', 'بي ان', 'بين سبورت']),
  sscThmanyah(['ssc', 'اس اس سي', 'thmanyah', 'thamanya', 'ثمانية']);

  const _Regional(this.words);
  final List<String> words;

  /// [n] is a lower-cased channel name.
  bool inName(String n) => words.any((w) => hasWord(n, w));

  static _Regional? of(Match m) {
    final r = m.regional?.toLowerCase();
    if (r == null) return null;
    if (r.contains('bein')) return bein;
    if (r.contains('ssc') || r.contains('thmanyah')) return sscThmanyah;
    return null;
  }
}

class _SportChannel {
  _SportChannel(this.channel, this.sport, this.bein, this.sscThmanyah);
  final Channel channel;
  final bool sport, bein, sscThmanyah;

  bool isRegional(_Regional r) => r == _Regional.bein ? bein : sscThmanyah;

  static const sportWords = [
    'sport', 'رياض', 'bein', 'ssc', 'alkass', 'الكاس', 'ad sport', 'dubai sport', 'abu dhabi sport', 'shahid', 'thmanyah', 'thamanya', 'ثمانية',
    'espn', 'sky sport', 'tnt sport', 'dazn', 'canal+ sport', 'supersport', 'eleven', 'arena sport', 'sport tv', 'football', 'كرة',
  ];

  static bool _isSport(String n) => sportWords.any((w) => hasWord(n, w));

  /// One pass over the playlist: keeps sports channels and the regional broadcasters' channels.
  static List<_SportChannel> build(Catalog c) {
    final cats = <String, bool>{
      for (final k in c.liveCats) k.id: _isSport(k.name.toLowerCase()),
    };
    final out = <_SportChannel>[];
    for (final ch in c.live) {
      final n = ch.name.toLowerCase();
      final bein = _Regional.bein.inName(n), sscThmanyah = _Regional.sscThmanyah.inName(n);
      final sport = (cats[ch.categoryId] ?? false) || _isSport(n);
      if (sport || bein || sscThmanyah) out.add(_SportChannel(ch, sport, bein, sscThmanyah));
    }
    return out;
  }
}
