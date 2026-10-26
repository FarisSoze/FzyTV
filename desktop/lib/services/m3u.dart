import '../core/models.dart';
import '../core/net.dart';

/// Fast M3U / M3U8 playlist parser. Entries are split into live / movies / series by the URL path
/// (/movie/, /series/) or the file type, the way most IPTV panels lay them out.
class M3UParser {
  static Future<Catalog> load(Account account) async {
    final text = await Net.text(account.server);
    final c = parse(text);
    if (account.epgUrl.isNotEmpty) c.epgUrl = account.epgUrl;
    c.updated = DateTime.now();
    return c;
  }

  static Catalog parse(String text) {
    final c = Catalog();
    final liveCats = <String, String>{}, movieCats = <String, String>{}, seriesCats = <String, String>{};
    final seriesMap = <String, ({String cat, String? poster, List<Episode> eps})>{};
    final seriesOrder = <String>[];
    String? pName;
    Map<String, String>? pAttrs;
    var number = 0;

    String catId(String name, Map<String, String> dict, List<Category> order) {
      final hit = dict[name];
      if (hit != null) return hit;
      final id = '${order.length + 1}';
      dict[name] = id;
      order.add(Category(id, name));
      return id;
    }

    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTM3U')) {
        final a = attributes(line);
        final e = a['url-tvg'] ?? a['x-tvg-url'];
        if (e != null) c.epgUrl = e.split(',').first;
        continue;
      }
      if (line.startsWith('#EXTINF')) {
        final attrs = attributes(line);
        final comma = _lastTopLevelComma(line);
        final name = comma >= 0 ? line.substring(comma + 1).trim() : '';
        pName = name.isEmpty ? (attrs['tvg-name'] ?? 'قناة') : name;
        pAttrs = attrs;
        continue;
      }
      if (line.startsWith('#')) continue;
      if (pName == null || pAttrs == null) continue;
      final name = pName, attrs = pAttrs;
      pName = null;
      pAttrs = null;
      final group = (attrs['group-title']?.isNotEmpty ?? false) ? attrs['group-title']! : 'عام';
      final logo = (attrs['tvg-logo']?.isNotEmpty ?? false) ? attrs['tvg-logo'] : null;
      final lower = line.toLowerCase();
      final id = stableId(line);

      if (lower.contains('/series/')) {
        final cid = catId(group, seriesCats, c.seriesCats);
        final (show, s, e) = splitEpisode(name);
        final key = '$cid|$show';
        if (!seriesMap.containsKey(key)) {
          seriesMap[key] = (cat: cid, poster: logo, eps: <Episode>[]);
          seriesOrder.add(key);
        }
        seriesMap[key]!.eps.add(Episode(id: id, title: name, season: s, number: e, url: line, image: logo));
      } else if (lower.contains('/movie/') || lower.endsWith('.mp4') || lower.endsWith('.mkv') || lower.endsWith('.avi')) {
        final cid = catId(group, movieCats, c.movieCats);
        c.movies.add(Movie(id: id, name: name, poster: logo, categoryId: cid, url: line));
      } else {
        final cid = catId(group, liveCats, c.liveCats);
        number++;
        c.live.add(Channel(
            id: id, name: name, logo: logo, categoryId: cid, url: line,
            epgId: (attrs['tvg-id']?.isNotEmpty ?? false) ? attrs['tvg-id'] : null,
            number: int.tryParse(attrs['tvg-chno'] ?? '') ?? number));
      }
    }

    for (final key in seriesOrder) {
      final v = seriesMap[key]!;
      final name = key.substring(key.indexOf('|') + 1);
      v.eps.sort((a, b) => a.season != b.season ? a.season.compareTo(b.season) : a.number.compareTo(b.number));
      c.series.add(Series(id: stableId(key), name: name, poster: v.poster, categoryId: v.cat, episodes: v.eps));
    }
    return c;
  }

  /// The title is after the last comma that isn't inside quotes.
  static int _lastTopLevelComma(String line) {
    var quoted = false, last = -1;
    for (var i = 0; i < line.length; i++) {
      final ch = line.codeUnitAt(i);
      if (ch == 34) quoted = !quoted;
      if (ch == 44 && !quoted) last = i;
    }
    return last;
  }

  static final _attr = RegExp(r'([A-Za-z0-9_\-]+)="([^"]*)"');

  /// key="value" pairs from an #EXTINF / #EXTM3U line.
  static Map<String, String> attributes(String line) => {for (final m in _attr.allMatches(line)) m.group(1)!.toLowerCase(): m.group(2)!};

  /// HLS attributes: KEY=VALUE,KEY="VALUE",…
  static Map<String, String> hlsAttributes(String line) {
    final colon = line.indexOf(':');
    if (colon < 0) return {};
    final out = <String, String>{};
    var key = StringBuffer(), val = StringBuffer();
    var inKey = true, quoted = false;
    for (final ch in line.substring(colon + 1).split('')) {
      if (inKey) {
        if (ch == '=') {
          inKey = false;
        } else if (ch != ',') {
          key.write(ch);
        }
      } else if (ch == '"') {
        quoted = !quoted;
      } else if (ch == ',' && !quoted) {
        out[key.toString().trim().toUpperCase()] = val.toString();
        key = StringBuffer();
        val = StringBuffer();
        inKey = true;
      } else {
        val.write(ch);
      }
    }
    if (key.isNotEmpty) out[key.toString().trim().toUpperCase()] = val.toString();
    return out;
  }

  static final _ep = RegExp(r'^(.*?)[\s\-_.]*S(\d{1,2})\s*E(\d{1,3})', caseSensitive: false);

  /// "Show Name S01 E05" -> ("Show Name", 1, 5)
  static (String, int, int) splitEpisode(String name) {
    final m = _ep.firstMatch(name);
    if (m == null) return (name, 1, 0);
    final show = m.group(1)!.trim();
    return (show.isEmpty ? name : show, int.tryParse(m.group(2)!) ?? 1, int.tryParse(m.group(3)!) ?? 0);
  }
}
