import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import 'epg.dart';
import 'fold.dart';
import 'library.dart';
import 'matches.dart';
import 'store.dart';

/// Which channels show a match.
///
/// 1. Index, once per playlist: every live channel's name is folded once; a word index (name word -> channels),
///    the broadcaster channels (beIN, SSC, Thmanyah) and the sports channels are picked out.
/// 2. Guide: the full programme guide (XMLTV, downloaded once a day by [EpgService]) is already in memory with
///    its own word index. Nothing is asked from the server when a match is opened, except the short guide of
///    broadcaster channels the full guide does not cover.
/// 3. Search: the match's broadcaster channels first, then every channel whose name or guide title holds a
///    home-team word (no channel cap). Unknown broadcasters therefore still get found through the guide.
/// 4. Score: both teams must appear, as whole words, in a programme that starts 2 h before to 30 min after
///    kick-off or is on air at kick-off. Title/sub-title beat description, which beats the channel name.
///
/// Without a full guide (download failed, still loading) it falls back to asking the server per channel:
/// broadcaster channels first, then sports channels, at most [maxCandidates].
class MatchChannelFinder extends ChangeNotifier {
  MatchChannelFinder({
    Future<List<EpgItem>> Function(Channel)? fetchGuide,
    Catalog Function()? catalog,
    GuideData Function()? fullGuide,
    String? Function(String league)? pickFor,
    void Function(String league, String channelId)? savePick,
    this.parallel = 8,
  })  : _fetchGuide = fetchGuide ?? EpgService.shared.fetch,
        _catalog = catalog ?? (() => Library.shared.catalog),
        _full = fullGuide ?? (fetchGuide == null ? () => EpgService.shared.guide : () => GuideData.empty),
        _pickFor = pickFor ?? ((l) => AppStore.shared.settings.matchPicks[l]),
        _savePick = savePick ??
            ((l, id) {
              AppStore.shared.settings.matchPicks[l] = id;
              AppStore.shared.changed();
            });

  static final MatchChannelFinder shared = MatchChannelFinder().._listenToGuide();

  void _listenToGuide() => EpgService.shared.addListener(guideChanged);

  final Future<List<EpgItem>> Function(Channel) _fetchGuide;
  final Catalog Function() _catalog;
  final GuideData Function() _full;
  final String? Function(String) _pickFor;
  final void Function(String, String) _savePick;
  final int parallel;

  /// How long a channel's short guide is trusted (same as the guide service's own cache).
  static const guideLife = Duration(minutes: 15);

  /// Without a full guide, at most this many channels are asked per match.
  static const maxCandidates = 160;

  /// With a full guide, at most this many broadcaster channels it lacks are asked per match.
  static const maxRegionalFetch = 40;

  // MARK: Index

  Catalog? _indexedFor;
  _Index _ix = _Index.build(Catalog());

  _Index get _index {
    final c = _catalog();
    if (!identical(c, _indexedFor)) {
      _indexedFor = c;
      _ix = _Index.build(c);
      _guide.clear();
      _memo.clear();
    }
    return _ix;
  }

  GuideData _seenGuide = GuideData.empty;

  /// The full guide, if it has anything.
  GuideData? get _guideNow {
    final g = _full();
    return g.items.isEmpty ? null : g;
  }

  /// Channels searched for a match: its broadcaster's first, then the ones whose name or guide title
  /// holds a home-team word, in playlist order. Without a full guide: broadcaster, then sports channels.
  List<Channel> candidates(Match m) => [for (final i in _candidateIdx(m)) _index.channels[i]];

  List<int> _candidateIdx(Match m) {
    final ix = _index;
    final r = _Regional.of(m);
    final out = <int>{};
    final pick = _pickIdx(m);
    if (pick != null) out.add(pick);
    if (r != null) out.addAll(ix.regional[r]!);
    final g = _guideNow;
    if (g == null) {
      for (var i = 0; i < ix.channels.length && out.length < maxCandidates; i++) {
        if (ix.sport[i]) out.add(i);
      }
      return out.take(maxCandidates).toList();
    }
    final found = <int>{};
    for (final w in _keyWords(teamTokens(m.home.name, short: m.home.short))) {
      for (final id in g.words[w] ?? const <String>[]) {
        found.addAll(ix.byEpg[id] ?? const []);
      }
      found.addAll(ix.nameWords[w] ?? const []);
    }
    out.addAll(found.toList()..sort());
    return out.toList();
  }

  int? _pickIdx(Match m) {
    final id = _pickFor(m.leagueSlug);
    return id == null ? null : _index.byId[id];
  }

  /// The match's regional broadcaster's channels among [list].
  List<Channel> regionalOf(Match m, List<Channel> list) {
    final r = _Regional.of(m);
    if (r == null) return const [];
    return [for (final c in list) if (r.inName(c.name.toLowerCase())) c];
  }

  /// Remember [ch] for [m]'s competition: it is listed first next time.
  void remember(Match m, Channel ch) {
    _savePick(m.leagueSlug, ch.id);
    _gen++;
    notifyListeners();
  }

  // MARK: Short guide (per channel, only what the full guide lacks)

  final Map<String, ({DateTime at, List<EpgItem> items})> _guide = {};
  final Map<String, Future<void>> _inflight = {};
  int _gen = 0;
  bool _notifyPending = false;
  int _resetGeneration = 0;

  void clear() {
    _resetGeneration++;
    _prefetchTimer?.cancel();
    _inflight.clear();
    _guide.clear();
    _memo.clear();
    _indexedFor = null;
    _ix = _Index.build(Catalog());
    _gen++;
    notifyListeners();
  }

  bool _fresh(Channel c) {
    final g = _guide[c.id];
    return g != null && DateTime.now().difference(g.at) < guideLife;
  }

  /// The full guide's programmes for [c], if it has them.
  List<EpgItem>? _fullItems(Channel c, GuideData? g) => g == null || c.epgId == null ? null : g.items[c.epgId];

  /// [c] must be asked from the server before it can be scored.
  bool _needsFetch(Channel c, GuideData? g, bool regional) {
    if (_fullItems(c, g) != null) return false;
    if (g == null) return true;
    return regional && c.streamId != null;
  }

  List<Channel> _toFetch(Match m) {
    final g = _guideNow, ix = _index, r = _Regional.of(m);
    final out = <Channel>[];
    for (final i in _candidateIdx(m)) {
      final c = ix.channels[i];
      final regional = r != null && ix.isRegional(i, r);
      if (_needsFetch(c, g, regional)) out.add(c);
      if (g != null && out.length >= maxRegionalFetch) break;
    }
    return out;
  }

  Future<void> _load(Channel c) {
    if (_fresh(c)) return Future.value();
    return _inflight[c.id] ??= _fetch(c);
  }

  Future<void> _fetch(Channel c) async {
    final generation = _resetGeneration;
    try {
      final items = await _fetchGuide(c);
      if (generation != _resetGeneration) return;
      _guide[c.id] = (at: DateTime.now(), items: items);
      _gen++;
      _notifySoon();
    } catch (_) {
    } finally {
      _inflight.remove(c.id);
    }
  }

  /// Loads the short guide for [channels] that are not fresh yet, [parallel] at a time, in the given order.
  Future<void> _loadAll(List<Channel> channels) async {
    final generation = _resetGeneration;
    final todo = [for (final c in channels) if (!_fresh(c)) c];
    var next = 0;
    Future<void> worker() async {
      while (generation == _resetGeneration && next < todo.length) {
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

  /// The guide service has news. A new full guide re-scores every match.
  void guideChanged() {
    final g = _full();
    if (identical(g, _seenGuide)) return;
    _seenGuide = g;
    _gen++;
    _notifySoon();
  }

  // MARK: Matching

  final Map<String, ({int gen, GuideData guide, MatchChannels result})> _memo = {};
  Timer? _prefetchTimer;

  /// Warm what the full guide lacks for the matches on the home screen, live ones first. Coalesced, in the background.
  void prefetch(List<Match> matches) {
    _prefetchTimer?.cancel();
    _prefetchTimer = Timer(const Duration(milliseconds: 400), () {
      final ordered = [...matches.where((m) => m.state == MatchState.live), ...matches.where((m) => m.state != MatchState.live)];
      final seen = <String>{};
      final channels = [for (final m in ordered) ..._toFetch(m)].where((c) => seen.add(c.id)).toList();
      if (channels.isNotEmpty) _loadAll(channels);
    });
  }

  /// Make sure what [m] needs is loading (joins work already running).
  Future<void> ensure(Match m) => _loadAll(_toFetch(m));

  /// What is known now for [m]. Cheap: in memory, cached until new guide data arrives.
  MatchChannels result(Match m) {
    final ix = _index;
    final g = _guideNow, full = _full();
    final hit = _memo[m.id];
    if (hit != null && hit.gen == _gen && identical(hit.guide, full)) return hit.result;

    final idx = _candidateIdx(m);
    final r = _Regional.of(m);
    final home = teamTokens(m.home.name, short: m.home.short), away = teamTokens(m.away.name, short: m.away.short);
    final sure = <(int, MatchHit)>[];
    final maybe = <Channel>[], regional = <Channel>[];
    var fetchBudget = maxRegionalFetch;
    for (final i in idx) {
      final c = ix.channels[i];
      final isReg = r != null && ix.isRegional(i, r);
      if (isReg) regional.add(c);
      List<EpgItem>? progs = _fullItems(c, g);
      if (progs == null) {
        final need = _needsFetch(c, g, isReg) && (g == null || fetchBudget-- > 0);
        progs = _guide[c.id]?.items;
        if (progs == null && need) continue; // not loaded yet
      }
      final h = matchHit(progs ?? const [], ix.folded[i], home, away, m.date);
      if (h.tier > 0) {
        sure.add((i, h));
      } else if (h.oneTeam && isReg) {
        maybe.add(c);
      }
    }
    // Strong (title / sub-title) first, then the broadcaster's channels, then tier, closeness to kick-off, playlist order.
    int key(int i, MatchHit h) => (h.tier <= 2 ? 0 : 1) * 2 + (r != null && ix.isRegional(i, r) ? 0 : 1);
    sure.sort((a, b) {
      var d = key(a.$1, a.$2).compareTo(key(b.$1, b.$2));
      if (d == 0) d = a.$2.tier.compareTo(b.$2.tier);
      if (d == 0) d = a.$2.gap.compareTo(b.$2.gap);
      return d != 0 ? d : a.$1.compareTo(b.$1);
    });
    // Confident = the top rank is held by one channel alone, or only by streams of one guide channel (SD / HD / RAW).
    bool sameRank(int a, int b) => key(sure[a].$1, sure[a].$2) == key(sure[b].$1, sure[b].$2) && sure[a].$2.tier == sure[b].$2.tier;
    final topEpg = sure.isEmpty ? null : ix.channels[sure[0].$1].epgId;
    var confident = sure.isNotEmpty;
    for (var j = 1; j < sure.length && confident && sameRank(0, j); j++) {
      if (topEpg == null || ix.channels[sure[j].$1].epgId != topEpg) confident = false;
    }

    final pi = _pickIdx(m);
    final picked = pi == null ? null : ix.channels[pi];
    final sureCh = [for (final s in sure) ix.channels[s.$1]];
    final shown = {...sureCh, ...maybe, ...regional, if (picked != null) picked}.map((c) => c.id).toSet();
    final others = <Channel>[];
    if (g == null) {
      for (final i in idx) {
        if (!shown.contains(ix.channels[i].id)) others.add(ix.channels[i]);
      }
    } else {
      for (var i = 0; i < ix.channels.length && others.length < maxCandidates; i++) {
        if (ix.sport[i] && !shown.contains(ix.channels[i].id)) others.add(ix.channels[i]);
      }
    }
    final res = MatchChannels(
      candidates: [for (final i in idx) ix.channels[i]],
      sure: sureCh,
      maybe: maybe,
      regional: [for (final c in regional) if (!sureCh.contains(c) && !maybe.contains(c)) c],
      others: others,
      checked: idx.length - _pending(idx, g, r),
      picked: picked,
      best: confident ? sureCh.first : null,
      fromFullGuide: g != null,
    );
    _memo[m.id] = (gen: _gen, guide: full, result: res);
    return res;
  }

  /// Candidates still waiting for their short guide.
  int _pending(List<int> idx, GuideData? g, _Regional? r) {
    var n = 0, budget = maxRegionalFetch;
    for (final i in idx) {
      final c = _ix.channels[i];
      final isReg = r != null && _ix.isRegional(i, r);
      if (_fullItems(c, g) != null) continue;
      if (_needsFetch(c, g, isReg) && (g == null || budget-- > 0) && _guide[c.id] == null) n++;
    }
    return n;
  }

  /// The index words to look a team up by: the longest word of each token.
  static Set<String> _keyWords(List<String> tokens) => {
        for (final t in tokens) t.split(' ').reduce((a, b) => b.length > a.length ? b : a),
      };

  /// Kick-off window: a programme counts if it starts 2 h before to 30 min after kick-off, or is on air at kick-off.
  static bool inWindow(EpgItem p, DateTime kickoff) {
    final starts = !p.start.isBefore(kickoff.subtract(const Duration(hours: 2))) && !p.start.isAfter(kickoff.add(const Duration(minutes: 30)));
    final onAir = !p.start.isAfter(kickoff) && p.end.isAfter(kickoff);
    return starts || onAir;
  }

  static final _folded = Expando<_Prog>();

  /// How well [progs] / [channelName] (folded) show [home] v [away] at [kickoff].
  static MatchHit matchHit(List<EpgItem> progs, String channelName, List<String> home, List<String> away, DateTime kickoff) {
    var tier = 0, gap = 1 << 30;
    var one = false;
    for (final item in progs) {
      if (!inWindow(item, kickoff)) continue;
      final p = _folded[item] ??= _Prog(item);
      final hT = hasAny(p.title, home), aT = hasAny(p.title, away);
      final hS = hasAny(p.sub, home), aS = hasAny(p.sub, away);
      var t = 0;
      if ((hT && aT) || (hS && aS)) {
        t = 1;
      } else if ((hT || hS) && (aT || aS)) {
        t = 2;
      } else {
        final hD = hT || hS || hasAny(p.desc, home), aD = aT || aS || hasAny(p.desc, away);
        if (hD && aD) t = 3;
        if (hD || aD) one = true;
      }
      if (hT || aT || hS || aS) one = true;
      if (t > 0) {
        final g = (item.start.difference(kickoff).inMinutes).abs();
        if (tier == 0 || t < tier || (t == tier && g < gap)) {
          tier = t;
          gap = g;
        }
      }
    }
    if (tier == 0 && hasAny(channelName, home) && hasAny(channelName, away)) {
      tier = 4;
      gap = 0;
    }
    return MatchHit(tier, gap, one);
  }

  /// 2 = both teams in a programme in the kick-off window (or in the channel name), 1 = one team, 0 = none.
  static int matchScore(List<EpgItem> progs, List<String> home, List<String> away, DateTime kickoff, {String channelName = ''}) {
    final h = matchHit(progs, fold(channelName), home, away, kickoff);
    return h.tier > 0 ? 2 : (h.oneTeam ? 1 : 0);
  }

  /// Whole-word test on folded text.
  static bool hasAny(String folded, List<String> tokens) {
    for (final t in tokens) {
      if (folded.contains(' $t ')) return true;
    }
    return false;
  }

  /// Ways a team may be written in the guide, folded: "al hilal", "hilal", "الهلال", "هلال",
  /// plus the ESPN short name and known spellings ("nasr" for Nassr).
  static List<String> teamTokens(String name, {String? short}) {
    final t = <String>{};
    void addName(String n) {
      final f = fold(n).trim();
      if (f.isEmpty) return;
      t.add(f);
      final words = f.split(' ');
      final bare = words.where((w) => !_articles.contains(w)).join(' ');
      if (bare.isNotEmpty && bare != f) t.add(bare);
      for (final w in words) {
        if (w.length >= 3 && !_stop.contains(w)) {
          t.add(w);
          t.addAll(_aliases[w] ?? const []);
        }
      }
    }

    addName(name);
    if (short != null && short.isNotEmpty) addName(short);
    final ar = MatchesService.arabic(name);
    if (ar != name) {
      final f = fold(ar).trim();
      t.add(f);
      if (!f.contains(' ') && f.startsWith('ال') && f.length > 4) t.add(f.substring(2));
    }
    return t.toList();
  }

  static const _articles = {'al', 'el'};
  static const _stop = {
    'al', 'el', 'fc', 'sc', 'sfc', 'afc', 'ssc', 'cf', 'ac', 'as', 'cd', 'ud', 'sd', 'fk', 'sk', 'club', 'calcio', 'football',
    'united', 'city', 'real', 'sporting', 'athletic', 'saudi', 'saint', 'the', 'and', 'de', 'des', 'del',
  };
  static const Map<String, List<String>> _aliases = {
    'nassr': ['nasr'], 'ittihad': ['ittehad', 'etihad'], 'ahli': ['ahly'], 'ettifaq': ['etifaq'],
    'taawoun': ['taawon'], 'qadsiah': ['qadisiyah', 'qadsia'], 'hilal': [], 'feiha': ['fayha'], 'fayha': ['feiha'],
  };
}

/// How a channel shows a match. [tier]: 0 none, 1 both teams in the title or the sub-title, 2 split over
/// title and sub-title, 3 only with the description, 4 only the channel name. [gap]: minutes from kick-off.
class MatchHit {
  const MatchHit(this.tier, this.gap, this.oneTeam);
  final int tier, gap;
  final bool oneTeam;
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
  const MatchChannels({
    required this.candidates, required this.sure, required this.maybe, required this.regional, required this.others,
    required this.checked, this.picked, this.best, this.fromFullGuide = false,
  });
  final List<Channel> candidates, sure, maybe, regional, others;

  /// How many of [candidates] could be scored (guide known, or nothing to ask).
  final int checked;
  bool get done => checked >= candidates.length;

  /// The channel the viewer chose last time for this competition.
  final Channel? picked;

  /// The one channel that alone holds the best rank, safe to start with one tap. Null on a tie.
  final Channel? best;

  /// Found with the full guide (no per-channel requests).
  final bool fromFullGuide;
}

/// One programme, its fields folded once.
class _Prog {
  _Prog(EpgItem i)
      : title = fold(i.title),
        sub = fold(i.sub),
        desc = fold(i.desc);
  final String title, sub, desc;
}

enum _Regional {
  bein(['bein', 'بي ان', 'بين سبورت']),
  sscThmanyah(['ssc', 'اس اس سي', 'thmanyah', 'thamanya', 'thamania', 'ثمانية']);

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

/// The playlist, prepared once for match lookups.
class _Index {
  _Index(this.channels, this.folded, this.sport, this.regional, this.byEpg, this.nameWords, this.byId);
  final List<Channel> channels;
  final List<String> folded;
  final List<bool> sport;
  final Map<_Regional, List<int>> regional;
  final Map<String, List<int>> byEpg, nameWords;
  final Map<String, int> byId;
  late final Map<_Regional, Set<int>> _regionalSet = {for (final e in regional.entries) e.key: e.value.toSet()};

  bool isRegional(int i, _Regional r) => _regionalSet[r]!.contains(i);

  static const sportWords = [
    'sport', 'رياض', 'bein', 'ssc', 'alkass', 'الكاس', 'ad sport', 'dubai sport', 'abu dhabi sport', 'shahid', 'thmanyah', 'thamanya',
    'thamania', 'ثمانية', 'espn', 'sky sport', 'tnt sport', 'dazn', 'canal+ sport', 'supersport', 'eleven', 'arena sport', 'sport tv',
    'football', 'كرة',
  ];

  static bool _isSport(String n) => sportWords.any((w) => hasWord(n, w));

  static _Index build(Catalog c) {
    final cats = <String, bool>{for (final k in c.liveCats) k.id: _isSport(k.name.toLowerCase())};
    final channels = c.live;
    final folded = List<String>.filled(channels.length, ' ');
    final sport = List<bool>.filled(channels.length, false);
    final regional = {for (final r in _Regional.values) r: <int>[]};
    final byEpg = <String, List<int>>{}, nameWords = <String, List<int>>{};
    final byId = <String, int>{};
    for (var i = 0; i < channels.length; i++) {
      final ch = channels[i];
      final n = ch.name.toLowerCase();
      byId[ch.id] = i;
      var reg = false;
      for (final r in _Regional.values) {
        if (r.inName(n)) {
          regional[r]!.add(i);
          reg = true;
        }
      }
      sport[i] = reg || (cats[ch.categoryId] ?? false) || _isSport(n);
      final f = fold(ch.name);
      folded[i] = f;
      for (final w in foldedWords(f)) {
        final l = nameWords[w] ??= [];
        if (l.isEmpty || l.last != i) l.add(i);
      }
      final e = ch.epgId;
      if (e != null && e.isNotEmpty) (byEpg[e] ??= []).add(i);
    }
    return _Index(channels, folded, sport, regional, byEpg, nameWords, byId);
  }
}
