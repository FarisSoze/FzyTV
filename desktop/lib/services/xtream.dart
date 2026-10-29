import 'dart:convert';

import '../core/models.dart';
import '../core/net.dart';
import '../core/platform.dart';

/// Xtream Codes player API.
class XtreamClient {
  XtreamClient(this.account, {this.liveFormat = 'ts'});
  final Account account;
  final String liveFormat;

  String get _base => account.server;
  String get _user => Uri.encodeComponent(account.username);
  String get _pass => Uri.encodeComponent(account.password);

  /// The full programme guide (XMLTV) for every channel.
  String get xmltvUrl => '$_base/xmltv.php?username=$_user&password=$_pass';

  String api([String? action, Map<String, String> extra = const {}]) {
    final q = {'username': account.username, 'password': account.password, if (action != null) 'action': action, ...extra};
    return '$_base/player_api.php?${q.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
  }

  Future<List<Map<String, dynamic>>> _list(String action) async {
    final obj = await Net.json(api(action));
    if (obj is List) return obj.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  Future<Catalog> loadCatalog() async {
    // Check the login first so a wrong password gives a clear message.
    final info = await Net.json(api());
    if (info is! Map<String, dynamic>) throw NetError.auth;
    final ui = info['user_info'];
    if (ui is Map<String, dynamic> && (ui.i('auth') ?? 1) == 0) throw NetError.auth;

    final r = await Future.wait([
      _list('get_live_categories'), _list('get_live_streams'),
      _list('get_vod_categories'), _list('get_vod_streams'),
      _list('get_series_categories'), _list('get_series'),
    ]);

    List<Category> cats(List<Map<String, dynamic>> arr) => [
          for (final d in arr)
            if (d.s('category_id') != null && d.s('category_name') != null) Category(d.s('category_id')!, d.s('category_name')!)
        ];

    final c = Catalog()
      ..liveCats = cats(r[0])
      ..movieCats = cats(r[2])
      ..seriesCats = cats(r[4]);
    final ext = liveFormat == 'm3u8' ? 'm3u8' : 'ts';
    var idx = 0;
    for (final d in r[1]) {
      idx++;
      final sid = d.i('stream_id'), n = d.s('name');
      if (sid == null || n == null) continue;
      c.live.add(Channel(
          id: '$sid', name: n.trim(), logo: d.s('stream_icon'), categoryId: d.s('category_id') ?? '',
          url: '$_base/live/$_user/$_pass/$sid.$ext', epgId: d.s('epg_channel_id'), number: d.i('num') ?? idx, streamId: sid));
    }
    for (final d in r[3]) {
      final sid = d.i('stream_id'), n = d.s('name');
      if (sid == null || n == null) continue;
      final e = d.s('container_extension') ?? 'mp4';
      c.movies.add(Movie(
          id: '$sid', name: n.trim(), poster: d.s('stream_icon'), categoryId: d.s('category_id') ?? '',
          url: '$_base/movie/$_user/$_pass/$sid.$e', rating: d.s('rating'), streamId: sid));
    }
    for (final d in r[5]) {
      final sid = d.i('series_id'), n = d.s('name');
      if (sid == null || n == null) continue;
      c.series.add(Series(
          id: '$sid', name: n.trim(), poster: d.s('cover'), categoryId: d.s('category_id') ?? '',
          plot: d.s('plot'), rating: d.s('rating'), seriesId: sid));
    }
    c.epgUrl = '$_base/xmltv.php?username=${account.username}&password=${account.password}';
    if (ui is Map<String, dynamic>) {
      final exp = ui.i('exp_date');
      if (exp != null && exp > 0) c.expiry = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      c.maxConnections = ui.i('max_connections');
    }
    c.updated = DateTime.now();
    return c;
  }

  Future<List<Episode>> seriesEpisodes(int seriesId) async {
    final obj = await Net.json(api('get_series_info', {'series_id': '$seriesId'}));
    if (obj is! Map<String, dynamic>) return [];
    final groups = <Map<String, dynamic>>[];
    final eps = obj['episodes'];
    if (eps is Map) {
      for (final v in eps.values) {
        if (v is List) groups.addAll(v.whereType<Map<String, dynamic>>());
      }
    } else if (eps is List) {
      for (final a in eps) {
        if (a is List) groups.addAll(a.whereType<Map<String, dynamic>>());
      }
    }
    final out = <Episode>[];
    for (final e in groups) {
      final id = e.s('id');
      if (id == null) continue;
      final ext = e.s('container_extension') ?? 'mp4';
      final info = e['info'] is Map<String, dynamic> ? e['info'] as Map<String, dynamic> : <String, dynamic>{};
      final num = e.i('episode_num') ?? 0;
      out.add(Episode(
          id: id, title: e.s('title') ?? 'الحلقة $num', season: e.i('season') ?? 1, number: num,
          url: '$_base/series/$_user/$_pass/$id.$ext', plot: info.s('plot'), image: info.s('movie_image')));
    }
    out.sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.number.compareTo(b.number));
    return out;
  }

  /// Expiry, connections and status from user_info (one small request).
  /// Throws only on an HTTP 401/403 (subscription refused); other failures give null.
  Future<AccountInfo?> accountInfo() async {
    try {
      final obj = await Net.json(api());
      final ui = obj is Map<String, dynamic> ? obj['user_info'] : null;
      if (ui is! Map<String, dynamic>) return null;
      final info = AccountInfo();
      final exp = ui.i('exp_date');
      if (exp != null && exp > 0) info.expiry = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      info.maxConnections = ui.i('max_connections');
      info.activeConnections = ui.i('active_cons');
      info.status = ui.s('status');
      return info;
    } on NetError catch (e) {
      if (e.code == 401 || e.code == 403 || (isTizen && e.code == 511)) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<VodInfo> vodInfo(int streamId) async {
    try {
      final obj = await Net.json(api('get_vod_info', {'vod_id': '$streamId'}));
      final info = obj is Map<String, dynamic> ? obj['info'] : null;
      if (info is! Map<String, dynamic>) return VodInfo();
      final bd = info['backdrop_path'];
      return VodInfo(
        plot: info.s('plot') ?? info.s('description'),
        genre: info.s('genre'),
        duration: info.s('duration'),
        year: info.s('releasedate') ?? info.s('year'),
        cast: info.s('cast'),
        backdrop: bd is List && bd.isNotEmpty ? bd.first as String? : null,
      );
    } catch (_) {
      return VodInfo();
    }
  }

  Future<List<EpgItem>> shortEpg(int streamId) async {
    try {
      final obj = await Net.json(api('get_short_epg', {'stream_id': '$streamId', 'limit': '6'}));
      final list = obj is Map<String, dynamic> ? obj['epg_listings'] : null;
      if (list is! List) return [];
      String b64(String? s) {
        if (s == null) return '';
        try {
          return utf8.decode(base64.decode(s));
        } catch (_) {
          return s;
        }
      }

      final now = DateTime.now();
      final out = <EpgItem>[];
      for (final e in list.whereType<Map<String, dynamic>>()) {
        final st = e.i('start_timestamp'), en = e.i('stop_timestamp');
        if (st == null || en == null) continue;
        final item = EpgItem(
            title: b64(e.s('title')), start: DateTime.fromMillisecondsSinceEpoch(st * 1000),
            end: DateTime.fromMillisecondsSinceEpoch(en * 1000), desc: b64(e.s('description')));
        if (item.end.isAfter(now)) out.add(item);
      }
      out.sort((a, b) => a.start.compareTo(b.start));
      return out;
    } catch (_) {
      return [];
    }
  }
}

class VodInfo {
  VodInfo({this.plot, this.genre, this.duration, this.year, this.cast, this.backdrop});
  final String? plot, genre, duration, year, cast, backdrop;
}
