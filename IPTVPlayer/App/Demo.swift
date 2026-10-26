import Foundation
#if os(iOS)
import UIKit
#endif

/// Demo mode for simulator screenshots (launch arguments, never used in normal runs):
///   -demo            use sample content instead of a subscription
///   -welcome         show the first-launch screen
///   -tab N           start on tab N
///   -open player|movie|series|add
///   -stats           show the stream info panel in the player
enum Demo {
    static let args = ProcessInfo.processInfo.arguments
    static var on: Bool { args.contains("-demo") }
    static var welcome: Bool { args.contains("-welcome") }
    static var stats: Bool { args.contains("-stats") }
    static var tab: Int { Int(value("-tab") ?? "") ?? 0 }
    static var open: String? { value("-open") }
    static let server = "demo://local"

    private static func value(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// iPad screenshots: turn the simulator to landscape.
    static func forceLandscape() {
        #if os(iOS)
        guard on, args.contains("-landscape") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        #endif
    }

    /// Sets up the sample account (call once at launch).
    static func setup() {
        guard on else { return }
        let store = AppStore.shared
        if welcome {
            store.accounts = []
            return
        }
        store.accounts = [Account(id: "demo", name: "اشتراك تجريبي", kind: .m3u, server: server)]
        store.activeId = "demo"
        store.settings.showStats = stats
        let c = catalog
        store.recents = Array(c.live.prefix(6).map { $0.id })
        store.favorites = c.live.dropFirst(2).prefix(4).map { "demo|live|\($0.id)" }
        store.resume = ["demo|movie-\(c.movies[0].id)": 2900, "demo|movie-\(c.movies[3].id)": 1200]
    }

    /// Apple's public HLS sample, so the player has something real to play.
    static let sampleStream = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"

    static let catalog: Catalog = {
        var c = Catalog()
        c.liveCats = [Category(id: "1", name: "رياضة"), Category(id: "2", name: "أخبار"), Category(id: "3", name: "أفلام"),
                      Category(id: "4", name: "أطفال"), Category(id: "5", name: "وثائقي"), Category(id: "6", name: "منوعات")]
        let sports = ["رياضة 1 UHD", "رياضة 2 FHD", "رياضة 3 HD", "الملاعب 4K", "رياضة مباشر FHD", "كأس الأبطال HD", "الرياضة العالمية HD", "بطولات SD"]
        let news = ["الأخبار 24 HD", "العالم اليوم FHD", "الاقتصاد HD", "أخبار الخليج HD"]
        let movies = ["سينما 1 FHD", "سينما 2 HD", "أفلام الأكشن HD", "كلاسيكيات SD"]
        let kids = ["أطفال HD", "كرتون FHD", "عائلتي HD"]
        let docs = ["وثائقي FHD", "الطبيعة 4K", "التاريخ HD"]
        let misc = ["منوعات HD", "طبخ FHD", "سفر HD"]
        var n = 100
        for (cat, list) in [("1", sports), ("2", news), ("3", movies), ("4", kids), ("5", docs), ("6", misc)] {
            for name in list {
                n += 1
                c.live.append(Channel(id: "c\(n)", name: name, logo: nil, categoryId: cat, url: sampleStream,
                                      epgId: "c\(n)", number: n, streamId: nil))
            }
        }
        c.movieCats = [Category(id: "m1", name: "أكشن"), Category(id: "m2", name: "دراما"), Category(id: "m3", name: "كوميديا"), Category(id: "m4", name: "خيال علمي")]
        let titles = ["رحلة إلى المجهول", "المدينة الصامتة", "آخر الحراس", "الصحراء الذهبية", "ظلال الماضي", "العاصفة",
                      "البحر الأزرق", "وادي النجوم", "الطريق الطويل", "ليلة القدر", "الفارس الأخير", "جزيرة الأسرار",
                      "خلف الجدار", "سباق الزمن", "القلعة", "النجم الساطع"]
        for (i, t) in titles.enumerated() {
            c.movies.append(Movie(id: "v\(i)", name: t, poster: nil, categoryId: "m\(i % 4 + 1)", url: sampleStream,
                                  rating: String(format: "%.1f", 6.5 + Double(i % 7) * 0.4), streamId: nil))
        }
        c.seriesCats = [Category(id: "s1", name: "دراما"), Category(id: "s2", name: "كوميديا")]
        let shows = ["بيت العائلة", "أيام الدراسة", "المحقق", "رحلة الصيف", "الحي القديم", "أسرار المدينة", "الطاهي", "الملعب"]
        for (i, s) in shows.enumerated() {
            let eps = (1...8).map { e in
                Episode(id: "e\(i)-\(e)", title: "الحلقة \(e)", season: e <= 5 ? 1 : 2, number: e <= 5 ? e : e - 5,
                        url: sampleStream, plot: "وصف قصير للحلقة \(e) من \(s).", image: nil)
            }
            c.series.append(Series(id: "s\(i)", name: s, poster: nil, categoryId: "s\(i % 2 + 1)",
                                   plot: "مسلسل عربي من \(eps.count) حلقات.", rating: "7.\(i)", seriesId: nil, episodes: eps))
        }
        c.updated = Date()
        c.expiry = Date().addingTimeInterval(23 * 86400 + 3600)
        c.maxConnections = 2
        return c
    }()

    /// Sample guide: one programme now and one next for every channel.
    static func guide(for c: Catalog) -> [String: [EPGItem]] {
        let shows = ["الدوري · الجولة 12", "ملخص الأسبوع", "نشرة المساء", "فيلم السهرة", "برنامج الصباح", "وثائقي: المحيطات", "كرتون", "مباشر من الملعب"]
        let now = Date()
        var out: [String: [EPGItem]] = [:]
        for (i, ch) in c.live.enumerated() {
            let start = now.addingTimeInterval(-Double(600 + i * 337 % 2400))
            let end = start.addingTimeInterval(3600)
            out[ch.epgId ?? ch.id] = [
                EPGItem(title: shows[i % shows.count], start: start, end: end, desc: ""),
                EPGItem(title: shows[(i + 3) % shows.count], start: end, end: end.addingTimeInterval(3600), desc: ""),
            ]
        }
        return out
    }
}
