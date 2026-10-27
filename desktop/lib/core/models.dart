import 'dart:convert';
import 'dart:math';

enum AccountKind { xtream, m3u }

String _uuid() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// An IPTV subscription: Xtream Codes (server + username + password) or an M3U link.
class Account {
  Account({String? id, required this.name, required this.kind, required this.server, this.username = '', this.password = '', this.epgUrl = ''})
      : id = id ?? _uuid();
  final String id;
  final String name;
  final AccountKind kind;
  final String server;
  final String username;
  final String password;
  final String epgUrl;

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'kind': kind.name, 'server': server,
        'username': username, 'password': password, 'epgURL': epgUrl,
      };

  factory Account.fromJson(Map<String, dynamic> j) => Account(
        id: j['id'] as String?,
        name: (j['name'] ?? '') as String,
        kind: j['kind'] == 'm3u' ? AccountKind.m3u : AccountKind.xtream,
        server: (j['server'] ?? '') as String,
        username: (j['username'] ?? '') as String,
        password: (j['password'] ?? '') as String,
        epgUrl: (j['epgURL'] ?? '') as String,
      );

  /// Cleans what the user typed. An M3U "get.php?username=…&password=…" link is really an Xtream account.
  static Account? make({required String name, required AccountKind kind, required String server, String username = '', String password = '', String epg = ''}) {
    var url = server.trim();
    if (url.isEmpty) return null;
    if (!url.toLowerCase().startsWith('http')) url = 'http://$url';
    final uri = Uri.tryParse(url);
    if (uri != null && uri.path.toLowerCase().endsWith('get.php')) {
      final u = uri.queryParameters['username'], p = uri.queryParameters['password'];
      if (u != null && p != null) {
        final base = uri.replace(path: '', query: null).toString().replaceAll(RegExp(r'\?$'), '');
        return Account(name: name.isEmpty ? uri.host : name, kind: AccountKind.xtream, server: base, username: u, password: p, epgUrl: epg);
      }
    }
    if (kind == AccountKind.xtream) {
      while (url.endsWith('/')) {
        url = url.substring(0, url.length - 1);
      }
      if (username.trim().isEmpty || password.trim().isEmpty) return null;
      return Account(name: name.isEmpty ? (uri?.host ?? 'اشتراك') : name, kind: AccountKind.xtream, server: url,
          username: username.trim(), password: password.trim(), epgUrl: epg);
    }
    return Account(name: name.isEmpty ? (uri?.host ?? 'قائمة M3U') : name, kind: AccountKind.m3u, server: url, epgUrl: epg);
  }
}

class AccountInfo {
  AccountInfo({this.expiry, this.maxConnections, this.activeConnections, this.status});
  DateTime? expiry;
  int? maxConnections;
  int? activeConnections;
  String? status;
}

class Category {
  const Category(this.id, this.name);
  final String id;
  final String name;
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
  factory Category.fromJson(Map<String, dynamic> j) => Category(j['id'] as String, j['name'] as String);
}

class Channel {
  const Channel({required this.id, required this.name, this.logo, required this.categoryId, required this.url, this.epgId, required this.number, this.streamId});
  final String id;
  final String name;
  final String? logo;
  final String categoryId;
  final String url;
  final String? epgId;
  final int number;
  final int? streamId;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'logo': logo, 'c': categoryId, 'url': url, 'epg': epgId, 'n': number, 'sid': streamId};
  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
      id: j['id'] as String, name: j['name'] as String, logo: j['logo'] as String?, categoryId: j['c'] as String,
      url: j['url'] as String, epgId: j['epg'] as String?, number: j['n'] as int, streamId: j['sid'] as int?);

  @override
  bool operator ==(Object other) => other is Channel && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class Movie {
  const Movie({required this.id, required this.name, this.poster, required this.categoryId, required this.url, this.rating, this.streamId});
  final String id;
  final String name;
  final String? poster;
  final String categoryId;
  final String url;
  final String? rating;
  final int? streamId;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'p': poster, 'c': categoryId, 'url': url, 'r': rating, 'sid': streamId};
  factory Movie.fromJson(Map<String, dynamic> j) => Movie(
      id: j['id'] as String, name: j['name'] as String, poster: j['p'] as String?, categoryId: j['c'] as String,
      url: j['url'] as String, rating: j['r'] as String?, streamId: j['sid'] as int?);
}

class Episode {
  const Episode({required this.id, required this.title, required this.season, required this.number, required this.url, this.plot, this.image});
  final String id;
  final String title;
  final int season;
  final int number;
  final String url;
  final String? plot;
  final String? image;

  Map<String, dynamic> toJson() => {'id': id, 't': title, 's': season, 'n': number, 'url': url, 'plot': plot, 'img': image};
  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
      id: j['id'] as String, title: j['t'] as String, season: j['s'] as int, number: j['n'] as int,
      url: j['url'] as String, plot: j['plot'] as String?, image: j['img'] as String?);
}

class Series {
  const Series({required this.id, required this.name, this.poster, required this.categoryId, this.plot, this.rating, this.seriesId, this.episodes});
  final String id;
  final String name;
  final String? poster;
  final String categoryId;
  final String? plot;
  final String? rating;
  final int? seriesId;
  /// M3U series come with their episodes; Xtream ones are loaded on demand.
  final List<Episode>? episodes;

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'p': poster, 'c': categoryId, 'plot': plot, 'r': rating, 'sid': seriesId,
        if (episodes != null) 'eps': episodes!.map((e) => e.toJson()).toList(),
      };
  factory Series.fromJson(Map<String, dynamic> j) => Series(
      id: j['id'] as String, name: j['name'] as String, poster: j['p'] as String?, categoryId: j['c'] as String,
      plot: j['plot'] as String?, rating: j['r'] as String?, seriesId: j['sid'] as int?,
      episodes: (j['eps'] as List?)?.map((e) => Episode.fromJson(e as Map<String, dynamic>)).toList());
}

class Catalog {
  List<Category> liveCats = [];
  List<Channel> live = [];
  List<Category> movieCats = [];
  List<Movie> movies = [];
  List<Category> seriesCats = [];
  List<Series> series = [];
  String epgUrl = '';
  DateTime updated = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? expiry;
  int? maxConnections;

  bool get isEmpty => live.isEmpty && movies.isEmpty && series.isEmpty;

  Map<String, dynamic> toJson() => {
        'liveCats': liveCats.map((e) => e.toJson()).toList(),
        'live': live.map((e) => e.toJson()).toList(),
        'movieCats': movieCats.map((e) => e.toJson()).toList(),
        'movies': movies.map((e) => e.toJson()).toList(),
        'seriesCats': seriesCats.map((e) => e.toJson()).toList(),
        'series': series.map((e) => e.toJson()).toList(),
        'epg': epgUrl,
        'updated': updated.millisecondsSinceEpoch,
        'expiry': expiry?.millisecondsSinceEpoch,
        'maxCon': maxConnections,
      };

  static Catalog fromJson(Map<String, dynamic> j) {
    List<T> l<T>(String k, T Function(Map<String, dynamic>) f) =>
        ((j[k] as List?) ?? const []).map((e) => f(e as Map<String, dynamic>)).toList();
    return Catalog()
      ..liveCats = l('liveCats', Category.fromJson)
      ..live = l('live', Channel.fromJson)
      ..movieCats = l('movieCats', Category.fromJson)
      ..movies = l('movies', Movie.fromJson)
      ..seriesCats = l('seriesCats', Category.fromJson)
      ..series = l('series', Series.fromJson)
      ..epgUrl = (j['epg'] ?? '') as String
      ..updated = DateTime.fromMillisecondsSinceEpoch((j['updated'] ?? 0) as int)
      ..expiry = j['expiry'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['expiry'] as int)
      ..maxConnections = j['maxCon'] as int?;
  }
}

class EpgItem {
  const EpgItem({required this.title, required this.start, required this.end, this.desc = '', this.sub = ''});
  final String title;
  final DateTime start;
  final DateTime end;
  final String desc;

  /// XMLTV <sub-title>: often the fixture line ("Al Hilal v Al Nassr").
  final String sub;

  double get progress {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (DateTime.now().difference(start).inSeconds / total).clamp(0.0, 1.0);
  }
}

/// What the player is asked to play.
sealed class PlayItem {
  const PlayItem();
}

class PlayLive extends PlayItem {
  const PlayLive(this.channel, this.list);
  final Channel channel;
  final List<Channel> list;
}

class PlayMovie extends PlayItem {
  const PlayMovie(this.movie);
  final Movie movie;
}

class PlayEpisode extends PlayItem {
  const PlayEpisode(this.episode, this.series, this.list, {this.all});
  final Episode episode;
  final Series series;
  final List<Episode> list;
  /// Every episode of the series (all seasons), to find the next one after the last of a season.
  final List<Episode>? all;
}

/// FNV-1a: the same id on every launch.
String stableId(String s) {
  var h = 0xcbf29ce484222325; // 64-bit ints wrap on overflow, like Swift's &*
  for (final b in utf8.encode(s)) {
    h = (h ^ b) * 0x100000001b3;
  }
  return BigInt.from(h).toUnsigned(64).toRadixString(36);
}
