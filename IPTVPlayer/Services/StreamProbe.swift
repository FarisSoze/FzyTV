import Foundation

/// Quality of a channel, e.g. "4K · 50" or "1080i · 50".
struct Quality: Codable, Hashable {
    var width: Int
    var height: Int
    var fps: Double          // frames (or fields, for interlaced) per second; 0 = unknown
    var interlaced: Bool
    var codec: String        // "H.264", "HEVC", "MPEG-2"
    var source: Source
    var at: Date

    enum Source: String, Codable { case measured, probed, guessed }

    var label: String {
        let res: String
        switch height {
        case 2000...: res = "4K"
        case 1400...: res = "1440p"
        case 1000...: res = interlaced ? "1080i" : "1080p"
        case 700...: res = "720p"
        case 1..<700: res = "SD"
        default: res = ""
        }
        guard fps > 1 else { return res }
        let f = interlaced ? fps * 2 : fps
        return "\(res) · \(Int(f.rounded()))"
    }

    var tier: Int { height >= 2000 ? 3 : height >= 1000 ? 2 : height >= 700 ? 1 : 0 }
}

/// Finds the resolution / frame rate of live channels without playing them:
/// reads about a second of the stream and parses it (MPEG-TS: H.264 / HEVC / MPEG-2, or HLS playlists).
/// Only one channel at a time, so it never piles connections on the subscription.
final class QualityStore: ObservableObject {
    static let shared = QualityStore()
    @Published private(set) var version = 0

    private var map: [String: Quality] = [:]
    private var queue: [Channel] = []
    private var busy = false
    private var failed: [String: Date] = [:]
    private let file: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("quality.json")

    private init() {
        if let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: Quality].self, from: d) { map = m }
    }

    /// Factory reset: forget measured qualities.
    func clear() {
        map = [:]
        queue = []
        failed = [:]
        try? FileManager.default.removeItem(at: file)
        version += 1
    }

    /// Known quality, or a guess from the channel name.
    func quality(_ ch: Channel) -> Quality? {
        if let q = map[ch.url] { return q }
        return Self.guess(ch.name)
    }

    /// Exact values from real playback (most reliable).
    func record(_ ch: Channel, width: Int, height: Int, fps: Double, codec: String) {
        guard height > 0 else { return }
        let old = map[ch.url]
        if let o = old, o.source == .measured, o.height == height, fps <= 1 || abs(o.fps - fps) < 0.5 { return }
        map[ch.url] = Quality(width: width, height: height, fps: fps > 1 ? fps : (old?.fps ?? 0), interlaced: old?.interlaced ?? false,
                              codec: codec, source: .measured, at: Date())
        changed()
    }

    /// Probe the channel in the background if we don't know it yet.
    func request(_ ch: Channel) {
        guard AppStore.shared.settings.probeQuality else { return }
        if let q = map[ch.url], q.source != .guessed, Date().timeIntervalSince(q.at) < 3 * 86400 { return }
        if let f = failed[ch.url], Date().timeIntervalSince(f) < 1800 { return }
        queue.removeAll { $0.id == ch.id }
        queue.insert(ch, at: 0)
        if queue.count > 3 { queue.removeLast(queue.count - 3) }
        pump()
    }

    private func pump() {
        guard !busy, !queue.isEmpty else { return }
        let ch = queue.removeFirst()
        busy = true
        Task.detached(priority: .utility) {
            let q = await StreamProbe.probe(ch.url)
            await MainActor.run {
                if let q = q { self.map[ch.url] = q; self.changed() } else { self.failed[ch.url] = Date() }
                self.busy = false
                self.pump()
            }
        }
    }

    private func changed() {
        version += 1
        let snapshot = map
        DispatchQueue.global(qos: .utility).async {
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: self.file, options: .atomic) }
        }
    }

    static func guess(_ name: String) -> Quality? {
        let n = name.uppercased()
        func q(_ h: Int) -> Quality { Quality(width: h * 16 / 9, height: h, fps: 0, interlaced: false, codec: "", source: .guessed, at: .distantPast) }
        if n.contains("8K") { return q(4320) }
        if n.contains("4K") || n.contains("UHD") || n.contains("2160") { return q(2160) }
        if n.contains("FHD") || n.contains("1080") { return q(1080) }
        if n.contains(" HD") || n.hasSuffix("HD") || n.contains("720") { return q(720) }
        if n.contains(" SD") || n.hasSuffix("SD") { return q(576) }
        return nil
    }
}

enum StreamProbe {
    static func probe(_ urlString: String) async -> Quality? {
        guard let url = URL(string: urlString) else { return nil }
        if url.pathExtension.lowercased() == "m3u8" { return await probeHLS(url) }
        guard let data = await read(url, maxBytes: 2_400_000, maxSeconds: 5) else { return nil }
        // Some panels answer a .ts URL with an HLS playlist.
        if data.prefix(7) == Data("#EXTM3U".utf8) { return await probeHLS(url, playlist: data) }
        return TSParser.parse(data)
    }

    /// Reads the start of a stream, then hangs up.
    static func read(_ url: URL, maxBytes: Int, maxSeconds: Double) async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.setValue("FzyTV/1.0 (AppleTV)", forHTTPHeaderField: "User-Agent")
        guard let (bytes, resp) = try? await Net.session.bytes(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
        var out = Data()
        out.reserveCapacity(maxBytes)
        let start = Date()
        var chunk = [UInt8]()
        chunk.reserveCapacity(65536)
        do {
            for try await b in bytes {
                chunk.append(b)
                if chunk.count == 65536 {
                    out.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true)
                    if out.count >= maxBytes || Date().timeIntervalSince(start) > maxSeconds { break }
                    if out.count >= 400_000, TSParser.parse(out)?.fps ?? 0 > 0 { break }   // got enough already
                }
            }
        } catch {}
        out.append(contentsOf: chunk)
        bytes.task.cancel()
        return out.isEmpty ? nil : out
    }

    static func probeHLS(_ url: URL, playlist: Data? = nil) async -> Quality? {
        var text: String?
        if let p = playlist { text = String(data: p, encoding: .utf8) }
        else if let d = await read(url, maxBytes: 200_000, maxSeconds: 4) { text = String(data: d, encoding: .utf8) }
        guard let t = text else { return nil }
        let lines = t.components(separatedBy: .newlines)

        // Master playlist: RESOLUTION / FRAME-RATE are listed directly.
        var best: (bw: Int, w: Int, h: Int, fps: Double, codec: String)?
        for l in lines where l.hasPrefix("#EXT-X-STREAM-INF") {
            let a = M3UParser.hlsAttributes(l)
            let bw = Int(a["BANDWIDTH"] ?? "") ?? 0
            let res = (a["RESOLUTION"] ?? "").split(separator: "x").compactMap { Int($0) }
            let fps = Double(a["FRAME-RATE"] ?? "") ?? 0
            let codecs = (a["CODECS"] ?? "").lowercased()
            let codec = codecs.contains("hvc") || codecs.contains("hev") ? "HEVC" : codecs.contains("avc") ? "H.264" : ""
            if res.count == 2, best == nil || bw > best!.bw { best = (bw, res[0], res[1], fps, codec) }
        }
        if let b = best {
            return Quality(width: b.w, height: b.h, fps: b.fps, interlaced: false, codec: b.codec, source: .probed, at: Date())
        }
        // Media playlist: read the start of the first segment.
        guard let seg = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
              let segURL = URL(string: seg, relativeTo: url)?.absoluteURL,
              let data = await read(segURL, maxBytes: 1_600_000, maxSeconds: 4) else { return nil }
        return TSParser.parse(data)
    }
}

/// Minimal MPEG-TS reader: finds the video stream, its sequence header (size) and PTS steps (frame rate).
enum TSParser {
    static func parse(_ data: Data) -> Quality? {
        let b = [UInt8](data)
        guard let start = syncOffset(b) else { return nil }
        var pmtPID = -1, videoPID = -1, streamType = 0
        var es = [UInt8]()
        var pts: [Int64] = []
        var size: (w: Int, h: Int, interlaced: Bool)?
        var i = start
        while i + 188 <= b.count {
            guard b[i] == 0x47 else { i += 1; continue }
            let pusi = b[i + 1] & 0x40 != 0
            let pid = Int(b[i + 1] & 0x1f) << 8 | Int(b[i + 2])
            let afc = (b[i + 3] >> 4) & 3
            var p = i + 4
            if afc == 2 || afc == 0 { i += 188; continue }
            if afc == 3 { p += 1 + Int(b[p]) }
            if p >= i + 188 { i += 188; continue }
            let end = i + 188
            guard p < end else { i += 188; continue }

            if pid == 0, pusi, pmtPID < 0, p + 1 + Int(b[p]) + 8 < end {   // PAT
                let s = p + 1 + Int(b[p])
                let secLen = Int(b[s + 1] & 0x0f) << 8 | Int(b[s + 2])
                var k = s + 8
                while k + 4 <= min(end, s + 3 + secLen - 4) {
                    let prog = Int(b[k]) << 8 | Int(b[k + 1])
                    if prog != 0 { pmtPID = Int(b[k + 2] & 0x1f) << 8 | Int(b[k + 3]); break }
                    k += 4
                }
            } else if pid == pmtPID, pusi, videoPID < 0, p + 1 + Int(b[p]) + 12 < end {   // PMT
                let s = p + 1 + Int(b[p])
                let secLen = Int(b[s + 1] & 0x0f) << 8 | Int(b[s + 2])
                let progInfo = Int(b[s + 10] & 0x0f) << 8 | Int(b[s + 11])
                var k = s + 12 + progInfo
                let secEnd = min(end, s + 3 + secLen - 4)
                while k + 5 <= secEnd, k + 4 < end {
                    let st = Int(b[k])
                    let epid = Int(b[k + 1] & 0x1f) << 8 | Int(b[k + 2])
                    let info = Int(b[k + 3] & 0x0f) << 8 | Int(b[k + 4])
                    if [0x01, 0x02, 0x1b, 0x24].contains(st) { videoPID = epid; streamType = st; break }
                    k += 5 + info
                }
            } else if pid == videoPID {
                if pusi, end - p >= 14, b[p] == 0, b[p + 1] == 0, b[p + 2] == 1 {   // PES header
                    let flags = b[p + 7]
                    let hlen = Int(b[p + 8])
                    if flags & 0x80 != 0 {
                        let q = p + 9
                        let v = (Int64(b[q] & 0x0e) << 29) | (Int64(b[q + 1]) << 22) | (Int64(b[q + 2] & 0xfe) << 14)
                            | (Int64(b[q + 3]) << 7) | (Int64(b[q + 4]) >> 1)
                        pts.append(v)
                    }
                    p += 9 + hlen
                }
                if size == nil, p < end {
                    es.append(contentsOf: b[p..<end])
                    if es.count > 4096 || pusi {
                        size = sequenceHeader(es, type: streamType)
                        if es.count > 600_000 { es.removeFirst(es.count - 200_000) }
                    }
                }
            }
            i += 188
        }
        if size == nil { size = sequenceHeader(es, type: streamType) }
        guard let s = size else { return nil }
        let codec = streamType == 0x24 ? "HEVC" : streamType == 0x1b ? "H.264" : "MPEG-2"
        return Quality(width: s.w, height: s.h, fps: frameRate(pts), interlaced: s.interlaced, codec: codec, source: .probed, at: Date())
    }

    private static func syncOffset(_ b: [UInt8]) -> Int? {
        var i = 0
        while i + 376 < b.count {
            if b[i] == 0x47, b[i + 188] == 0x47, b[i + 376] == 0x47 { return i }
            i += 1
        }
        return nil
    }

    /// Frame duration = most common gap between sorted presentation times (90 kHz clock).
    private static func frameRate(_ pts: [Int64]) -> Double {
        guard pts.count >= 6 else { return 0 }
        let s = pts.sorted()
        var counts: [Int64: Int] = [:]
        for k in 1..<s.count {
            let d = s[k] - s[k - 1]
            if d > 300, d < 9000 { counts[d, default: 0] += 1 }
        }
        guard let d = counts.max(by: { $0.value < $1.value })?.key else { return 0 }
        let fps = 90000.0 / Double(d)
        for common in [23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 100, 120] where abs(fps - common) < 0.6 { return common }
        return (fps * 10).rounded() / 10
    }

    // MARK: Sequence headers
    private static func sequenceHeader(_ es: [UInt8], type: Int) -> (w: Int, h: Int, interlaced: Bool)? {
        var i = 0
        while i + 4 < es.count {
            if es[i] == 0, es[i + 1] == 0, es[i + 2] == 1 {
                let n = i + 3
                switch type {
                case 0x1b where es[n] & 0x1f == 7:
                    if let r = H264.sps(rbsp(es, from: n + 1)) { return r }
                case 0x24 where (es[n] >> 1) & 0x3f == 33:
                    if let r = HEVC.sps(rbsp(es, from: n + 2)) { return r }
                case 0x01, 0x02:
                    if es[n] == 0xb3, n + 4 < es.count {
                        let w = Int(es[n + 1]) << 4 | Int(es[n + 2] >> 4)
                        let h = Int(es[n + 2] & 0x0f) << 8 | Int(es[n + 3])
                        if w > 0, h > 0 { return (w, h, h == 1080 || h == 576 || h == 480) }
                    }
                default: break
                }
                i = n
            } else {
                i += 1
            }
        }
        return nil
    }

    /// NAL payload with emulation-prevention bytes (00 00 03) removed.
    private static func rbsp(_ b: [UInt8], from: Int) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(256)
        var zeros = 0
        var i = from
        while i < b.count, out.count < 512 {
            let v = b[i]
            if zeros >= 2 && v == 3 { zeros = 0; i += 1; continue }
            if zeros >= 2 && v <= 2 { break }      // next start code
            out.append(v)
            zeros = v == 0 ? zeros + 1 : 0
            i += 1
        }
        return out
    }
}

struct BitReader {
    let d: [UInt8]
    var pos = 0
    init(_ d: [UInt8]) { self.d = d }
    var ok: Bool { pos < d.count * 8 }
    mutating func bit() -> Int {
        guard pos < d.count * 8 else { pos += 1; return 0 }
        let v = Int(d[pos >> 3] >> (7 - UInt8(pos & 7))) & 1
        pos += 1
        return v
    }
    mutating func bits(_ n: Int) -> Int { var v = 0; for _ in 0..<n { v = v << 1 | bit() }; return v }
    mutating func skip(_ n: Int) { pos += n }
    mutating func ue() -> Int {
        var zeros = 0
        while bit() == 0, zeros < 32, ok { zeros += 1 }
        return zeros == 0 ? 0 : (1 << zeros) - 1 + bits(zeros)
    }
    mutating func se() -> Int { let k = ue(); return k & 1 == 1 ? (k + 1) / 2 : -(k / 2) }
}

enum H264 {
    static func sps(_ d: [UInt8]) -> (w: Int, h: Int, interlaced: Bool)? {
        guard d.count > 4 else { return nil }
        var r = BitReader(d)
        let profile = r.bits(8); r.skip(16)
        _ = r.ue()
        var chroma = 1
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            chroma = r.ue()
            if chroma == 3 { r.skip(1) }
            _ = r.ue(); _ = r.ue(); r.skip(1)
            if r.bit() == 1 {
                for k in 0..<(chroma != 3 ? 8 : 12) where r.bit() == 1 {
                    var last = 8, next = 8
                    for _ in 0..<(k < 6 ? 16 : 64) where next != 0 {
                        next = (last + r.se() + 256) % 256
                        last = next == 0 ? last : next
                    }
                }
            }
        }
        _ = r.ue()
        let pocType = r.ue()
        if pocType == 0 { _ = r.ue() } else if pocType == 1 {
            r.skip(1); _ = r.se(); _ = r.se()
            let n = r.ue(); for _ in 0..<min(n, 255) { _ = r.se() }
        }
        _ = r.ue(); r.skip(1)
        let wMbs = r.ue() + 1
        let hMaps = r.ue() + 1
        let frameMbsOnly = r.bit()
        if frameMbsOnly == 0 { r.skip(1) }
        r.skip(1)
        var cl = 0, cr = 0, ct = 0, cb = 0
        if r.bit() == 1 { cl = r.ue(); cr = r.ue(); ct = r.ue(); cb = r.ue() }
        let cropX = chroma == 0 ? 1 : 2
        let cropY = (chroma == 1 ? 2 : 1) * (2 - frameMbsOnly)
        let w = wMbs * 16 - (cl + cr) * cropX
        let h = (2 - frameMbsOnly) * hMaps * 16 - (ct + cb) * cropY
        guard w > 0, h > 0, w < 9000, h < 5000, r.ok else { return nil }
        return (w, h, frameMbsOnly == 0)
    }
}

enum HEVC {
    static func sps(_ d: [UInt8]) -> (w: Int, h: Int, interlaced: Bool)? {
        guard d.count > 15 else { return nil }
        var r = BitReader(d)
        r.skip(4)
        let maxSub = r.bits(3)
        r.skip(1)
        r.skip(88); r.skip(8)                         // general profile / level
        var profilePresent = [Bool](), levelPresent = [Bool]()
        for _ in 0..<maxSub { profilePresent.append(r.bit() == 1); levelPresent.append(r.bit() == 1) }
        if maxSub > 0 { for _ in maxSub..<8 { r.skip(2) } }
        for k in 0..<maxSub {
            if profilePresent[k] { r.skip(88) }
            if levelPresent[k] { r.skip(8) }
        }
        _ = r.ue()
        let chroma = r.ue()
        if chroma == 3 { r.skip(1) }
        var w = r.ue(), h = r.ue()
        if r.bit() == 1 {
            let sw = (chroma == 1 || chroma == 2) ? 2 : 1, sh = chroma == 1 ? 2 : 1
            let l = r.ue(), rr = r.ue(), t = r.ue(), b = r.ue()
            w -= (l + rr) * sw; h -= (t + b) * sh
        }
        guard w > 0, h > 0, w < 9000, h < 5000, r.ok else { return nil }
        return (w, h, false)
    }
}
