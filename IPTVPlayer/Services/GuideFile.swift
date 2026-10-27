import Compression
import Foundation

/// The parsed full programme guide.
struct GuideData {
    static let empty = GuideData(items: [:], words: [:])

    /// XMLTV channel id -> programmes, sorted by start.
    var items: [String: [EPGItem]]
    /// Folded word of a sports channel's title or sub-title -> XMLTV channel ids having it (each id once).
    var words: [String: [String]]
    var fileBytes: Int = 0
    /// The file was recent enough; nothing was downloaded.
    var fromCache = false
}

/// The full guide (XMLTV: Xtream `xmltv.php` or the M3U guide) kept as a file in Caches.
/// Downloaded at most once a day (or on "refresh lists"), then read as a stream: the file is never
/// held in memory whole, which matters on Apple TV.
enum GuideFile {
    /// How long a downloaded guide file is used before it is downloaded again.
    static let life: TimeInterval = 24 * 3600
    /// Sports channels keep programmes up to this far ahead (match lookups).
    static let sportAhead: TimeInterval = 36 * 3600
    /// Other channels (M3U only, for "now / next") keep this far ahead.
    static let otherAhead: TimeInterval = 12 * 3600
    /// Everything keeps programmes that ended at most this long ago.
    static let behind: TimeInterval = 3 * 3600

    /// Guides can be tens of MB: longer limits than `Net.session`.
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 15 * 60
        c.httpAdditionalHeaders = ["User-Agent": "FzyTV/1.0 (AppleTV)"]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("guides", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Download `url` to `path` unless the file is newer than `maxAge`, then parse it.
    /// A failed download keeps (and parses) the old file. Run it off the main thread.
    static func load(url: URL, path: URL, sport: Set<String>, other: Set<String>, maxAge: TimeInterval) async -> GuideData {
        var fromCache = true
        let age = modified(path).map { Date().timeIntervalSince($0) }
        if age == nil || age! >= maxAge {
            do {
                try await download(url, to: path)
                fromCache = false
            } catch {
                if !FileManager.default.fileExists(atPath: path.path) { return .empty }
            }
        }
        let items = autoreleasepool { XMLTVStreamParser(sport: sport, other: other).parse(path) }
        let words = index(items, only: sport)
        return GuideData(items: items, words: words, fileBytes: Int(size(path)), fromCache: fromCache)
    }

    /// Word index of the sports channels' titles and sub-titles. Descriptions are not indexed (they would make
    /// the index several times bigger); they are still read when a channel found another way is scored.
    static func index(_ items: [String: [EPGItem]], only: Set<String>) -> [String: [String]] {
        var words: [String: [String]] = [:]
        for (id, progs) in items where only.contains(id) {
            var seen = Set<String>()
            for p in progs {
                for w in foldedWords(fold(p.title + " " + p.sub)) where seen.insert(w).inserted {
                    words[w, default: []].append(id)
                }
            }
        }
        return words
    }

    // MARK: Download

    /// Saves the guide to `path` (unpacked if it came as .gz). The old file is replaced only by a new one that looks like XMLTV.
    static func download(_ url: URL, to path: URL) async throws {
        let fm = FileManager.default
        let (tmp, resp) = try await session.download(from: url)
        defer { try? fm.removeItem(at: tmp) }
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw NetError.http(h.statusCode) }
        let part = path.appendingPathExtension("part")
        try? fm.removeItem(at: part)
        if isGzip(tmp) {
            try gunzip(tmp, to: part)
        } else {
            try fm.moveItem(at: tmp, to: part)
        }
        guard looksLikeXMLTV(part) else {
            try? fm.removeItem(at: part)
            throw NetError.parse
        }
        try? fm.removeItem(at: path)
        try fm.moveItem(at: part, to: path)
    }

    private static func modified(_ u: URL) -> Date? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return nil }
        return a[.modificationDate] as? Date
    }

    private static func size(_ u: URL) -> UInt64 {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return 0 }
        return (a[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func head(_ u: URL, _ n: Int) -> [UInt8] {
        guard let h = try? FileHandle(forReadingFrom: u) else { return [] }
        defer { try? h.close() }
        return [UInt8](h.readData(ofLength: n))
    }

    private static func isGzip(_ u: URL) -> Bool {
        let b = head(u, 2)
        return b.count == 2 && b[0] == 0x1f && b[1] == 0x8b
    }

    /// An XMLTV file has a `<tv` element near the top (an error page or an empty reply does not).
    private static func looksLikeXMLTV(_ u: URL) -> Bool {
        let b = head(u, 64 * 1024)
        guard !b.isEmpty else { return false }
        return String(decoding: b, as: UTF8.self).contains("<tv")
    }

    /// Unpacks a .gz file to `dst` 1 MB at a time.
    private static func gunzip(_ src: URL, to dst: URL) throws {
        let total = Int(size(src))
        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }
        guard let start = Gzip.bodyOffset([UInt8](input.readData(ofLength: 4096))) else { throw NetError.parse }
        var left = total - start - 8 // the last 8 bytes are the CRC and the size
        guard left > 0 else { throw NetError.parse }
        input.seek(toFileOffset: UInt64(start))
        guard FileManager.default.createFile(atPath: dst.path, contents: nil) else { throw NetError.parse }
        let output = try FileHandle(forWritingTo: dst)
        defer { try? output.close() }
        let filter = try InputFilter(.decompress, using: .zlib) { (n: Int) -> Data? in
            let want = min(n, left)
            guard want > 0 else { return nil }
            let d = input.readData(ofLength: want)
            left -= d.count
            return d.isEmpty ? nil : d
        }
        var done = false
        while !done {
            try autoreleasepool {
                if let chunk = try filter.readData(ofLength: 1 << 20), !chunk.isEmpty {
                    output.write(chunk)
                } else {
                    done = true
                }
            }
        }
    }
}

/// Reads an XMLTV file as a stream (XMLParser on an InputStream). Keeps, for `sport` channels, programmes that end
/// after now − 3 h and start before now + 36 h; for `other` channels up to now + 12 h. Title, sub-title and the first
/// 300 description characters.
final class XMLTVStreamParser: NSObject, XMLParserDelegate {
    private let sport: Set<String>, other: Set<String>
    private let from: Date, toSport: Date, toOther: Date
    private var out: [String: [EPGItem]] = [:]
    private var cur: (ch: String, start: Date, end: Date)?
    private var field = ""
    private var title = "", sub = "", desc = ""
    private var descLen = 0

    init(sport: Set<String>, other: Set<String>, now: Date = Date()) {
        self.sport = sport
        self.other = other
        from = now.addingTimeInterval(-GuideFile.behind)
        toSport = now.addingTimeInterval(GuideFile.sportAhead)
        toOther = now.addingTimeInterval(GuideFile.otherAhead)
    }

    func parse(_ file: URL) -> [String: [EPGItem]] {
        guard let stream = InputStream(url: file) else { return [:] }
        let p = XMLParser(stream: stream)
        p.delegate = self
        p.shouldResolveExternalEntities = false
        p.parse() // a broken file still keeps what was read before the error
        for k in out.keys { out[k]?.sort { $0.start < $1.start } }
        return out
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        if name == "programme" {
            cur = nil
            guard let ch = a["channel"] else { return }
            let isSport = sport.contains(ch)
            guard isSport || other.contains(ch),
                  let st = Self.date(a["start"]), let en = Self.date(a["stop"]),
                  en > from, st < (isSport ? toSport : toOther) else { return }
            cur = (ch, st, en)
            title = ""; sub = ""; desc = ""; descLen = 0; field = ""
        } else if cur != nil, name == "title" || name == "sub-title" || name == "desc" {
            field = name
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard cur != nil else { return }
        switch field {
        case "title": title += string
        case "sub-title": sub += string
        case "desc":
            if descLen < 300 { desc += string; descLen += string.utf16.count }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        guard cur != nil, !field.isEmpty else { return }
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "title" || name == "sub-title" || name == "desc" { field = ""; return }
        guard name == "programme", let c = cur else { return }
        var d = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        if d.count > 300 { d = String(d.prefix(300)) }
        out[c.ch, default: []].append(EPGItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                              start: c.start, end: c.end, desc: d,
                                              sub: sub.trimmingCharacters(in: .whitespacesAndNewlines)))
        cur = nil
    }

    /// "20261027183000 +0300" (no zone = UTC).
    static func date(_ s: String?) -> Date? {
        guard let s = s else { return nil }
        let b = Array(s.utf8.drop(while: { $0 == 32 }))
        guard b.count >= 14 else { return nil }
        func num(_ i: Int, _ n: Int) -> Int? {
            var v = 0
            for k in i..<(i + n) {
                let c = b[k]
                guard c >= 48, c <= 57 else { return nil }
                v = v * 10 + Int(c - 48)
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(4, 2), let d = num(6, 2),
              let h = num(8, 2), let mi = num(10, 2), let se = num(12, 2), (1...12).contains(mo) else { return nil }
        var secs = daysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + se
        var i = 14
        while i < b.count, b[i] == 32 { i += 1 }
        if i + 5 <= b.count, b[i] == 43 || b[i] == 45, let zh = num(i + 1, 2), let zm = num(i + 3, 2) {
            let off = zh * 3600 + zm * 60
            secs += b[i] == 43 ? -off : off
        }
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }

    /// Days since 1970-01-01 for a calendar date (proleptic Gregorian).
    private static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
}
