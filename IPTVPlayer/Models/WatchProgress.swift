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

    /// The same compact JSON keys and millisecond timestamps used by Windows.
    func exportPortable() -> [String: Any] {
        let p: [String: Any] = points.mapValues { ["p": $0.p, "d": $0.d, "t": $0.t * 1000] }
        let e: [String: Any] = entries.mapValues { item in
            var value: [String: Any] = ["k": item.kind, "id": item.itemId, "n": item.name,
                "url": item.url, "pos": item.position, "dur": item.duration, "t": item.at * 1000]
            if let poster = item.poster { value["p"] = poster }
            if let ep = item.episode {
                var epValue: [String: Any] = ["id": ep.id, "t": ep.title, "s": ep.season,
                                              "n": ep.number, "url": ep.url]
                if let plot = ep.plot { epValue["plot"] = plot }
                if let image = ep.image { epValue["img"] = image }
                value["ep"] = epValue
            }
            return value
        }
        return ["points": p, "entries": e]
    }

    typealias Portable = (points: [String: Point], entries: [String: Entry])

    static func decodePortable(_ raw: Any?) -> Portable? {
        guard let raw else { return ([:], [:]) }
        guard let json = raw as? [String: Any], let pointJSON = json["points"] as? [String: Any],
              let entryJSON = json["entries"] as? [String: Any] else { return nil }
        var points: [String: Point] = [:], entries: [String: Entry] = [:]
        for (key, value) in pointJSON {
            guard let item = value as? [String: Any], let p = item["p"] as? Double,
                  let d = item["d"] as? Double, let t = item["t"] as? Double else { return nil }
            points[key] = Point(p: p, d: d, t: t / 1000)
        }
        for (key, value) in entryJSON {
            guard let item = value as? [String: Any], let kind = item["k"] as? String,
                  let id = item["id"] as? String, let name = item["n"] as? String,
                  let pos = item["pos"] as? Double, let dur = item["dur"] as? Double,
                  let t = item["t"] as? Double else { return nil }
            var episode: Episode?
            if let ep = item["ep"] as? [String: Any] {
                guard let epId = ep["id"] as? String, let title = ep["t"] as? String,
                      let season = ep["s"] as? Int, let number = ep["n"] as? Int,
                      let url = ep["url"] as? String else { return nil }
                episode = Episode(id: epId, title: title, season: season, number: number,
                                  url: url, plot: ep["plot"] as? String, image: ep["img"] as? String)
            }
            entries[key] = Entry(kind: kind, itemId: id, name: name, poster: item["p"] as? String,
                                 url: item["url"] as? String ?? "", position: pos, duration: dur,
                                 at: t / 1000, episode: episode)
        }
        return (points, entries)
    }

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
