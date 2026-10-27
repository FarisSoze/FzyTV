import Foundation

/// Channels, movies and series of the active account.
/// Opens instantly from the on-device cache, then refreshes in the background.
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var catalog = Catalog()
    @Published private(set) var loading = false
    /// Subscription status, refreshed on every launch (not only with the channel list).
    @Published private(set) var accountInfo: AccountInfo?
    /// HTTP status of the last failed player_api call (401/403 = subscription refused), else nil.
    @Published private(set) var accountError: Int?
    private var infoBusy = false
    @Published var error: String?

    // Grouped once, so switching category is instant even with 50k items.
    private(set) var liveByCat: [String: [Channel]] = [:]
    private(set) var moviesByCat: [String: [Movie]] = [:]
    private(set) var seriesByCat: [String: [Series]] = [:]
    private(set) var channelById: [String: Channel] = [:]
    private(set) var movieById: [String: Movie] = [:]
    private(set) var seriesById: [String: Series] = [:]

    private var loadedAccount: String?
    private var task: Task<Void, Never>?

    private var cacheDir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("catalogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func cacheFile(_ account: Account) -> URL { cacheDir.appendingPathComponent(account.id + ".json") }

    /// Show the cached lists right away; refresh from the server if old or forced.
    func load(_ account: Account?, force: Bool = false) {
        guard let account = account else { apply(Catalog()); loadedAccount = nil; return }
        let switching = loadedAccount != account.id
        loadedAccount = account.id
        if switching { accountInfo = nil; accountError = nil }
        refreshAccountInfo(account)
        if account.server == Demo.server {          // simulator screenshots
            let c = Demo.catalog
            Task { await self.publish(c); EPGService.shared.injectDemo(Demo.guide(for: c)) }
            return
        }
        task?.cancel()
        let file = cacheFile(account)
        let settings = AppStore.shared.settings
        task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return }
            var cached: Catalog?
            if switching || force == false, let data = try? Data(contentsOf: file) {
                cached = try? JSONDecoder().decode(Catalog.self, from: data)
                if let c = cached {
                    await self.publish(c)
                    EPGService.shared.prepare(catalog: c, account: account)
                }
            }
            let stale = cached.map { Date().timeIntervalSince($0.updated) > 6 * 3600 } ?? true
            guard force || stale || cached?.isEmpty != false else { return }
            await MainActor.run { self.loading = true; self.error = nil }
            do {
                let fresh: Catalog
                switch account.kind {
                case .xtream: fresh = try await XtreamClient(account: account, liveFormat: settings.liveFormat).loadCatalog()
                case .m3u: fresh = try await M3UParser.load(account)
                }
                if Task.isCancelled { return }
                if let data = try? JSONEncoder().encode(fresh) { try? data.write(to: file, options: .atomic) }
                await self.publish(fresh)
                await MainActor.run { self.loading = false }
                EPGService.shared.prepare(catalog: fresh, account: account, force: force)
            } catch {
                if Task.isCancelled { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                await MainActor.run { self.loading = false; self.error = msg }
            }
        }
    }

    func refreshAccountInfo(_ account: Account) {
        if account.server == Demo.server {
            accountInfo = AccountInfo(expiry: Date().addingTimeInterval(23 * 86400 + 3600), maxConnections: 2, activeConnections: 1, status: "Active")
            return
        }
        guard account.kind == .xtream else { accountInfo = nil; accountError = nil; return }
        guard !infoBusy else { return }
        infoBusy = true
        let client = XtreamClient(account: account, liveFormat: AppStore.shared.settings.liveFormat)
        Task {
            var info: AccountInfo?
            var err: Int?
            do { info = try await client.accountInfo() } catch NetError.http(let c) { err = c } catch {}
            await MainActor.run {
                self.infoBusy = false
                guard AppStore.shared.active?.id == account.id, info != nil || err != nil else { return }
                if let info = info { self.accountInfo = info }
                self.accountError = err
            }
        }
    }

    /// Connection count only: one player_api call for the active account, no list reload.
    /// Called on start, when the app comes back, every 60 s on home and after playback stops.
    func refreshConnections() {
        if let a = AppStore.shared.active { refreshAccountInfo(a) }
    }

    /// Factory reset: stop loading and show no lists.
    func reset() {
        task?.cancel()
        task = nil
        loadedAccount = nil
        accountInfo = nil
        accountError = nil
        error = nil
        loading = false
        apply(Catalog())
        clearCache()
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheDir)
    }

    private func publish(_ c: Catalog) async {
        // Group off the main thread, then swap in one go.
        let live = Dictionary(grouping: c.live, by: { $0.categoryId })
        let movies = Dictionary(grouping: c.movies, by: { $0.categoryId })
        let series = Dictionary(grouping: c.series, by: { $0.categoryId })
        let ch = Dictionary(c.live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mv = Dictionary(c.movies.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let se = Dictionary(c.series.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        await MainActor.run {
            self.liveByCat = live; self.moviesByCat = movies; self.seriesByCat = series
            self.channelById = ch; self.movieById = mv; self.seriesById = se
            self.catalog = c
        }
    }

    private func apply(_ c: Catalog) {
        liveByCat = [:]; moviesByCat = [:]; seriesByCat = [:]
        channelById = [:]; movieById = [:]; seriesById = [:]
        catalog = c
    }

    // MARK: Lookups
    func channels(_ catId: String?) -> [Channel] {
        guard let id = catId else { return catalog.live }
        return liveByCat[id] ?? []
    }
    func movies(_ catId: String?) -> [Movie] {
        guard let id = catId else { return catalog.movies }
        return moviesByCat[id] ?? []
    }
    func series(_ catId: String?) -> [Series] {
        guard let id = catId else { return catalog.series }
        return seriesByCat[id] ?? []
    }

    /// Searches names across everything (runs off the main thread).
    func search(_ q: String) async -> (live: [Channel], movies: [Movie], series: [Series]) {
        let c = catalog
        let needle = q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return await Task.detached(priority: .userInitiated) {
            func hit(_ s: String) -> Bool { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle) }
            return (Array(c.live.lazy.filter { hit($0.name) }.prefix(60)),
                    Array(c.movies.lazy.filter { hit($0.name) }.prefix(60)),
                    Array(c.series.lazy.filter { hit($0.name) }.prefix(60)))
        }.value
    }
}
