import Foundation

/// Fast M3U / M3U8 playlist parser.
/// Entries are split into live / movies / series using the URL path (/movie/, /series/)
/// or the group name, the way most IPTV panels lay them out.
enum M3UParser {
    static func load(_ account: Account) async throws -> Catalog {
        guard let url = URL(string: account.server) else { throw NetError.badURL }
        let data = try await Net.data(url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw NetError.parse }
        var c = parse(text)
        if !account.epgURL.isEmpty { c.epgURL = account.epgURL }
        c.updated = Date()
        return c
    }

    static func parse(_ text: String) -> Catalog {
        var c = Catalog()
        var liveCats: [String: String] = [:], movieCats: [String: String] = [:], seriesCats: [String: String] = [:]
        var liveOrder: [Category] = [], movieOrder: [Category] = [], seriesOrder: [Category] = []
        var seriesMap: [String: (cat: String, poster: String?, eps: [Episode])] = [:]
        var seriesOrderNames: [String] = []

        var pending: (name: String, attrs: [String: String])?
        var number = 0

        func catId(_ name: String, _ dict: inout [String: String], _ order: inout [Category]) -> String {
            if let id = dict[name] { return id }
            let id = String(order.count + 1)
            dict[name] = id
            order.append(Category(id: id, name: name))
            return id
        }

        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return }
            if line.hasPrefix("#EXTM3U") {
                let a = attributes(line)
                if let e = a["url-tvg"] ?? a["x-tvg-url"] { c.epgURL = e.components(separatedBy: ",").first ?? e }
                return
            }
            if line.hasPrefix("#EXTINF") {
                let attrs = attributes(line)
                let name = line.range(of: ",", options: .backwards).map { String(line[$0.upperBound...]) }?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                pending = (name.isEmpty ? (attrs["tvg-name"] ?? "قناة") : name, attrs)
                return
            }
            if line.hasPrefix("#") { return }
            guard let p = pending else { return }
            pending = nil
            let group = p.attrs["group-title"].flatMap { $0.isEmpty ? nil : $0 } ?? "عام"
            let logo = p.attrs["tvg-logo"].flatMap { $0.isEmpty ? nil : $0 }
            let lower = line.lowercased()
            let id = stableId(line)

            if lower.contains("/series/") {
                let cid = catId(group, &seriesCats, &seriesOrder)
                let (show, s, e) = splitEpisode(p.name)
                let key = cid + "|" + show
                if seriesMap[key] == nil { seriesMap[key] = (cid, logo, []); seriesOrderNames.append(key) }
                seriesMap[key]?.eps.append(Episode(id: id, title: p.name, season: s, number: e, url: line, plot: nil, image: logo))
            } else if lower.contains("/movie/") || lower.hasSuffix(".mp4") || lower.hasSuffix(".mkv") || lower.hasSuffix(".avi") {
                let cid = catId(group, &movieCats, &movieOrder)
                c.movies.append(Movie(id: id, name: p.name, poster: logo, categoryId: cid, url: line, rating: nil, streamId: nil))
            } else {
                let cid = catId(group, &liveCats, &liveOrder)
                number += 1
                c.live.append(Channel(id: id, name: p.name, logo: logo, categoryId: cid, url: line,
                                      epgId: p.attrs["tvg-id"].flatMap { $0.isEmpty ? nil : $0 },
                                      number: Int(p.attrs["tvg-chno"] ?? "") ?? number, streamId: nil))
            }
        }

        c.liveCats = liveOrder
        c.movieCats = movieOrder
        c.seriesCats = seriesOrder
        c.series = seriesOrderNames.compactMap { key in
            guard let v = seriesMap[key] else { return nil }
            let name = String(key.split(separator: "|", maxSplits: 1).last ?? "")
            let eps = v.eps.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
            return Series(id: stableId(key), name: name, poster: v.poster, categoryId: v.cat,
                          plot: nil, rating: nil, seriesId: nil, episodes: eps)
        }
        return c
    }

    /// FNV-1a: same id on every launch (Swift's hashValue changes per launch).
    static func stableId(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 36)
    }

    /// key="value" pairs from an #EXTINF / #EXTM3U line.
    static func attributes(_ line: String) -> [String: String] {
        var out: [String: String] = [:]
        var i = line.startIndex
        while let eq = line[i...].firstIndex(of: "=") {
            var ks = eq
            while ks > line.startIndex, line[line.index(before: ks)] != " ", line[line.index(before: ks)] != ":" {
                ks = line.index(before: ks)
            }
            let key = String(line[ks..<eq]).lowercased()
            let afterEq = line.index(after: eq)
            guard afterEq < line.endIndex, line[afterEq] == "\"" else { i = afterEq; if i >= line.endIndex { break }; continue }
            let vs = line.index(after: afterEq)
            guard let ve = line[vs...].firstIndex(of: "\"") else { break }
            out[key] = String(line[vs..<ve])
            i = line.index(after: ve)
            if i >= line.endIndex { break }
        }
        return out
    }

    /// HLS attributes: KEY=VALUE,KEY="VALUE",…
    static func hlsAttributes(_ line: String) -> [String: String] {
        guard let colon = line.firstIndex(of: ":") else { return [:] }
        var out: [String: String] = [:]
        var key = "", val = "", inKey = true, quoted = false
        for c in line[line.index(after: colon)...] {
            if inKey {
                if c == "=" { inKey = false } else if c != "," { key.append(c) }
            } else if c == "\"" {
                quoted.toggle()
            } else if c == ",", !quoted {
                out[key.trimmingCharacters(in: .whitespaces).uppercased()] = val
                key = ""; val = ""; inKey = true
            } else {
                val.append(c)
            }
        }
        if !key.isEmpty { out[key.trimmingCharacters(in: .whitespaces).uppercased()] = val }
        return out
    }

    /// "Show Name S01 E05" → ("Show Name", 1, 5)
    static func splitEpisode(_ name: String) -> (String, Int, Int) {
        let pattern = #"(?i)^(.*?)[\s\-_.]*S(\d{1,2})\s*E(\d{1,3})"#
        if let re = try? NSRegularExpression(pattern: pattern),
           let m = re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
           let r1 = Range(m.range(at: 1), in: name), let r2 = Range(m.range(at: 2), in: name), let r3 = Range(m.range(at: 3), in: name) {
            let show = name[r1].trimmingCharacters(in: .whitespaces)
            return (show.isEmpty ? name : show, Int(name[r2]) ?? 1, Int(name[r3]) ?? 0)
        }
        return (name, 1, 0)
    }
}
