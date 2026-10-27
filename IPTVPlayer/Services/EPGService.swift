import Foundation

/// Program guide: "now / next" for each channel, and the full guide used to find a match's channels.
/// - Full guide (XMLTV): the account's guide link, else the playlist's (M3U `url-tvg`, Xtream `xmltv.php`).
///   Saved to a file in Caches, downloaded again once a day (or on "refresh lists"), read as a stream in the
///   background (`GuideFile`). Keeps programmes from 3 hours ago to 36 hours ahead for sports channels only
///   (M3U accounts also keep 12 hours of the other channels, their only "now / next" source).
/// - Xtream short EPG: asked per channel, cached 15 minutes. Used only for channels the full guide lacks.
final class EPGService: ObservableObject {
    static let shared = EPGService()

    /// Bumps whenever new guide data arrives, so views refresh.
    @Published private(set) var version = 0

    /// Full guide by XMLTV channel id, with its word index. Read and replaced on the main thread.
    private(set) var guide = GuideData.empty
    /// Bumps every time `guide` is replaced.
    @Published private(set) var guideGen = 0

    private var account: Account?
    private var xtream: [Int: (at: Date, items: [EPGItem])] = [:]
    private var inflight = Set<Int>()
    private var guideFor: String?
    private var guideTask: Task<Void, Never>?

    func injectDemo(_ g: [String: [EPGItem]]) {
        DispatchQueue.main.async {
            self.guide = GuideData(items: g, words: GuideFile.index(g, only: Set(g.keys)))
            self.guideGen += 1
            self.version += 1
        }
    }

    /// Call with every catalog (cached or fresh). `force` (refresh lists) downloads the guide again.
    func prepare(catalog: Catalog, account: Account, force: Bool = false) {
        // Worked out on the calling (background) thread.
        let sport = SportChannels.epgIds(catalog)
        let other: Set<String> = account.kind == .m3u ? Set(catalog.live.compactMap { $0.epgId }).subtracting(sport) : []
        let url = Self.guideURL(catalog, account)
        DispatchQueue.main.async {
            if self.account?.id != account.id {
                self.xtream = [:]
                self.guide = .empty
                self.guideGen += 1
                self.guideFor = nil
            }
            self.account = account
            guard let url = url else { return }
            let key = account.id + "|" + url.absoluteString
            if !force && self.guideFor == key { return }
            self.guideFor = key
            self.loadGuide(account: account, url: url, sport: sport, other: other, force: force)
        }
    }

    /// Where the full guide comes from: the account's own guide link, else the playlist's.
    static func guideURL(_ catalog: Catalog, _ account: Account) -> URL? {
        let s = !account.epgURL.isEmpty ? account.epgURL : catalog.epgURL
        return s.isEmpty ? nil : URL(string: s)
    }

    private func loadGuide(account: Account, url: URL, sport: Set<String>, other: Set<String>, force: Bool) {
        guard !sport.isEmpty || !other.isEmpty else { return }
        let path = GuideFile.dir.appendingPathComponent(account.id + ".xml")
        guideTask?.cancel()
        guideTask = Task.detached(priority: .utility) {
            let result = await GuideFile.load(url: url, path: path, sport: sport, other: other,
                                              maxAge: force ? 0 : GuideFile.life)
            await MainActor.run {
                guard self.account?.id == account.id else { return }
                if result.items.isEmpty && !self.guide.items.isEmpty { return } // keep what we have
                self.guide = result
                self.guideGen += 1
                self.version += 1
            }
        }
    }

    /// Factory reset: stop the guide download and forget every guide (the files go with the Caches folder).
    func reset() {
        guideTask?.cancel()
        guideTask = nil
        account = nil
        guideFor = nil
        xtream = [:]
        queue = []
        guide = .empty
        guideGen += 1
        version += 1
    }

    /// Current and upcoming programmes (empty until loaded).
    func items(_ ch: Channel) -> [EPGItem] {
        let now = Date()
        if let sid = ch.streamId, let c = xtream[sid] { return c.items.filter { $0.end > now } }
        if let e = ch.epgId, let list = guide.items[e] { return list.filter { $0.end > now } }
        return []
    }

    func now(_ ch: Channel) -> EPGItem? { items(ch).first { $0.start <= Date() } }

    /// The full guide has programmes for this channel.
    func inGuide(_ ch: Channel) -> Bool {
        guard let e = ch.epgId else { return false }
        return guide.items[e] != nil
    }

    /// True once an account is set (read on the main thread).
    var isReady: Bool { account != nil }

    private var queue: [Channel] = []
    private var running = 0
    private var bumpPending = false

    /// Fetch the guide for a channel if needed (Xtream, not in the full guide). Queued, 4 at a time, newest first.
    func request(_ ch: Channel) {
        guard let sid = ch.streamId, let acc = account, acc.kind == .xtream, !inGuide(ch) else { return }
        if let c = xtream[sid], Date().timeIntervalSince(c.at) < 900 { return }
        guard !inflight.contains(sid) else { return }
        queue.removeAll { $0.streamId == sid }
        queue.append(ch)
        if queue.count > 40 { queue.removeFirst(queue.count - 40) }
        pump()
    }

    private func pump() {
        guard let acc = account else { return }
        while running < 4, let ch = queue.popLast(), let sid = ch.streamId {
            if inflight.contains(sid) { continue }
            inflight.insert(sid)
            running += 1
            let client = XtreamClient(account: acc, liveFormat: AppStore.shared.settings.liveFormat)
            Task {
                let items = await client.shortEPG(sid)
                await MainActor.run {
                    self.inflight.remove(sid)
                    self.running -= 1
                    self.xtream[sid] = (Date(), items)
                    self.bump()
                    self.pump()
                }
            }
        }
    }

    /// Coalesce updates so many arrivals cause one redraw.
    private func bump() {
        guard !bumpPending else { return }
        bumpPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.bumpPending = false; self.version += 1 }
    }

    /// Short guide for one channel, asking the server if needed (match lookups, for channels the full guide lacks).
    func fetch(_ ch: Channel) async -> [EPGItem] {
        // Read shared state on the main thread only (this runs from many tasks at once).
        let (acc, cached, local): (Account?, [EPGItem]?, [EPGItem]) = await MainActor.run {
            var c: [EPGItem]?
            if let sid = ch.streamId, let e = self.xtream[sid], Date().timeIntervalSince(e.at) < 900 { c = e.items }
            return (self.account, c, self.items(ch))
        }
        if let c = cached { return c }
        guard let sid = ch.streamId, let acc = acc, acc.kind == .xtream else { return local }
        let items = await XtreamClient(account: acc, liveFormat: AppStore.shared.settings.liveFormat).shortEPG(sid)
        await MainActor.run { self.xtream[sid] = (Date(), items); self.bump() }
        return items
    }
}

enum Gzip {
    /// Where the deflate data starts in a .gz file (after the header), from its first bytes.
    static func bodyOffset(_ b: [UInt8]) -> Int? {
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { guard i + 2 <= b.count else { return nil }; i += 2 + (Int(b[i]) | (Int(b[i + 1]) << 8)) }
        if flags & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 2 != 0 { i += 2 }
        return i < b.count ? i : nil
    }
}
