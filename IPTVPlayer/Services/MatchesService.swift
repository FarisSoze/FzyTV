import Foundation

struct Team: Hashable {
    let name: String
    let logo: String?
    let score: String?
    /// ESPN short name ("Hilal"), another way the guide may write the team.
    var short: String? = nil
    /// ESPN team id: what "followed clubs" stores (same as Windows).
    var id: String? = nil
}

struct Match: Identifiable, Hashable {
    let id: String
    let league: String
    let leagueSlug: String
    let date: Date
    let state: State           // pre / in / post
    let clock: String          // "65'" while live
    let home: Team
    let away: Team
    let broadcasts: [String]
    var leagueLogo: String? = nil

    /// Who shows it in Saudi Arabia / MENA (ESPN only lists US channels).
    var regional: String? { MatchesService.regionalBroadcaster(leagueSlug) }

    enum State: String { case pre, live, post }
}

/// Top matches now / in the next two days (ESPN public scoreboard, no key needed).
final class MatchesService: ObservableObject {
    static let shared = MatchesService()

    @Published private(set) var top: [Match] = []
    /// Every match now / in the next two days, live first, then by kick-off.
    @Published private(set) var all: [Match] = []
    @Published private(set) var loading = false
    private var lastLoad = Date.distantPast

    /// Leagues in order of importance for the home screen.
    static let leagues: [(slug: String, name: String, weight: Int)] = [
        ("ksa.1", "دوري روشن السعودي", 100),
        ("uefa.champions", "دوري أبطال أوروبا", 95),
        ("afc.champions", "دوري أبطال آسيا للنخبة", 85),
        ("eng.1", "الدوري الإنجليزي", 80),
        ("esp.1", "الدوري الإسباني", 78),
        ("ksa.kings.cup", "كأس خادم الحرمين", 75),
        ("ita.1", "الدوري الإيطالي", 60),
        ("ger.1", "الدوري الألماني", 58),
        ("fra.1", "الدوري الفرنسي", 55),
        ("uefa.europa", "الدوري الأوروبي", 50),
        ("fifa.world", "كأس العالم", 120),
        ("fifa.worldq.afc", "تصفيات كأس العالم - آسيا", 70),
    ]

    /// Clubs that make a match "big" (English name fragment → Arabic name).
    static let clubs: [String: (ar: String, boost: Int)] = [
        "Al Hilal": ("الهلال", 40), "Al Nassr": ("النصر", 40), "Al Ittihad": ("الاتحاد", 35), "Al Ahli": ("الأهلي", 33),
        "Al Shabab": ("الشباب", 15), "Al Ettifaq": ("الاتفاق", 15), "Al Taawoun": ("التعاون", 12), "Al Qadsiah": ("القادسية", 12),
        "Al Fateh": ("الفتح", 8), "Al Fayha": ("الفيحاء", 8), "Al Khaleej": ("الخليج", 8), "Al Riyadh": ("الرياض", 6),
        "Damac": ("ضمك", 6), "Al Okhdood": ("الأخدود", 6), "Al Kholood": ("الخلود", 6), "Al Wehda": ("الوحدة", 6),
        "Al Orobah": ("العروبة", 6), "Al Raed": ("الرائد", 6), "Al Feiha": ("الفيحاء", 8), "Abha": ("أبها", 5),
        "Al Faisaly": ("الفيصلي", 5), "Al Najma": ("النجمة", 5), "Al Hazem": ("الحزم", 5), "Neom": ("نيوم", 8),
        "Real Madrid": ("ريال مدريد", 38), "Barcelona": ("برشلونة", 38), "Atletico Madrid": ("أتلتيكو مدريد", 18),
        "Manchester City": ("مانشستر سيتي", 30), "Liverpool": ("ليفربول", 30), "Arsenal": ("آرسنال", 26),
        "Manchester United": ("مانشستر يونايتد", 26), "Chelsea": ("تشيلسي", 22), "Tottenham": ("توتنهام", 15),
        "Bayern Munich": ("بايرن ميونخ", 28), "Borussia Dortmund": ("بوروسيا دورتموند", 15),
        "Paris Saint-Germain": ("باريس سان جيرمان", 26), "Internazionale": ("إنتر ميلان", 20), "Inter Milan": ("إنتر ميلان", 20),
        "Juventus": ("يوفنتوس", 20), "AC Milan": ("ميلان", 18), "Napoli": ("نابولي", 12),
        "Al Ain": ("العين", 12), "Al Sadd": ("السد", 12), "Saudi Arabia": ("السعودية", 45),
    ]

    /// Rights holders in Saudi Arabia / MENA, by competition.
    static func regionalBroadcaster(_ slug: String) -> String? {
        switch slug {
        case "ksa.1", "ksa.kings.cup", "afc.champions": return "SSC / Thmanyah"
        case "eng.1", "esp.1", "fra.1", "uefa.champions", "uefa.europa", "fifa.world": return "beIN SPORTS"
        default: return nil
        }
    }

    /// The matches of the competitions and clubs the viewer follows (Windows: MatchesService.followed), live first.
    func followed(_ s: AppStore.Settings) -> [Match] {
        if Demo.on { return all }
        return all.filter { m in
            s.competitionModes[m.leagueSlug] == "all" ||
            s.followedClubs.contains(m.home.id ?? m.home.name) ||
            s.followedClubs.contains(m.away.id ?? m.away.name)
        }
    }

    /// Whole name first, then a name that starts with the key ("Al Hilal SFC").
    /// Never a match in the middle: "Shabab Al Ahli" is not "Al Ahli".
    private static func lookup<V>(_ map: [String: V], _ name: String) -> V? {
        if let hit = map[name] { return hit }
        return map.first(where: { name.hasPrefix($0.key + " ") })?.value
    }

    static func arabic(_ name: String) -> String {
        clubArabicNames[name] ?? lookup(clubs, name)?.ar ?? lookup(clubArabicNames, name) ?? name
    }

    private static func boost(_ name: String) -> Int {
        lookup(clubs, name)?.boost ?? 0
    }

    /// Factory reset: forget the loaded matches (they load again on the next home visit).
    func clear() {
        top = []
        all = []
        lastLoad = .distantPast
    }

    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastLoad) > 600 else { return }
        lastLoad = Date()
        loading = true
        Task.detached(priority: .utility) {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(identifier: "America/New_York")   // ESPN days are US Eastern
            fmt.dateFormat = "yyyyMMdd"
            let days = (-1...2).map { fmt.string(from: Date().addingTimeInterval(Double($0) * 86400)) }

            var all: [Match] = []
            await withTaskGroup(of: [Match].self) { group in
                for l in Self.leagues {
                    for d in days {
                        group.addTask { await Self.fetch(league: l.slug, name: l.name, day: d) }
                    }
                }
                for await list in group { all.append(contentsOf: list) }
            }

            let now = Date()
            let horizon = now.addingTimeInterval(48 * 3600)
            var seen = Set<String>()
            let candidates = all.filter { m in
                guard seen.insert(m.id).inserted else { return false }
                switch m.state {
                case .live: return true
                case .pre: return m.date > now.addingTimeInterval(-3 * 3600) && m.date < horizon
                case .post: return false
                }
            }
            func score(_ m: Match) -> Int {
                let league = Self.leagues.first { $0.slug == m.leagueSlug }?.weight ?? 30
                let clubs = Self.boost(m.home.name) + Self.boost(m.away.name)
                let live = m.state == .live ? 1000 : 0
                let soon = max(0, 40 - Int(m.date.timeIntervalSince(now) / 3600))   // sooner = a bit higher
                return live + league + clubs + soon
            }
            let ranked = candidates.sorted { score($0) > score($1) }
            func byTime(_ l: [Match]) -> [Match] {
                l.sorted { ($0.state == .live ? 0 : 1, $0.date) < ($1.state == .live ? 0 : 1, $1.date) }
            }
            let picked = byTime(Array(ranked.prefix(4)))
            let more = byTime(ranked)
            await MainActor.run {
                self.top = picked
                self.all = more
                self.loading = false
            }
        }
    }

    private static func fetch(league: String, name: String, day: String) async -> [Match] {
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/soccer/\(league)/scoreboard?dates=\(day)"),
              let obj = try? await Net.json(url) as? [String: Any],
              let events = obj["events"] as? [[String: Any]] else { return [] }
        let leagueLogo = ((obj["leagues"] as? [[String: Any]])?.first?["logos"] as? [[String: Any]])?.first?.s("href")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let isoShort = ISO8601DateFormatter()
        isoShort.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone]
        return events.compactMap { e in
            guard let id = e.s("id"), let ds = e.s("date"),
                  // ESPN dates often have no seconds ("2026-10-27T12:40Z").
                  let date = iso.date(from: ds) ?? iso.date(from: ds.replacingOccurrences(of: "Z", with: ":00Z")) ?? isoShort.date(from: ds),
                  let comp = (e["competitions"] as? [[String: Any]])?.first,
                  let teams = comp["competitors"] as? [[String: Any]], teams.count == 2 else { return nil }
            let status = (e["status"] as? [String: Any])
            let type = status?["type"] as? [String: Any]
            let stateRaw = type?.s("state") ?? "pre"
            let state: Match.State = stateRaw == "in" ? .live : stateRaw == "post" ? .post : .pre
            func team(_ t: [String: Any]) -> Team {
                let info = t["team"] as? [String: Any] ?? [:]
                return Team(name: info.s("displayName") ?? "?", logo: info.s("logo"), score: state == .pre ? nil : t.s("score"),
                            short: info.s("shortDisplayName"), id: info.s("id"))
            }
            let home = teams.first { $0.s("homeAway") == "home" } ?? teams[0]
            let away = teams.first { $0.s("homeAway") == "away" } ?? teams[1]
            let tv = (comp["broadcasts"] as? [[String: Any]] ?? []).flatMap { ($0["names"] as? [String]) ?? [] }
            return Match(id: id, league: name, leagueSlug: league, date: date, state: state,
                         clock: status?.s("displayClock") ?? "", home: team(home), away: team(away), broadcasts: tv, leagueLogo: leagueLogo)
        }
    }
}
