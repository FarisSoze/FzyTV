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
        var probeQuality = true          // read a second of a focused channel to show "4K · 50"
        var userName = ""                // shown after the greeting on home
        var askedName = false            // first-launch name question done
        var askedFollows = false
        var competitionModes: [String: String] = [:]
        var followedClubs: [String] = []
        var volume = 100
        var matchPicks: [String: String] = [:] // competition (ESPN league slug) -> channel id chosen last time

        init() {}
        // Missing keys (older backups / versions) fall back to defaults instead of failing.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showStats = (try? c.decode(Bool.self, forKey: .showStats)) ?? false
            liveFormat = (try? c.decode(String.self, forKey: .liveFormat)) ?? "ts"
            bufferMs = (try? c.decode(Int.self, forKey: .bufferMs)) ?? 1000
            autoplayNext = (try? c.decode(Bool.self, forKey: .autoplayNext)) ?? true
            probeQuality = (try? c.decode(Bool.self, forKey: .probeQuality)) ?? true
            userName = (try? c.decode(String.self, forKey: .userName)) ?? ""
            askedName = (try? c.decode(Bool.self, forKey: .askedName)) ?? false
            askedFollows = (try? c.decode(Bool.self, forKey: .askedFollows)) ?? false
            competitionModes = (try? c.decode([String: String].self, forKey: .competitionModes)) ?? [:]
            followedClubs = (try? c.decode([String].self, forKey: .followedClubs)) ?? []
            volume = (try? c.decode(Int.self, forKey: .volume)) ?? 100
            matchPicks = (try? c.decode([String: String].self, forKey: .matchPicks)) ?? [:]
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
    func exportJSON() -> Data {
        let s = Snapshot(accounts: accounts, activeId: activeId, favorites: favorites,
                         resume: resume, recents: recents, settings: settings)
        guard let data = try? JSONEncoder().encode(s),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Data("{}".utf8) }
        json["backupVersion"] = 2
        json["watchProgress"] = WatchProgress.shared.exportPortable()
        return (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    @discardableResult
    func importJSON(_ data: Data) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (json["backupVersion"] == nil || ((json["backupVersion"] as? Int).map { (1...2).contains($0) } ?? false)),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data),
              let progress = WatchProgress.decodePortable(json["watchProgress"]) else { return false }
        loading = true
        apply(s)
        loading = false
        if json["watchProgress"] != nil { WatchProgress.shared.restorePortable(progress) }
        save()
        return true
    }

    func eraseAllData() {
        loading = true
        accounts = []; activeId = nil; favorites = []; favSet = []
        resume = [:]; recents = []; settings = Settings()
        loading = false
        UserDefaults.standard.removeObject(forKey: key)
        WatchProgress.shared.clear()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        if let items = try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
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
