import Foundation

/// "What do you follow": the competitions in the picker, the club catalog and the follow rules.
/// Port of the Windows follow_catalog.dart + clubs.dart. Settings keys match Windows, so backups move between platforms:
/// competitionModes (league slug -> "all" | "clubs"), followedClubs (ESPN team ids), askedFollows.

/// One competition in the picker.
struct FollowCompetition: Identifiable, Hashable {
    let slug: String
    let arabic: String
    let english: String
    var short: String? = nil
    /// ESPN league logo id (a.espncdn.com/i/leaguelogos/soccer/500/<id>.png).
    var logoId: Int? = nil
    /// Bundled logo (used when ESPN's is unreadable on the dark cards).
    var asset: String? = nil
    /// No usable logo anywhere: draw a trophy badge.
    var badge = false
    var cup = false
    /// National-team competition: its teams are not clubs and never show in the club picker.
    var national = false

    var id: String { slug }
    var logo: String? { logoId.map { "https://a.espncdn.com/i/leaguelogos/soccer/500/\($0).png" } }
    var shortName: String { short ?? arabic }
}

/// Picker order: the main leagues, then cups and continental competitions.
let followCompetitions: [FollowCompetition] = [
    FollowCompetition(slug: "ksa.1", arabic: "دوري روشن السعودي", english: "Saudi Pro League", short: "روشن", asset: "league-roshn.png"),
    FollowCompetition(slug: "eng.1", arabic: "الدوري الإنجليزي", english: "Premier League", short: "الإنجليزي", logoId: 23),
    FollowCompetition(slug: "esp.1", arabic: "الدوري الإسباني", english: "La Liga", short: "الإسباني", logoId: 15),
    FollowCompetition(slug: "ita.1", arabic: "الدوري الإيطالي", english: "Serie A", short: "الإيطالي", logoId: 12),
    FollowCompetition(slug: "fra.1", arabic: "الدوري الفرنسي", english: "Ligue 1", short: "الفرنسي", logoId: 9),
    FollowCompetition(slug: "ger.1", arabic: "الدوري الألماني", english: "Bundesliga", short: "الألماني", logoId: 10),
    FollowCompetition(slug: "ksa.kings.cup", arabic: "كأس الملك", english: "King’s Cup", badge: true, cup: true),
    FollowCompetition(slug: "afc.champions", arabic: "دوري أبطال آسيا", english: "AFC Champions League", short: "أبطال آسيا", logoId: 2200, cup: true),
    FollowCompetition(slug: "uefa.champions", arabic: "دوري أبطال أوروبا", english: "UEFA Champions League", short: "أبطال أوروبا", logoId: 2, cup: true),
    FollowCompetition(slug: "uefa.europa", arabic: "الدوري الأوروبي", english: "Europa League", short: "الأوروبي", logoId: 2310, cup: true),
    FollowCompetition(slug: "fifa.world", arabic: "كأس العالم", english: "World Cup", logoId: 4, cup: true, national: true),
    FollowCompetition(slug: "fifa.worldq.afc", arabic: "تصفيات كأس العالم - آسيا", english: "World Cup Qualifiers Asia", short: "تصفيات آسيا", logoId: 62, cup: true, national: true),
]

/// National-team competitions (World Cup, qualifiers): their teams are countries, not clubs.
func isNationalCompetition(_ slug: String) -> Bool { slug.hasPrefix("fifa.") }

// MARK: - Clubs

struct ClubOption: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    var logo: String?
    var leagues: Set<String>

    var arabic: String { MatchesService.arabic(name) }

    init(id: String, name: String, logo: String? = nil, leagues: Set<String>) {
        self.id = id; self.name = name; self.logo = logo; self.leagues = leagues
    }

    private enum CodingKeys: String, CodingKey { case id, name, logo, leagues }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        logo = try? c.decode(String.self, forKey: .logo)
        leagues = Set((try? c.decode([String].self, forKey: .leagues)) ?? [])
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(logo, forKey: .logo)
        try c.encode(leagues.sorted(), forKey: .leagues)
    }
}

/// Local search over the cached club catalog, Arabic or English, spelling folded. Selected competitions rank first.
func searchClubs(_ clubs: [ClubOption], _ query: String, selected: Set<String>) -> [ClubOption] {
    let words = foldedWords(fold(query))
    let found = clubs.filter { club in
        let text = fold("\(club.name) \(club.arabic)")
        return words.allSatisfy { text.contains($0) }
    }
    return found.sorted { a, b in
        let sa = a.leagues.contains(where: selected.contains) ? 0 : 1
        let sb = b.leagues.contains(where: selected.contains) ? 0 : 1
        if sa != sb { return sa < sb }
        return a.arabic < b.arabic
    }
}

/// Clubs that play in `slug`, biggest first, then by Arabic name.
func clubsIn(_ slug: String, _ clubs: [ClubOption]) -> [ClubOption] {
    func boost(_ c: ClubOption) -> Int { MatchesService.clubs[c.name]?.boost ?? 0 }
    return clubs.filter { $0.leagues.contains(slug) }.sorted { a, b in
        let ba = boost(a), bb = boost(b)
        return ba != bb ? ba > bb : a.arabic < b.arabic
    }
}

/// How many followed clubs play in `slug`.
func followedIn(_ slug: String, _ followed: Set<String>, _ clubs: [ClubOption]) -> Int {
    clubs.filter { $0.leagues.contains(slug) && followed.contains($0.id) }.count
}

/// Keeps every competition not followed in full in step with the clubs:
/// "clubs" when at least one followed club plays there, otherwise not followed.
func syncModes(_ modes: inout [String: String], _ followed: Set<String>, _ clubs: [ClubOption]) {
    let slugs = Set(modes.keys).union(clubs.flatMap { $0.leagues })
    for slug in slugs where modes[slug] != "all" {
        if followedIn(slug, followed, clubs) > 0 { modes[slug] = "clubs" } else { modes[slug] = nil }
    }
}

/// Tap on a competition card: follow it in full, or drop back to "only my clubs" / not followed.
func toggleWhole(_ slug: String, _ modes: inout [String: String], _ followed: Set<String>, _ clubs: [ClubOption]) {
    modes[slug] = modes[slug] == "all" ? nil : "all"
    syncModes(&modes, followed, clubs)
}

/// Pick or drop one club. Picking it inside a league panel makes that league "only my clubs".
func toggleClub(_ id: String, _ modes: inout [String: String], _ followed: inout Set<String>, _ clubs: [ClubOption], inLeague: String? = nil) {
    if followed.remove(id) == nil {
        followed.insert(id)
        if let l = inLeague, modes[l] == "all" { modes[l] = nil }
    }
    syncModes(&modes, followed, clubs)
}

func clubCount(_ n: Int) -> String { n == 1 ? "نادي واحد" : n == 2 ? "ناديين" : "\(n) أندية" }

/// "دوري روشن كامل · 2 أندية من الإنجليزي"
func followSummary(_ modes: [String: String], _ followed: Set<String>, _ clubs: [ClubOption]) -> String {
    var parts: [String] = []
    var counted = Set<String>()
    for c in followCompetitions {
        if modes[c.slug] == "all" {
            parts.append("\(c.slug == "ksa.1" ? "دوري روشن" : c.arabic) كامل")
        } else if !c.cup {
            let ids = Set(clubs.filter { $0.leagues.contains(c.slug) && followed.contains($0.id) }.map(\.id)).subtracting(counted)
            if !ids.isEmpty { parts.append("\(clubCount(ids.count)) من \(c.shortName)") }
            counted.formUnion(ids)
        }
    }
    let rest = followed.subtracting(counted).count
    if rest > 0 { parts.append(counted.isEmpty ? clubCount(rest) : "\(clubCount(rest)) أخرى") }
    return parts.isEmpty ? "ما اخترت شي بعد" : parts.joined(separator: " · ")
}

// MARK: - Catalog (ESPN teams, cached a week)

final class ClubCatalog: ObservableObject {
    static let shared = ClubCatalog()

    @Published private(set) var clubs: [ClubOption] = []
    @Published private(set) var loading = false
    private var running = false
    private var generation = 0

    private struct Cache: Codable {
        var savedAt: String
        var clubs: [ClubOption]
    }

    private var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("espn-clubs.json")
    }

    /// Cached clubs at once; fetched from ESPN when the cache is missing or older than 7 days.
    func load(selected: Set<String>) {
        guard !running else { return }
        running = true
        let gen = generation
        var saved: Date?
        if let data = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: data) {
            saved = ISO8601DateFormatter.flexible(c.savedAt)
            clubs = Self.withoutNationalTeams(c.clubs)
        }
        if let s = saved, !clubs.isEmpty, Date().timeIntervalSince(s) < 7 * 86400 { running = false; return }

        loading = true
        let slugs = selected.union(MatchesService.leagues.map(\.slug)).filter { !isNationalCompetition($0) }
        let old = clubs
        let url = cacheURL
        Task.detached(priority: .utility) {
            var fetched: [ClubOption] = []
            await withTaskGroup(of: [ClubOption].self) { group in
                for s in slugs { group.addTask { await Self.fetchLeague(s) } }
                for await list in group { fetched.append(contentsOf: list) }
            }
            var merged = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for club in fetched {
                let prev = merged[club.id]
                merged[club.id] = ClubOption(id: club.id, name: club.name, logo: club.logo ?? prev?.logo,
                                             leagues: club.leagues.union(prev?.leagues ?? []))
            }
            let list = Array(merged.values)
            if !fetched.isEmpty, let data = try? JSONEncoder().encode(Cache(savedAt: ISO8601DateFormatter().string(from: Date()), clubs: list)) {
                try? data.write(to: url, options: .atomic)
            }
            await MainActor.run {
                guard gen == self.generation else { return }
                if !list.isEmpty { self.clubs = list }
                self.loading = false
                self.running = false
            }
        }
    }

    /// Factory reset: forget the clubs in memory (the cache file goes with the Caches folder).
    func clear() {
        generation += 1
        clubs = []
        loading = false
        running = false
        try? FileManager.default.removeItem(at: cacheURL)
    }

    /// Drops national-team competitions from every club, and the teams that only play in those (Saudi Arabia).
    static func withoutNationalTeams(_ clubs: [ClubOption]) -> [ClubOption] {
        clubs.compactMap { c in
            guard c.leagues.contains(where: { !isNationalCompetition($0) }) else { return nil }
            var k = c
            k.leagues = c.leagues.filter { !isNationalCompetition($0) }
            return k
        }
    }

    static func fetchLeague(_ slug: String) async -> [ClubOption] {
        guard !isNationalCompetition(slug),
              let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/soccer/\(slug)/teams"),
              let obj = try? await Net.json(url) as? [String: Any] else { return [] }
        var out: [ClubOption] = []
        for sport in obj["sports"] as? [[String: Any]] ?? [] {
            for league in sport["leagues"] as? [[String: Any]] ?? [] {
                for entry in league["teams"] as? [[String: Any]] ?? [] {
                    guard let team = entry["team"] as? [String: Any],
                          let id = team["id"] as? String, let name = team["displayName"] as? String else { continue }
                    let logo = (team["logos"] as? [[String: Any]])?.first?["href"] as? String
                    out.append(ClubOption(id: id, name: name, logo: logo, leagues: [slug]))
                }
            }
        }
        return out
    }
}

extension ISO8601DateFormatter {
    /// Windows writes "2026-10-27T03:48:01.184"; Apple writes "2026-10-27T03:48:01Z". Read both.
    static func flexible(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            p.dateFormat = fmt
            if let d = p.date(from: s) { return d }
        }
        return nil
    }
}
