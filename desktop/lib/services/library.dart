import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../core/platform.dart';
import 'epg.dart';
import 'm3u.dart';
import 'store.dart';
import 'xtream.dart';

/// Lists ready for the screens, grouped once so switching category is instant with 50k+ items.
class _Indexed {
  _Indexed(this.catalog)
      : liveByCat = _group(catalog.live, (c) => c.categoryId),
        moviesByCat = _group(catalog.movies, (m) => m.categoryId),
        seriesByCat = _group(catalog.series, (s) => s.categoryId),
        channelById = {for (final c in catalog.live) c.id: c},
        movieById = {for (final m in catalog.movies) m.id: m},
        seriesById = {for (final s in catalog.series) s.id: s};
  final Catalog catalog;
  final Map<String, List<Channel>> liveByCat;
  final Map<String, List<Movie>> moviesByCat;
  final Map<String, List<Series>> seriesByCat;
  final Map<String, Channel> channelById;
  final Map<String, Movie> movieById;
  final Map<String, Series> seriesById;

  static Map<String, List<T>> _group<T>(List<T> items, String Function(T) key) {
    final m = <String, List<T>>{};
    for (final i in items) {
      (m[key(i)] ??= []).add(i);
    }
    return m;
  }
}

/// Channels, movies and series of the active account.
/// Opens instantly from the cache on disk, then refreshes in the background.
class Library extends ChangeNotifier {
  Library._();
  static final Library shared = Library._();

  _Indexed _ix = _Indexed(Catalog());
  Catalog get catalog => _ix.catalog;
  Map<String, Channel> get channelById => _ix.channelById;
  Map<String, Movie> get movieById => _ix.movieById;
  Map<String, Series> get seriesById => _ix.seriesById;

  bool loading = false;
  String? error;
  AccountInfo? accountInfo;

  /// HTTP status of the last failed player_api call (401/403 = subscription refused, 511 = network or
  /// client refused), else null.
  int? accountError;
  bool _infoBusy = false;
  String? _loadedAccount;
  int _gen = 0;
  final Set<Future<void>> _jobs = {};

  Directory get _cacheDir {
    final d = Directory('${AppStore.shared.dataDir.path}${Platform.pathSeparator}catalogs');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  String _cacheFile(Account a) => '${_cacheDir.path}${Platform.pathSeparator}${a.id}.json';

  /// Show the cached lists right away; refresh from the server if old or forced.
  Future<void> load(Account? account, {bool force = false}) {
    final job = _load(account, force: force);
    _jobs.add(job);
    job.whenComplete(() => _jobs.remove(job));
    return job;
  }

  Future<void> _load(Account? account, {bool force = false}) async {
    final gen = ++_gen;
    if (account == null) {
      _ix = _Indexed(Catalog());
      _loadedAccount = null;
      notifyListeners();
      return;
    }
    final switching = _loadedAccount != account.id;
    _loadedAccount = account.id;
    if (switching) {
      accountInfo = null;
      accountError = null;
    }
    refreshAccountInfo(account);
    final file = _cacheFile(account);
    Catalog? cached;
    if (switching || !force) {
      cached = await Isolate.run(() {
        final f = File(file);
        if (!f.existsSync()) return null;
        try {
          return Catalog.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
        } catch (_) {
          return null;
        }
      });
      if (gen != _gen) return;
      if (cached != null) {
        await _publish(cached, gen);
        if (gen != _gen) return;
      } else if (switching) {
        _ix = _Indexed(Catalog());
        notifyListeners();
      }
    }
    final stale = cached == null || DateTime.now().difference(cached.updated) > const Duration(hours: 6) || cached.isEmpty;
    // The full guide never downloads during a catalog sync: many panels allow one connection.
    if (!force && !stale) {
      EpgService.shared.prepare(cached, account);
      return;
    }

    loading = true;
    error = null;
    notifyListeners();
    final fmt = AppStore.shared.settings.liveFormat;
    final resetMarker = '${AppStore.shared.dataDir.path}${Platform.pathSeparator}.resetting';
    final fallbackUa = Net.useFallback;
    final userAgentStateFile = Net.stateFile;
    final diagnosticFile = Net.diagnosticFile;
    try {
      final fresh = await Isolate.run(() async {
        Net.cancelMarkerPath = resetMarker;
        if (isTizen) {
          Net.useFallback = fallbackUa;
          Net.stateFile = userAgentStateFile;
          Net.diagnosticFile = diagnosticFile;
        }
        final c = account.kind == AccountKind.xtream ? await XtreamClient(account, liveFormat: fmt).loadCatalog() : await M3UParser.load(account);
        File(file).writeAsStringSync(jsonEncode(c.toJson()));
        return c;
      });
      if (isTizen && userAgentStateFile != null) Net.loadState(userAgentStateFile);
      if (gen != _gen) return;
      await _publish(fresh, gen);
      if (gen != _gen) return;
      loading = false;
      notifyListeners();
      EpgService.shared.prepare(fresh, account, force: force);
    } catch (e) {
      if (gen != _gen) return;
      if (cached != null) EpgService.shared.prepare(cached, account);
      loading = false;
      error = e is NetError ? e.message : 'ما قدرت أحمّل القوائم. تأكد من الإنترنت والرابط.';
      notifyListeners();
    }
  }

  /// Invalidate results, then wait for file-writing catalog isolates to finish.
  Future<void> stopAndClear() async {
    _gen++;
    await Future.wait(_jobs.toList().map((job) => job.catchError((_) {})));
    _ix = _Indexed(Catalog());
    _loadedAccount = null;
    accountInfo = null;
    accountError = null;
    loading = false;
    error = null;
    notifyListeners();
  }

  Future<void> refreshAccountInfo(Account account) async {
    final generation = _gen;
    if (account.kind != AccountKind.xtream) {
      accountInfo = null;
      accountError = null;
      notifyListeners();
      return;
    }
    AccountInfo? info;
    int? err;
    try {
      info = await XtreamClient(account).accountInfo();
    } on NetError catch (e) {
      err = e.code;
    }
    if (generation != _gen || AppStore.shared.active?.id != account.id) return;
    if (info != null || err != null) {
      if (info != null) accountInfo = info;
      accountError = err;
      notifyListeners();
    }
  }

  /// Connection count only: one player_api call for the active account, no list reload.
  /// Called on start, when the window comes back, every 60 s on home and after playback stops.
  Future<void> refreshConnections() async {
    final acc = AppStore.shared.active;
    if (acc == null || _infoBusy) return;
    _infoBusy = true;
    try {
      await refreshAccountInfo(acc);
    } finally {
      _infoBusy = false;
    }
  }

  void clearCache() {
    try {
      _cacheDir.deleteSync(recursive: true);
    } catch (_) {}
  }

  Future<void> _publish(Catalog c, int gen) async {
    final ix = await Isolate.run(() => _Indexed(c));
    if (gen != _gen) return;
    _ix = ix;
    notifyListeners();
  }

  // Lookups
  List<Channel> channels(String? catId) => catId == null ? catalog.live : (_ix.liveByCat[catId] ?? const []);
  List<Movie> movies(String? catId) => catId == null ? catalog.movies : (_ix.moviesByCat[catId] ?? const []);
  List<Series> series(String? catId) => catId == null ? catalog.series : (_ix.seriesByCat[catId] ?? const []);

  /// Searches names across everything (off the main thread).
  Future<({List<Channel> live, List<Movie> movies, List<Series> series})> search(String q) {
    final c = catalog;
    final needle = _fold(q);
    return Isolate.run(() {
      bool hit(String s) => _fold(s).contains(needle);
      return (
        live: c.live.where((x) => hit(x.name)).take(60).toList(),
        movies: c.movies.where((x) => hit(x.name)).take(60).toList(),
        series: c.series.where((x) => hit(x.name)).take(60).toList(),
      );
    });
  }

  /// Case- and accent-insensitive form (also ignores Arabic hamza forms and tatweel).
  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll('ـ', '')
      .replaceAll(RegExp('[ً-ْ]'), '');
}
