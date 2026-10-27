import Foundation

enum AccountKind: String, Codable, CaseIterable {
    case xtream, m3u
}

/// An IPTV subscription: Xtream Codes (server + username + password) or an M3U link.
struct Account: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var kind: AccountKind
    /// Xtream: server base URL (http://host:port). M3U: the playlist URL.
    var server: String
    var username: String = ""
    var password: String = ""
    /// Optional XMLTV guide URL (M3U accounts).
    var epgURL: String = ""

    /// Turns what the user typed into a clean account. An M3U "get.php?username=…&password=…"
    /// link is really an Xtream account, so it becomes one (gets movies, series and guide).
    static func make(name: String, kind: AccountKind, server: String, username: String, password: String, epg: String) -> Account? {
        var url = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        if !url.lowercased().hasPrefix("http") { url = "http://" + url }
        if let comps = URLComponents(string: url),
           comps.path.lowercased().hasSuffix("get.php"),
           let u = comps.queryItems?.first(where: { $0.name == "username" })?.value,
           let p = comps.queryItems?.first(where: { $0.name == "password" })?.value {
            var base = comps
            base.path = ""; base.query = nil
            return Account(name: name.isEmpty ? (comps.host ?? "اشتراك") : name, kind: .xtream,
                           server: base.string ?? url, username: u, password: p, epgURL: epg)
        }
        if kind == .xtream {
            while url.hasSuffix("/") { url.removeLast() }
            guard !username.isEmpty, !password.isEmpty else { return nil }
            let host = URLComponents(string: url)?.host ?? "اشتراك"
            return Account(name: name.isEmpty ? host : name, kind: .xtream, server: url,
                           username: username.trimmingCharacters(in: .whitespaces),
                           password: password.trimmingCharacters(in: .whitespaces), epgURL: epg)
        }
        let host = URLComponents(string: url)?.host ?? "قائمة M3U"
        return Account(name: name.isEmpty ? host : name, kind: .m3u, server: url, epgURL: epg)
    }
}

/// Live subscription status (Xtream), fetched every time the app opens.
struct AccountInfo: Equatable {
    var expiry: Date?
    var maxConnections: Int?
    var activeConnections: Int?
    var status: String?
}

struct Category: Codable, Identifiable, Hashable {
    let id: String
    let name: String
}

struct Channel: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let logo: String?
    let categoryId: String
    let url: String
    let epgId: String?
    let number: Int
    /// Xtream stream id (for the short guide).
    let streamId: Int?
}

struct Movie: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let poster: String?
    let categoryId: String
    let url: String
    let rating: String?
    let streamId: Int?
}

struct Series: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let poster: String?
    let categoryId: String
    let plot: String?
    let rating: String?
    let seriesId: Int?
    /// M3U series come with their episodes; Xtream ones are loaded on demand.
    let episodes: [Episode]?
}

struct Episode: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let season: Int
    let number: Int
    let url: String
    let plot: String?
    let image: String?
}

struct Catalog: Codable {
    var liveCats: [Category] = []
    var live: [Channel] = []
    var movieCats: [Category] = []
    var movies: [Movie] = []
    var seriesCats: [Category] = []
    var series: [Series] = []
    var epgURL: String = ""
    var updated: Date = .distantPast
    // Subscription (Xtream): when it ends and how many streams may run at once.
    var expiry: Date? = nil
    var maxConnections: Int? = nil

    var isEmpty: Bool { live.isEmpty && movies.isEmpty && series.isEmpty }
}

struct EPGItem: Codable, Hashable {
    let title: String
    let start: Date
    let end: Date
    let desc: String
    /// XMLTV sub-title (often "Home v Away" under a generic title). Empty when the guide has none.
    var sub: String = ""

    var progress: Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, Date().timeIntervalSince(start) / total))
    }
}

/// What the player is asked to play.
enum PlayItem: Identifiable {
    case live(Channel, list: [Channel])
    case movie(Movie)
    case episode(Episode, series: Series, list: [Episode])

    var id: String {
        switch self {
        case .live(let c, _): return "live-" + c.id
        case .movie(let m): return "movie-" + m.id
        case .episode(let e, _, _): return "ep-" + e.id
        }
    }
}

enum Fmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar")
        f.dateFormat = "h:mm a"
        return f
    }()

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let s = Int(seconds), h = s / 3600, m = s % 3600 / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
