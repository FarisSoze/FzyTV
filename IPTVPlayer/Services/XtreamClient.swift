import Foundation

/// Xtream Codes player API.
struct XtreamClient {
    let account: Account
    let liveFormat: String

    private var base: String { account.server }
    private var user: String { account.username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? account.username }
    private var pass: String { account.password.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? account.password }

    private func api(_ action: String?, _ extra: [URLQueryItem] = []) throws -> URL {
        guard var c = URLComponents(string: base + "/player_api.php") else { throw NetError.badURL }
        var q = [URLQueryItem(name: "username", value: account.username), URLQueryItem(name: "password", value: account.password)]
        if let action = action { q.append(URLQueryItem(name: "action", value: action)) }
        c.queryItems = q + extra
        guard let u = c.url else { throw NetError.badURL }
        return u
    }

    private func list(_ action: String) async throws -> [[String: Any]] {
        let obj = try await Net.json(try api(action))
        return obj as? [[String: Any]] ?? []
    }

    func loadCatalog() async throws -> Catalog {
        // Check the login first, so a wrong password gives a clear message.
        let info = try await Net.json(try api(nil)) as? [String: Any]
        let ui = info?["user_info"] as? [String: Any]
        if let ui = ui, (ui.i("auth") ?? 1) == 0 { throw NetError.auth }
        if info == nil { throw NetError.auth }

        async let lc = list("get_live_categories")
        async let ls = list("get_live_streams")
        async let vc = list("get_vod_categories")
        async let vs = list("get_vod_streams")
        async let sc = list("get_series_categories")
        async let ss = list("get_series")
        let (liveCats, live, vodCats, vod, serCats, ser) = try await (lc, ls, vc, vs, sc, ss)

        func cats(_ arr: [[String: Any]]) -> [Category] {
            arr.compactMap { d in
                guard let id = d.s("category_id"), let n = d.s("category_name") else { return nil }
                return Category(id: id, name: n)
            }
        }

        var c = Catalog()
        c.liveCats = cats(liveCats)
        c.movieCats = cats(vodCats)
        c.seriesCats = cats(serCats)
        let ext = liveFormat == "m3u8" ? "m3u8" : "ts"
        c.live = live.enumerated().compactMap { idx, d in
            guard let sid = d.i("stream_id"), let n = d.s("name") else { return nil }
            return Channel(id: String(sid), name: n.trimmingCharacters(in: .whitespaces), logo: d.s("stream_icon"),
                           categoryId: d.s("category_id") ?? "", url: "\(base)/live/\(user)/\(pass)/\(sid).\(ext)",
                           epgId: d.s("epg_channel_id"), number: d.i("num") ?? idx + 1, streamId: sid)
        }
        c.movies = vod.compactMap { d in
            guard let sid = d.i("stream_id"), let n = d.s("name") else { return nil }
            let ext = d.s("container_extension") ?? "mp4"
            return Movie(id: String(sid), name: n.trimmingCharacters(in: .whitespaces), poster: d.s("stream_icon"),
                         categoryId: d.s("category_id") ?? "", url: "\(base)/movie/\(user)/\(pass)/\(sid).\(ext)",
                         rating: d.s("rating"), streamId: sid)
        }
        c.series = ser.compactMap { d in
            guard let sid = d.i("series_id"), let n = d.s("name") else { return nil }
            return Series(id: String(sid), name: n.trimmingCharacters(in: .whitespaces), poster: d.s("cover"),
                          categoryId: d.s("category_id") ?? "", plot: d.s("plot"), rating: d.s("rating"),
                          seriesId: sid, episodes: nil)
        }
        c.epgURL = "\(base)/xmltv.php?username=\(account.username)&password=\(account.password)"
        if let exp = ui?.i("exp_date"), exp > 0 { c.expiry = Date(timeIntervalSince1970: TimeInterval(exp)) }
        c.maxConnections = ui?.i("max_connections")
        c.updated = Date()
        return c
    }

    func seriesEpisodes(_ seriesId: Int) async throws -> [Episode] {
        let obj = try await Net.json(try api("get_series_info", [URLQueryItem(name: "series_id", value: String(seriesId))]))
        guard let d = obj as? [String: Any] else { return [] }
        var groups: [[String: Any]] = []
        if let byS = d["episodes"] as? [String: Any] {
            for (_, v) in byS { if let arr = v as? [[String: Any]] { groups.append(contentsOf: arr) } }
        } else if let arr = d["episodes"] as? [[[String: Any]]] {
            for a in arr { groups.append(contentsOf: a) }
        }
        let eps: [Episode] = groups.compactMap { e in
            guard let id = e.s("id") else { return nil }
            let ext = e.s("container_extension") ?? "mp4"
            let info = e["info"] as? [String: Any]
            let season = e.i("season") ?? 1
            let num = e.i("episode_num") ?? 0
            return Episode(id: id, title: e.s("title") ?? "الحلقة \(num)", season: season, number: num,
                           url: "\(base)/series/\(user)/\(pass)/\(id).\(ext)",
                           plot: info?.s("plot"), image: info?.s("movie_image"))
        }
        return eps.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
    }

    /// Expiry, connections and status from user_info (one small request).
    /// Throws only on HTTP 401/403 (subscription refused); other failures give nil.
    func accountInfo() async throws -> AccountInfo? {
        guard let u = try? api(nil) else { return nil }
        let any: Any
        do { any = try await Net.json(u) } catch NetError.http(let c) where c == 401 || c == 403 { throw NetError.http(c) } catch { return nil }
        guard let obj = any as? [String: Any], let ui = obj["user_info"] as? [String: Any] else { return nil }
        var info = AccountInfo()
        if let exp = ui.i("exp_date"), exp > 0 { info.expiry = Date(timeIntervalSince1970: TimeInterval(exp)) }
        info.maxConnections = ui.i("max_connections")
        info.activeConnections = ui.i("active_cons")
        info.status = ui.s("status")
        return info
    }

    struct VodInfo { var plot: String?; var genre: String?; var duration: String?; var year: String?; var cast: String?; var backdrop: String? }

    func vodInfo(_ streamId: Int) async -> VodInfo {
        guard let u = try? api("get_vod_info", [URLQueryItem(name: "vod_id", value: String(streamId))]),
              let obj = try? await Net.json(u) as? [String: Any],
              let info = obj["info"] as? [String: Any] else { return VodInfo() }
        let backdrop = (info["backdrop_path"] as? [String])?.first
        return VodInfo(plot: info.s("plot") ?? info.s("description"), genre: info.s("genre"), duration: info.s("duration"),
                       year: info.s("releasedate") ?? info.s("year"), cast: info.s("cast"), backdrop: backdrop)
    }

    func shortEPG(_ streamId: Int) async -> [EPGItem] {
        guard let u = try? api("get_short_epg", [URLQueryItem(name: "stream_id", value: String(streamId)),
                                                  URLQueryItem(name: "limit", value: "6")]),
              let obj = try? await Net.json(u) as? [String: Any],
              let list = obj["epg_listings"] as? [[String: Any]] else { return [] }
        func b64(_ s: String?) -> String {
            guard let s = s, let d = Data(base64Encoded: s), let t = String(data: d, encoding: .utf8) else { return s ?? "" }
            return t
        }
        return list.compactMap { e in
            guard let st = e.i("start_timestamp"), let en = e.i("stop_timestamp") else { return nil }
            return EPGItem(title: b64(e.s("title")), start: Date(timeIntervalSince1970: TimeInterval(st)),
                           end: Date(timeIntervalSince1970: TimeInterval(en)), desc: b64(e.s("description")))
        }
        .filter { $0.end > Date() }
        .sorted { $0.start < $1.start }
    }
}
