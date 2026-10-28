import Foundation

/// Small user state saved on the Apple TV: accounts, favorites, resume points, settings.
/// (tvOS gives apps only ~500 KB of guaranteed storage, so big lists live in the cache instead.)
final class AppStore: ObservableObject {
    static let shared = AppStore()

    struct Settings: Codable, Equatable {
        var showStats = false            // stream info panel always on
        var liveFormat = "ts"            // "ts" (fastest) or "m3u8"
        var bufferMs = 1000              // network caching
        var autoplayNext = true
        var seekStep = 10                      // seconds per skip (double tap, ±buttons, remote left / right): 5, 10, 15 or 30
        var probeQuality = true          // read a second of a focused channel to show "4K · 50"
        var userName = ""                // shown after the greeting on home
        var askedName = false            // first-launch name question done
        var matchPicks: [String: String] = [:] // competition (ESPN league slug) -> channel id chosen last time
        var askedFollows = false               // first-launch "what do you follow" done
        var competitionModes: [String: String] = [:] // ESPN league slug -> "all" or "clubs"; missing = not followed
        var followedClubs: Set<String> = []    // ESPN team ids (same keys as Windows, so backups move across)
        var volume = 100                       // used on Windows only; kept so a Windows backup survives a round trip
        var theme = "orange"                   // color theme id: orange, navy, emerald, purple (same as Flutter)
        var introMarks: [String: IntroMark] = [:] // series id -> intro start/end in seconds (same key on every platform)

        /// Known theme id, or "orange" for a missing or unknown one.
        static func themeId(_ raw: String?) -> String {
            guard let r = raw, ["orange", "navy", "emerald", "purple"].contains(r) else { return "orange" }
            return r
        }

        static let seekSteps = [5, 10, 15, 30]
        /// Known seek step, or 10 for a missing or unknown one.
        static func seekStepValue(_ raw: Int?) -> Int {
            guard let r = raw, seekSteps.contains(r) else { return 10 }
            return r
        }

        private enum LegacyKeys: String, CodingKey { case followedLeagues, onlyMyClubs }

        init() {}
        // Missing keys (older backups / versions) fall back to defaults instead of failing.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showStats = (try? c.decode(Bool.self, forKey: .showStats)) ?? false
            liveFormat = (try? c.decode(String.self, forKey: .liveFormat)) ?? "ts"
            bufferMs = (try? c.decode(Int.self, forKey: .bufferMs)) ?? 1000
            autoplayNext = (try? c.decode(Bool.self, forKey: .autoplayNext)) ?? true
            seekStep = Self.seekStepValue(try? c.decode(Int.self, forKey: .seekStep))
            probeQuality = (try? c.decode(Bool.self, forKey: .probeQuality)) ?? true
            userName = (try? c.decode(String.self, forKey: .userName)) ?? ""
            askedName = (try? c.decode(Bool.self, forKey: .askedName)) ?? false
            matchPicks = (try? c.decode([String: String].self, forKey: .matchPicks)) ?? [:]
            askedFollows = (try? c.decode(Bool.self, forKey: .askedFollows)) ?? false
            competitionModes = ((try? c.decode([String: String].self, forKey: .competitionModes)) ?? [:])
                .filter { $0.value == "all" || $0.value == "clubs" }
            followedClubs = (try? c.decode(Set<String>.self, forKey: .followedClubs)) ?? []
            volume = (try? c.decode(Int.self, forKey: .volume)) ?? 100
            theme = Self.themeId(try? c.decode(String.self, forKey: .theme))
            introMarks = ((try? c.decode([String: IntroMark].self, forKey: .introMarks)) ?? [:]).filter { $0.value.isValid }
            // An earlier Windows build kept one mode for every followed competition.
            if !c.contains(.competitionModes), let old = try? decoder.container(keyedBy: LegacyKeys.self),
               let slugs = try? old.decode([String].self, forKey: .followedLeagues) {
                let mode = ((try? old.decode(Bool.self, forKey: .onlyMyClubs)) ?? false) ? "clubs" : "all"
                competitionModes = Dictionary(slugs.map { ($0, mode) }, uniquingKeysWith: { a, _ in a })
            }
        }
    }

    @Published var accounts: [Account] = [] { didSet { save() } }
    @Published var activeId: String? { didSet { save() } }
    @Published var favorites: [String] = [] { didSet { favSet = Set(favorites); save() } }     // keys: "<account>|<kind>|<id>"
    private(set) var favSet = Set<String>()   // instant lookups for long channel lists
    @Published var resume: [String: Double] = [:] { didSet { save() } }
    @Published var recents: [String] = [] { didSet { save() } }       // live channel ids, newest first
    @Published var settings = Settings() { didSet { save() } }

    private let key = "iptv.state.v1"
    private var loading = false

    private struct Snapshot: Codable {
        var accounts: [Account]
        var activeId: String?
        var favorites: [String]
        var resume: [String: Double]
        var recents: [String]
        var settings: Settings

        init(accounts: [Account], activeId: String?, favorites: [String], resume: [String: Double],
             recents: [String], settings: Settings) {
            self.accounts = accounts; self.activeId = activeId; self.favorites = favorites
            self.resume = resume; self.recents = recents; self.settings = settings
        }

        // Like Windows: a missing list is empty, but a value of the wrong type fails the whole file.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            accounts = try c.decode([Account].self, forKey: .accounts)
            activeId = try c.decodeIfPresent(String.self, forKey: .activeId)
            favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
            resume = try c.decodeIfPresent([String: Double].self, forKey: .resume) ?? [:]
            recents = try c.decodeIfPresent([String].self, forKey: .recents) ?? []
            settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
        }
    }

    private init() {
        loading = true
        if let data = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            apply(s)
        }
        loading = false
    }

    var active: Account? {
        accounts.first(where: { $0.id == activeId }) ?? accounts.first
    }

    // MARK: Favorites / resume
    func favKey(_ kind: String, _ id: String) -> String { "\(active?.id ?? "")|\(kind)|\(id)" }
    func isFav(_ kind: String, _ id: String) -> Bool { favSet.contains(favKey(kind, id)) }
    func toggleFav(_ kind: String, _ id: String) {
        let k = favKey(kind, id)
        if let i = favorites.firstIndex(of: k) { favorites.remove(at: i) } else { favorites.insert(k, at: 0) }
    }

    func resumeKey(_ id: String) -> String { "\(active?.id ?? "")|\(id)" }
    func resumeTime(_ id: String) -> Double { resume[resumeKey(id)] ?? 0 }
    func setResume(_ id: String, _ t: Double) {
        let k = resumeKey(id)
        if t <= 0 { resume[k] = nil } else { resume[k] = t }
        if resume.count > 400 { resume = Dictionary(uniqueKeysWithValues: resume.suffix(300).map { ($0.key, $0.value) }) }
    }

    func addRecent(_ channelId: String) {
        var r = recents.filter { $0 != channelId }
        r.insert(channelId, at: 0)
        recents = Array(r.prefix(30))
    }

    // MARK: Accounts
    func add(_ account: Account) {
        if let i = accounts.firstIndex(where: { $0.server == account.server && $0.username == account.username }) {
            accounts[i] = Account(id: accounts[i].id, name: account.name, kind: account.kind, server: account.server,
                                  username: account.username, password: account.password, epgURL: account.epgURL)
            activeId = accounts[i].id
        } else {
            accounts.append(account)
            activeId = account.id
        }
    }

    func remove(_ id: String) {
        accounts.removeAll { $0.id == id }
        favorites.removeAll { $0.hasPrefix(id + "|") }
        if activeId == id { activeId = accounts.first?.id }
    }

    // MARK: Backup (exported to the phone, so a reinstall with a new certificate loses nothing)
    /// Backup version 2: the same keys and values as the Windows backup (desktop/lib/services/store.dart),
    /// so a backup made on one platform restores on the other.
    static let backupVersion = 2

    func exportJSON() -> Data {
        let s = Snapshot(accounts: accounts, activeId: activeId, favorites: favorites,
                         resume: resume, recents: recents, settings: settings)
        guard let data = try? JSONEncoder().encode(s),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Data("{}".utf8) }
        json["backupVersion"] = Self.backupVersion
        json["theme"] = settings.theme          // top level too, like the Flutter backup (settings.theme also written)
        json["watchProgress"] = WatchProgress.shared.exportPortable()
        return (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
    }

    /// Restores a backup (version 1 or 2, Apple or Windows). Everything is checked before anything changes:
    /// a broken file returns false and leaves the app as it was. Settings missing from the file keep their
    /// current values; Continue watching is replaced only when the file has it.
    @discardableResult
    func importJSON(_ data: Data) -> Bool {
        guard var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["accounts"] is [Any] else { return false }
        if let v = json["backupVersion"], !(v is NSNull) {
            guard let n = v as? NSNumber, !isBool(n), n.doubleValue == n.doubleValue.rounded(), n.intValue >= 1 else { return false }
        }
        var progress: WatchProgress.Portable?
        if let raw = json["watchProgress"], !(raw is NSNull) {
            guard let p = WatchProgress.decodePortable(raw) else { return false }
            progress = p
        }
        let fileTheme = (json["theme"] as? String) ?? ((json["settings"] as? [String: Any])?["theme"] as? String)
        if let raw = json["settings"], !(raw is NSNull) {
            guard var incoming = raw as? [String: Any] else { return false }
            if !incoming.keys.contains("competitionModes") && incoming.keys.contains("followedLeagues") {
                // Old Windows file: let the decoder convert followedLeagues instead of keeping today's modes.
                var current = currentSettingsJSON()
                current["competitionModes"] = nil
                incoming = current.merging(incoming) { _, new in new }
            } else {
                incoming = currentSettingsJSON().merging(incoming) { _, new in new }
            }
            json["settings"] = incoming
        } else {
            json["settings"] = currentSettingsJSON()
        }
        // Theme: top-level "theme" (Flutter backup) wins, then settings.theme; a file without either restores orange.
        if var st = json["settings"] as? [String: Any] {
            st["theme"] = Settings.themeId(fileTheme)
            json["settings"] = st
        }
        json.removeValue(forKey: "theme")
        json.removeValue(forKey: "watchProgress")
        guard JSONSerialization.isValidJSONObject(json),
              let clean = try? JSONSerialization.data(withJSONObject: json),
              let s = try? JSONDecoder().decode(Snapshot.self, from: clean) else { return false }
        loading = true
        apply(s)
        loading = false
        if let p = progress { WatchProgress.shared.restorePortable(p) }
        save()
        return true
    }

    private func currentSettingsJSON() -> [String: Any] {
        guard let d = try? JSONEncoder().encode(settings),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
        return j
    }

    private func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    /// Factory reset of the saved state (see FactoryReset for the caches and services).
    /// No account and default settings, so the app shows the first-run screens again.
    func eraseAllData() {
        loading = true
        accounts = []; activeId = nil; favorites = []; favSet = []
        resume = [:]; recents = []; settings = Settings()
        loading = false
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func apply(_ s: Snapshot) {
        accounts = s.accounts
        activeId = s.activeId
        favorites = s.favorites
        favSet = Set(s.favorites)
        resume = s.resume
        recents = s.recents
        settings = s.settings
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(accounts: accounts, activeId: activeId, favorites: favorites,
                         resume: resume, recents: recents, settings: settings)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
    }
}
