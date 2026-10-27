import Foundation

/// Program guide: "now / next" for each channel.
/// - Xtream: asks the server per channel (short EPG), cached for 15 minutes.
/// - M3U: reads the XMLTV guide (plain or .gz) once, keeping only the next 12 hours.
final class EPGService: ObservableObject {
    static let shared = EPGService()

    /// Bumps whenever new guide data arrives, so views refresh.
    @Published private(set) var version = 0

    private var account: Account?
    private var xtream: [Int: (at: Date, items: [EPGItem])] = [:]
    private var xmltv: [String: [EPGItem]] = [:]
    private var inflight = Set<Int>()
    private var xmltvLoadedFor: String?

    func injectDemo(_ guide: [String: [EPGItem]]) {
        DispatchQueue.main.async { self.xmltv = guide; self.version += 1 }
    }

    func prepare(catalog: Catalog, account: Account) {
        DispatchQueue.main.async {
            if self.account?.id != account.id { self.xtream = [:]; self.xmltv = [:]; self.xmltvLoadedFor = nil }
            self.account = account
            if account.kind == .m3u, !catalog.epgURL.isEmpty, self.xmltvLoadedFor != catalog.epgURL {
                self.xmltvLoadedFor = catalog.epgURL
                self.loadXMLTV(catalog.epgURL, wanted: Set(catalog.live.compactMap { $0.epgId }))
            }
        }
    }

    /// Current and upcoming programmes (empty until loaded).
    func items(_ ch: Channel) -> [EPGItem] {
        let now = Date()
        if let sid = ch.streamId, let c = xtream[sid] { return c.items.filter { $0.end > now } }
        if let e = ch.epgId, let list = xmltv[e] { return list.filter { $0.end > now } }
        return []
    }

    func now(_ ch: Channel) -> EPGItem? { items(ch).first { $0.start <= Date() } }

    /// True once an account is set (read on the main thread).
    var isReady: Bool { account != nil }

    private var queue: [Channel] = []
    private var running = 0
    private var bumpPending = false

    /// Fetch the guide for a channel if needed (Xtream). Queued, 4 at a time, newest first.
    func request(_ ch: Channel) {
        guard let sid = ch.streamId, let acc = account, acc.kind == .xtream else { return }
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

    /// Guide for one channel, loading it if needed (used to find which channels show a match).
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

    // MARK: XMLTV
    private func loadXMLTV(_ urlString: String, wanted: Set<String>) {
        guard let url = URL(string: urlString), !wanted.isEmpty else { return }
        Task.detached(priority: .utility) {
            guard var data = try? await Net.data(url) else { return }
            if data.count > 2, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b {
                guard let raw = Gzip.inflate(data) else { return }
                data = raw
            }
            let parser = XMLTVParser(wanted: wanted)
            let result = parser.parse(data)
            await MainActor.run {
                self.xmltv = result
                self.version += 1
            }
        }
    }
}

/// Streams the XMLTV file, keeping programmes for known channels from now to +12h.
final class XMLTVParser: NSObject, XMLParserDelegate {
    private let wanted: Set<String>
    private var out: [String: [EPGItem]] = [:]
    private var cur: (ch: String, start: Date, end: Date)?
    private var field = ""
    private var title = ""
    private var desc = ""
    private let from = Date().addingTimeInterval(-3 * 3600)
    private let to = Date().addingTimeInterval(12 * 3600)
    private let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss Z"
        return f
    }()
    private let fmtNoZone: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    init(wanted: Set<String>) { self.wanted = wanted }

    func parse(_ data: Data) -> [String: [EPGItem]] {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
        for k in out.keys { out[k]?.sort { $0.start < $1.start } }
        return out
    }

    private func date(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return fmt.date(from: s) ?? fmtNoZone.date(from: String(s.prefix(14)))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        if name == "programme" {
            guard let ch = a["channel"], wanted.contains(ch), let st = date(a["start"]), let en = date(a["stop"]),
                  en > from, st < to else { cur = nil; return }
            cur = (ch, st, en); title = ""; desc = ""
        } else if cur != nil, name == "title" || name == "desc" {
            field = name
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard cur != nil else { return }
        if field == "title" { title += string } else if field == "desc" { desc += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title" || name == "desc" { field = ""; return }
        guard name == "programme", let c = cur else { return }
        out[c.ch, default: []].append(EPGItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                              start: c.start, end: c.end,
                                              desc: desc.trimmingCharacters(in: .whitespacesAndNewlines)))
        cur = nil
    }
}

enum Gzip {
    /// Unpacks .gz data (gzip header + raw deflate).
    static func inflate(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { guard i + 2 <= b.count else { return nil }; i += 2 + (Int(b[i]) | (Int(b[i + 1]) << 8)) }
        if flags & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }
        if flags & 2 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        let body = Data(b[i..<(b.count - 8)]) as NSData
        return try? body.decompressed(using: .zlib) as Data
    }
}
