import Foundation

/// Watched to the end: over 92% played, or under 3 minutes left.
func isFinished(_ position: Double, _ duration: Double) -> Bool {
    guard duration > 0, position > 0 else { return false }
    return position >= duration * 0.92 || duration - position < 180
}

/// Played fraction 0...1 for a poster bar (0 when the length is unknown).
func progressFraction(_ position: Double, _ duration: Double) -> Double {
    guard duration > 0, position > 0 else { return 0 }
    return min(max(position / duration, 0), 1)
}

/// The episode after `current` in season/number order, or nil at the end of the series.
func nextEpisode(_ all: [Episode], after current: Episode) -> Episode? {
    let sorted = all.sorted { $0.season != $1.season ? $0.season < $1.season : $0.number < $1.number }
    guard let i = sorted.firstIndex(where: { $0.id == current.id }), i + 1 < sorted.count else { return nil }
    return sorted[i + 1]
}

/// Lengths, last-watched times and the "Continue" rows of Movies and Series.
/// Saved under its own small key (bounded, so it fits tvOS storage). Keys start with the account id.
final class WatchProgress: ObservableObject {
    static let shared = WatchProgress()

    struct Point: Codable, Equatable {
        var p: Double   // position, seconds
        var d: Double   // length, seconds
        var t: Double   // last watched, seconds since 1970
        var fraction: Double { progressFraction(p, d) }
    }

    struct Entry: Codable, Identifiable, Equatable {
        var kind: String          // "movie" | "series"
        var itemId: String        // movie id or series id
        var name: String
        var poster: String?
        var url: String           // movie stream url
        var position: Double
        var duration: Double
        var at: Double
        var episode: Episode?     // series only: the episode to play
        var id: String { kind + "-" + itemId }
        var fraction: Double { progressFraction(position, duration) }
    }

    private struct Snapshot: Codable {
        var points: [String: Point]
        var entries: [String: Entry]
    }

    @Published private(set) var points: [String: Point] = [:]
    @Published private(set) var entries: [String: Entry] = [:]
    /// Every episode of a series the app has loaded this session (all seasons), to find the next one.
    var episodesBySeries: [String: [Episode]] = [:]

    private let key = "iptv.watch.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            points = s.points
            entries = s.entries
        }
    }

    private var account: String { AppStore.shared.active?.id ?? "" }

    func point(_ key: String) -> Point? { points[account + "|" + key] }
    func fraction(_ key: String) -> Double { point(key)?.fraction ?? 0 }

    /// Newest first.
    func row(_ kind: String) -> [Entry] {
        let p = account + "|" + kind + "-"
        return entries.filter { $0.key.hasPrefix(p) }.map(\.value).sorted { $0.at > $1.at }
    }

    func remove(_ e: Entry) {
        entries[account + "|" + e.kind + "-" + e.itemId] = nil
        save()
    }

    /// Forget everything (Erase all data).
    func clear() {
        points = [:]
        entries = [:]
        episodesBySeries = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    // MARK: Backup (same keys as Windows watch_progress.dart; times there are milliseconds since 1970)

    typealias Portable = (points: [String: Point], entries: [String: Entry])

    func exportPortable() -> [String: Any] {
        let p: [String: [String: Any]] = points.mapValues { (pt: Point) -> [String: Any] in
            ["p": pt.p, "d": pt.d, "t": Int((pt.t * 1000).rounded())]
        }
        let e: [String: [String: Any]] = entries.mapValues { (item: Entry) -> [String: Any] in
            var v: [String: Any] = ["k": item.kind, "id": item.itemId, "n": item.name, "url": item.url,
                                    "pos": item.position, "dur": item.duration, "t": Int((item.at * 1000).rounded())]
            if let poster = item.poster { v["p"] = poster }
            if let ep = item.episode {
                var ej: [String: Any] = ["id": ep.id, "t": ep.title, "s": ep.season, "n": ep.number, "url": ep.url]
                if let plot = ep.plot { ej["plot"] = plot }
                if let img = ep.image { ej["img"] = img }
                v["ep"] = ej
            }
            return v
        }
        return ["points": p, "entries": e]
    }

    /// Reads the backup section like Windows does: a point with a value of the wrong type fails the file,
    /// a Continue card that can't be read is skipped, missing numbers are 0.
    static func decodePortable(_ raw: Any) -> Portable? {
        guard let json = raw as? [String: Any] else { return nil }
        var points: [String: Point] = [:], entries: [String: Entry] = [:]
        if let pj = json["points"] as? [String: Any] {
            for (k, v) in pj {
                guard let item = v as? [String: Any] else { continue }
                guard let p = number(item["p"]), let d = number(item["d"]), let t = number(item["t"]) else { return nil }
                points[k] = Point(p: p, d: d, t: t / 1000)
            }
        }
        if let ej = json["entries"] as? [String: Any] {
            for (k, v) in ej {
                guard let item = v as? [String: Any], let kind = item["k"] as? String, let id = item["id"] as? String,
                      let pos = number(item["pos"]), let dur = number(item["dur"]), let t = number(item["t"]) else { continue }
                var episode: Episode?
                if let raw = item["ep"], !(raw is NSNull) {
                    guard let ep = raw as? [String: Any], let eid = ep["id"] as? String, let title = ep["t"] as? String,
                          let s = integer(ep["s"]), let n = integer(ep["n"]), let url = ep["url"] as? String else { continue }
                    episode = Episode(id: eid, title: title, season: s, number: n, url: url,
                                      plot: ep["plot"] as? String, image: ep["img"] as? String)
                }
                entries[k] = Entry(kind: kind, itemId: id, name: item["n"] as? String ?? "", poster: item["p"] as? String,
                                   url: item["url"] as? String ?? "", position: pos, duration: dur, at: t / 1000, episode: episode)
            }
        }
        return (points, entries)
    }

    /// A JSON number (missing or null = 0); nil for any other type.
    private static func number(_ v: Any?) -> Double? {
        guard let v, !(v is NSNull) else { return 0 }
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }

    private static func integer(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == n.doubleValue.rounded() else { return nil }
        return n.intValue
    }

    /// Replaces everything with a restored backup.
    func restorePortable(_ value: Portable) {
        points = value.points
        entries = value.entries
        episodesBySeries = [:]
        save()
    }

    func recordMovie(_ m: Movie, position: Double, duration: Double) {
        guard duration > 0, position > 0 else { return }
        let now = Date().timeIntervalSince1970, k = account + "|movie-" + m.id
        points[k] = Point(p: position, d: duration, t: now)
        if isFinished(position, duration) {
            entries[k] = nil
        } else if position > 30 {
            entries[k] = Entry(kind: "movie", itemId: m.id, name: m.name, poster: m.poster, url: m.url,
                               position: position, duration: duration, at: now, episode: nil)
        }
        save()
    }

    func recordEpisode(_ e: Episode, series s: Series, list: [Episode], position: Double, duration: Double) {
        guard duration > 0, position > 0 else { return }
        let now = Date().timeIntervalSince1970, acc = account
        points[acc + "|ep-" + e.id] = Point(p: position, d: duration, t: now)
        let k = acc + "|series-" + s.id
        let slim = Episode(id: e.id, title: e.title, season: e.season, number: e.number, url: e.url, plot: nil, image: e.image)
        if isFinished(position, duration) {
            let all = episodesBySeries[s.id] ?? s.episodes ?? list
            if let n = nextEpisode(all, after: e) {
                let np = points[acc + "|ep-" + n.id]
                let keep = np.map { !isFinished($0.p, $0.d) } ?? false
                entries[k] = Entry(kind: "series", itemId: s.id, name: s.name, poster: s.poster, url: "",
                                   position: keep ? np!.p : 0, duration: keep ? np!.d : 0, at: now,
                                   episode: Episode(id: n.id, title: n.title, season: n.season, number: n.number, url: n.url, plot: nil, image: n.image))
            } else {
                entries[k] = nil
            }
        } else if position > 30 {
            entries[k] = Entry(kind: "series", itemId: s.id, name: s.name, poster: s.poster, url: "",
                               position: position, duration: duration, at: now, episode: slim)
        }
        save()
    }

    private func save() {
        if points.count > 500 {
            points = Dictionary(uniqueKeysWithValues: points.sorted { $0.value.t > $1.value.t }.prefix(400).map { ($0.key, $0.value) })
        }
        if entries.count > 80 {
            entries = Dictionary(uniqueKeysWithValues: entries.sorted { $0.value.at > $1.value.at }.prefix(60).map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(Snapshot(points: points, entries: entries)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
