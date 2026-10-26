import SwiftUI

/// Home: greeting with your name, three big glass cards (Live / Series / Movies),
/// and the upcoming matches with the channel that shows each one.
struct HomeView: View {
    @Binding var tab: Int
    @ObservedObject private var matches = MatchesService.shared
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var pickFor: Match?
    @State private var reopenMatch: Match?
    @State private var play: PlayItem?
    @State private var showAllMatches = false
    @State private var appeared = false

    private var continueMovie: Movie? {
        let p = "\(store.active?.id ?? "")|movie-"
        return store.resume.keys.filter { $0.hasPrefix(p) }.compactMap { lib.movieById[String($0.dropFirst(p.count))] }.first
    }
    private var moviePoster: String? { (continueMovie ?? lib.catalog.movies.first { $0.poster != nil })?.poster }
    private var seriesPoster: String? { lib.catalog.series.first { $0.poster != nil }?.poster }

    var body: some View {
        ZStack {
            CalmBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 40.k) {
                    Greeting().reveal(appeared, 0)

                    HStack(spacing: 30.k) {
                        Button { tab = 1 } label: {
                            BigCard(title: "البث المباشر".tw, subtitle: "قنواتك في مكان واحد",
                                    detail: "\(lib.catalog.live.count) قناة", icon: "tv", badge: "مباشر الآن") { LiveArt() }
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34))

                        Button { tab = 3 } label: {
                            BigCard(title: "المسلسلات".tw, subtitle: "حكايات تستحق المتابعة",
                                    detail: "\(lib.catalog.series.count) مسلسل", icon: "film.stack", badge: nil) {
                                PosterArt(url: seriesPoster, colors: [Color(red: 0.25, green: 0.15, blue: 0.45), Color(red: 0.08, green: 0.05, blue: 0.18)])
                            }
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34))

                        Button { tab = 2 } label: {
                            BigCard(title: "الأفلام".tw, subtitle: continueMovie.map { "كمّل: \($0.name)" } ?? "ليلتك تبدأ بفيلم",
                                    detail: "\(lib.catalog.movies.count) فيلم", icon: "film", badge: nil) {
                                PosterArt(url: moviePoster, colors: [Color(red: 0.75, green: 0.42, blue: 0.2), Color(red: 0.2, green: 0.08, blue: 0.06)])
                            }
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34))
                    }
                    .tvFocusSection()
                    .reveal(appeared, 1)

                    VStack(alignment: .leading, spacing: 4.k) {
                        HStack {
                            Text("المباريات القادمة".tw).font(.th(36, .medium))
                            if matches.loading { ProgressView().scaleEffect(0.7) }
                            Spacer()
                            if !matches.all.isEmpty {
                                Button { showAllMatches = true } label: {
                                    Label("عرض الكل", systemImage: "chevron.left").font(.th(24))
                                }
                                .buttonStyle(GlassButtonStyle(radius: 18))
                            }
                        }
                        if matches.top.isEmpty {
                            Text(matches.loading ? "جاري جلب المباريات…" : "ما فيه مباريات بارزة خلال اليومين الجاية")
                                .font(.th(24)).foregroundStyle(.tertiary).padding(.vertical, 20.k)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 26.k) {
                                    ForEach(matches.top) { m in
                                        Button { pickFor = m } label: { MatchCard(match: m) }
                                            .buttonStyle(GlassButtonStyle(radius: 26))
                                    }
                                }
                                .padding(.vertical, 26.k).padding(.horizontal, 12.k)
                            }
                            .tvFocusSection()
                        }
                    }
                    .reveal(appeared, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 60.k)
                .padding(.vertical, 30.k)
            }
        }
        .onAppear {
            matches.refresh()
            withAnimation(.easeOut(duration: 0.7)) { appeared = true }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 90 * 1_000_000_000)
                matches.refresh(force: matches.top.contains { $0.state == .live })
            }
        }
        .sheet(isPresented: $showAllMatches) {
            AllMatchesView { m in
                showAllMatches = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pickFor = m }
            }
        }
        .sheet(item: $pickFor) { m in
            MatchChannelPicker(match: m) { ch, list in
                reopenMatch = m
                pickFor = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { play = .live(ch, list: list) }
            }
        }
        // Back from the player: return to the same channel list for that match (no new search).
        .fullScreenCover(item: $play, onDismiss: {
            if let m = reopenMatch {
                reopenMatch = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pickFor = m }
            }
        }) { PlayerScreen(item: $0) }
    }
}

// MARK: - Greeting

struct Greeting: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared

    private var greeting: (String, String) {
        let h = Calendar.current.component(.hour, from: Date())
        if h >= 4 && h < 12 { return ("صباح الخير", "sun.max.fill") }
        if h >= 12 && h < 18 { return ("مساء الخير", "sun.haze.fill") }
        return ("مساء الخير", "moon.stars.fill")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20.k) {
            Image(systemName: greeting.1).font(.system(size: 48.k)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4.k) {
                let name = store.settings.userName.trimmingCharacters(in: .whitespaces)
                Text(name.isEmpty ? greeting.0 : "\(greeting.0)، \(name)").font(.th(56, .medium))
                Text("كل ما تحب، في مكان واحد").font(.th(26)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 20.k)
            if let acc = store.active {
                let s = SubscriptionStatus.make(lib.accountInfo?.expiry ?? lib.catalog.expiry, isM3U: acc.kind == .m3u,
                                                known: lib.accountInfo != nil || acc.kind == .m3u)
                pill("person.crop.circle.fill", acc.name, s.text, s.color)
            }
            if let info = lib.accountInfo, let max = info.maxConnections {
                pill("person.2.fill", "الاتصالات", "\(info.activeConnections ?? 0) من \(max)",
                     (info.activeConnections ?? 0) >= max ? .orange : .white)
            }
        }
    }

    private func pill(_ icon: String, _ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 12.k) {
            Image(systemName: icon).font(.system(size: 26.k)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.th(18)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.th(22, .medium)).foregroundStyle(color).lineLimit(1)
            }
        }
        .padding(.horizontal, 22.k).padding(.vertical, 12.k)
        .glass(22)
    }
}

/// Time, Wi-Fi and the profile initial, in the top corner like the system bar.
struct TopCorner: View {
    @ObservedObject private var store = AppStore.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 18.k) {
                Text(Fmt.time.string(from: ctx.date)).font(.th(26, .medium))
                Image(systemName: "wifi").font(.system(size: 24.k))
                ZStack {
                    Circle().fill(Theme.purple.opacity(0.35))
                    if let c = store.settings.userName.trimmingCharacters(in: .whitespaces).first {
                        Text(String(c)).font(.th(28, .medium))
                    } else {
                        Image(systemName: "person.fill").font(.system(size: 26.k))
                    }
                }
                .frame(width: 62.k, height: 62.k)
                .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
            }
            .environment(\.layoutDirection, .rightToLeft)
        }
        .padding(.horizontal, 50.k).padding(.top, 30.k)
        .allowsHitTesting(false)
    }
}

enum SubscriptionStatus {
    static func make(_ expiry: Date?, isM3U: Bool, known: Bool) -> (text: String, color: Color) {
        guard let exp = expiry else {
            if isM3U { return ("قائمة M3U", .secondary) }
            return (known ? "بدون تاريخ انتهاء" : "يجيب البيانات…", .secondary)
        }
        let days = Int((exp.timeIntervalSinceNow / 86400).rounded(.up))
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "d MMMM"
        let date = f.string(from: exp)
        let color: Color = days <= 3 ? .red : (days <= 14 ? .orange : .green)
        if exp < Date() { return ("انتهى الاشتراك", .red) }
        switch days {
        case ..<1: return ("ينتهي اليوم", .red)
        case 1: return ("باقي يوم واحد · \(date)", color)
        case 2: return ("باقي يومين · \(date)", color)
        case 3...10: return ("باقي \(days) أيام · \(date)", color)
        default: return ("باقي \(days) يوم · \(date)", color)
        }
    }
}

// MARK: - Big cards

struct BigCard<Art: View>: View {
    let title: String
    let subtitle: String
    let detail: String
    let icon: String
    let badge: String?
    @ViewBuilder var art: () -> Art

    var body: some View {
        ZStack(alignment: .bottom) {
            art()
            LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 18.k) {
                Image(systemName: icon).font(.system(size: 50.k, weight: .semibold))
                VStack(alignment: .leading, spacing: 4.k) {
                    Text(title).font(.th(48, .medium))
                    Text(subtitle).font(.th(24)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(detail).font(.th(20)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(30.k)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 360.k)
        .clipShape(RoundedRectangle(cornerRadius: 34.k, style: .continuous))
        .overlay(alignment: .topLeading) {
            if let b = badge {
                HStack(spacing: 8.k) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                    Text(b)
                }
                .font(.th(22, .medium))
                .padding(.horizontal, 16.k).padding(.vertical, 8.k)
                .background(Color.red.opacity(0.9), in: Capsule())
                .padding(22.k)
            }
        }
    }
}

/// Night stadium drawn in code (no stock photo needed).
struct LiveArt: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.2), Color(red: 0.08, green: 0.1, blue: 0.3)],
                               startPoint: .top, endPoint: .bottom)
                ForEach(0..<6, id: \.self) { i in
                    Circle().fill(Color.white.opacity(0.55))
                        .frame(width: w * 0.035)
                        .blur(radius: 3)
                        .position(x: w * (0.12 + Double(i) * 0.15), y: h * 0.12)
                }
                Ellipse().fill(Color.white.opacity(0.12)).frame(width: w * 1.2, height: h * 0.5).blur(radius: 30).position(x: w / 2, y: h * 0.2)
                // pitch
                Path { p in
                    p.move(to: CGPoint(x: w * 0.12, y: h))
                    p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.45))
                    p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.45))
                    p.addLine(to: CGPoint(x: w * 0.88, y: h))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.45, blue: 0.2), Color(red: 0.08, green: 0.3, blue: 0.12)],
                                     startPoint: .top, endPoint: .bottom))
                Path { p in
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.45)); p.addLine(to: CGPoint(x: w * 0.5, y: h))
                }
                .stroke(Color.white.opacity(0.45), lineWidth: 2)
                Ellipse().stroke(Color.white.opacity(0.45), lineWidth: 2)
                    .frame(width: w * 0.16, height: h * 0.12).position(x: w * 0.5, y: h * 0.7)
            }
        }
    }
}

/// A poster from your library, with a soft color fallback.
struct PosterArt: View {
    let url: String?
    let colors: [Color]
    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if url != nil {
                RemoteImage(url: url, maxPixel: 900) { Color.clear }
                    .scaledToFill()
                    .overlay(LinearGradient(colors: [colors[0].opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipped()
    }
}

/// Deep purple background with slowly drifting glows.
struct CalmBackground: View {
    @State private var phase = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.06, green: 0.05, blue: 0.16), Color(red: 0.03, green: 0.03, blue: 0.09)],
                               startPoint: .top, endPoint: .bottom)
                blob(Color(red: 0.45, green: 0.32, blue: 0.95), g.size, x: phase ? 0.18 : 0.32, y: phase ? 0.18 : 0.06, r: 0.6)
                blob(Color(red: 0.25, green: 0.3, blue: 0.85), g.size, x: phase ? 0.85 : 0.7, y: phase ? 0.85 : 0.98, r: 0.5)
                blob(Color(red: 0.6, green: 0.25, blue: 0.75), g.size, x: phase ? 0.62 : 0.48, y: phase ? 0.4 : 0.58, r: 0.4)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) { phase.toggle() }
        }
    }

    private func blob(_ c: Color, _ s: CGSize, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        Circle()
            .fill(c.opacity(0.28))
            .frame(width: s.width * r, height: s.width * r)
            .blur(radius: s.width * 0.1)
            .position(x: s.width * x, y: s.height * y)
    }
}

// MARK: - Match cards

struct MatchCard: View {
    let match: Match

    private var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(match.date) { return "اليوم" }
        if cal.isDateInTomorrow(match.date) { return "غداً" }
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "EEEE"
        return f.string(from: match.date)
    }

    var body: some View {
        VStack(spacing: 12.k) {
            HStack(spacing: 10.k) {
                Text(match.league).font(.th(20)).foregroundStyle(.secondary).lineLimit(1)
                RemoteImage(url: match.leagueLogo, maxPixel: 80, contentMode: .fit) { EmptyView() }
                    .frame(width: 30.k, height: 30.k)
            }
            HStack(spacing: 8.k) {
                team(match.home)
                Text("vs").font(.th(22)).foregroundStyle(.secondary)
                team(match.away)
            }
            if match.state == .live {
                Text("\(match.home.score ?? "0") - \(match.away.score ?? "0")")
                    .font(.th(44, .medium).monospacedDigit())
                    .environment(\.layoutDirection, .leftToRight)
                Text("مباشر \(match.clock)").font(.th(20, .medium)).foregroundStyle(.red)
                    .padding(.horizontal, 16.k).padding(.vertical, 4.k)
                    .background(Color.red.opacity(0.18), in: Capsule())
            } else {
                Text(Fmt.time.string(from: match.date)).font(.th(42, .medium))
                Text(dayLabel).font(.th(20))
                    .padding(.horizontal, 22.k).padding(.vertical, 4.k)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            BroadcasterBadge(name: match.regional)
        }
        .padding(.horizontal, 20.k).padding(.vertical, 18.k)
        .frame(width: 400.k, height: 330.k)
    }

    private func team(_ t: Team) -> some View {
        VStack(spacing: 8.k) {
            RemoteImage(url: t.logo, maxPixel: 140, contentMode: .fit) {
                Image(systemName: "shield.fill").font(.system(size: 40.k)).foregroundStyle(.secondary)
            }
            .frame(width: 70.k, height: 70.k)
            Text(MatchesService.arabic(t.name)).font(.th(22, .medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The channel that carries the match: "SSC", "beIN SPORTS".
struct BroadcasterBadge: View {
    let name: String?
    var body: some View {
        if let n = name {
            Group {
                if n.lowercased().contains("bein") {
                    HStack(spacing: 0) {
                        Text("bein").font(.system(size: 20.k, weight: .heavy)).padding(.horizontal, 8.k)
                        Text("SPORTS").font(.system(size: 16.k, weight: .bold)).padding(.horizontal, 8.k)
                            .background(Color(red: 0.36, green: 0.13, blue: 0.55))
                    }
                    .background(Color(red: 0.55, green: 0.25, blue: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8.k))
                } else {
                    Text(n).font(.system(size: 22.k, weight: .black)).italic()
                        .padding(.horizontal, 18.k).padding(.vertical, 2.k)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1))
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        } else {
            Color.clear.frame(height: 30.k)
        }
    }
}

/// Every notable match in the next two days.
struct AllMatchesView: View {
    let onPick: (Match) -> Void
    @ObservedObject private var matches = MatchesService.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20.k) {
                Text("كل المباريات القادمة".tw).font(.th(48, .medium))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400.k), spacing: 26.k)], spacing: 30.k) {
                    ForEach(matches.all) { m in
                        Button { onPick(m) } label: { MatchCard(match: m) }
                            .buttonStyle(GlassButtonStyle(radius: 26))
                    }
                }
            }
            .padding(60.k)
        }
        .background(CalmBackground())
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
    }
}

extension View {
    /// Fade + slide in, one section after another.
    func reveal(_ on: Bool, _ index: Int) -> some View {
        self.opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 30)
            .animation(.easeOut(duration: 0.6).delay(Double(index) * 0.08), value: on)
    }
}

// MARK: - Which channels show this match?

/// Remembers search results per match, so going back to the list doesn't search again.
final class MatchScanCache {
    static let shared = MatchScanCache()
    struct Result { var sure: [Channel]; var maybe: [Channel]; var done: Bool; var at: Date }
    var results: [String: Result] = [:]
}

/// Finds the channels that show the match:
/// "sure" = both team names in a programme covering kick-off; the regional broadcaster's channels next;
/// "maybe" = one team in the guide; then other sports channels.
struct MatchChannelPicker: View {
    let match: Match
    let onPick: (Channel, [Channel]) -> Void
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var sure: [Channel] = []
    @State private var maybe: [Channel] = []
    @State private var scanning = true
    @State private var checked = 0

    private static let sportWords = ["sport", "رياض", "bein", "ssc", "alkass", "الكاس", "ad sport", "dubai sport", "abu dhabi sport",
                                     "shahid", "thmanyah", "ثمانية", "espn", "sky sport", "tnt sport", "dazn", "canal+ sport",
                                     "supersport", "eleven", "arena sport", "sport tv", "football", "كرة"]

    private var regionalWords: [String] {
        guard let r = match.regional?.lowercased() else { return [] }
        return r.contains("bein") ? ["bein", "بي ان", "بين سبورت"] : ["ssc", "اس اس سي"]
    }

    /// Sports channels; the regional broadcaster's first.
    private var candidates: [Channel] {
        let cats = Dictionary(lib.catalog.liveCats.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { a, _ in a })
        let regional = regionalWords
        func score(_ c: Channel) -> Int {
            let name = c.name.lowercased(), cat = cats[c.categoryId] ?? ""
            var s = 0
            if regional.contains(where: { name.contains($0) }) { s += 300 }
            if Self.sportWords.contains(where: { name.contains($0) || cat.contains($0) }) { s += 100 }
            return s
        }
        return lib.catalog.live.map { ($0, score($0)) }.filter { $0.1 >= 100 }
            .sorted { $0.1 > $1.1 }.prefix(160).map { $0.0 }
    }

    var body: some View {
        let cands = candidates
        let regional = regionalWords
        let regionalChannels = cands.filter { c in regional.contains { c.name.lowercased().contains($0) } }
        let shown = Set((sure + maybe + regionalChannels).map { $0.id })
        let others = cands.filter { !shown.contains($0.id) }

        VStack(alignment: .leading, spacing: 18.k) {
            // header
            HStack(spacing: 30.k) {
                crest(match.home)
                VStack(spacing: 6.k) {
                    Text("\(MatchesService.arabic(match.home.name)) × \(MatchesService.arabic(match.away.name))").font(.th(40, .medium))
                    Text("\(match.league) · \(Fmt.time.string(from: match.date))").font(.th(24)).foregroundStyle(.secondary)
                    BroadcasterBadge(name: match.regional)
                }
                crest(match.away)
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 14.k) {
                if scanning { ProgressView() }
                Text(status()).font(.th(24)).foregroundStyle(.secondary)
            }

            if cands.isEmpty {
                EmptyState(icon: "sportscourt", text: "ما لقيت قنوات رياضية في اشتراكك.\nدوّرها من تبويب المباشر.")
            } else {
                List {
                    if !sure.isEmpty {
                        Section("✓ تنقل المباراة حسب دليل البرامج") { ForEach(sure) { ch in row(ch, sure) } }
                    }
                    if !regionalChannels.isEmpty, let r = match.regional {
                        Section("قنوات \(r) (الناقل الرسمي)") { ForEach(regionalChannels) { ch in row(ch, regionalChannels) } }
                    }
                    if !maybe.isEmpty {
                        Section("ممكن تنقلها (فريق واحد في الدليل)") { ForEach(maybe) { ch in row(ch, maybe) } }
                    }
                    if !others.isEmpty {
                        Section("قنوات رياضية أخرى") { ForEach(others) { ch in row(ch, others) } }
                    }
                }
            }
        }
        .padding(50.k)
        .glass(40)
        .padding(40.k)
        .background(CalmBackground())
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
        .task { await start(cands) }
    }

    private func crest(_ t: Team) -> some View {
        RemoteImage(url: t.logo, maxPixel: 200, contentMode: .fit) { Image(systemName: "shield.fill").font(.system(size: 60.k)) }
            .frame(width: 110.k, height: 110.k)
    }

    private func row(_ ch: Channel, _ list: [Channel]) -> some View {
        Button { onPick(ch, list) } label: { ChannelRow(channel: ch, isFav: store.isFav("live", ch.id)) }
            .listButton()
    }

    private func status() -> String {
        if scanning { return "أدوّر في دليل البرامج عن القنوات اللي تنقلها… (\(checked))" }
        if !sure.isEmpty { return "لقيتها مؤكدة على \(sure.count) قناة" }
        if let r = match.regional { return "ما لقيتها مؤكدة في الدليل. الناقل الرسمي \(r)، وقنواته تحت." }
        return "ما لقيتها في دليل البرامج. هذي القنوات الرياضية في اشتراكك."
    }

    // MARK: Guide search
    private func start(_ cands: [Channel]) async {
        if let r = MatchScanCache.shared.results[match.id], r.done, Date().timeIntervalSince(r.at) < 20 * 60 {
            sure = r.sure; maybe = r.maybe; scanning = false; return
        }
        let home = Self.tokens(match.home.name), away = Self.tokens(match.away.name)
        let kickoff = match.date
        let batches = stride(from: 0, to: cands.count, by: 6).map { Array(cands[$0..<min($0 + 6, cands.count)]) }
        for batch in batches {
            if Task.isCancelled { return }
            let results: [(Channel, Int)] = await withTaskGroup(of: (Channel, Int).self) { group in
                for ch in batch {
                    group.addTask {
                        let items = await EPGService.shared.fetch(ch)
                        return (ch, Self.score(items, home: home, away: away, kickoff: kickoff))
                    }
                }
                var out: [(Channel, Int)] = []
                for await r in group { out.append(r) }
                return out
            }
            checked += batch.count
            for (ch, s) in results {
                if s == 2 { sure.append(ch) } else if s == 1 { maybe.append(ch) }
            }
            MatchScanCache.shared.results[match.id] = .init(sure: sure, maybe: maybe, done: false, at: Date())
        }
        scanning = false
        MatchScanCache.shared.results[match.id] = .init(sure: sure, maybe: maybe, done: true, at: Date())
    }

    /// 2 = both teams in a programme that covers kick-off, 1 = one team, 0 = none.
    static func score(_ items: [EPGItem], home: [String], away: [String], kickoff: Date) -> Int {
        var best = 0
        for it in items where it.start <= kickoff.addingTimeInterval(15 * 60) && it.end >= kickoff.addingTimeInterval(20 * 60) {
            let text = (it.title + " " + it.desc).lowercased()
            let h = home.contains { text.contains($0) }, a = away.contains { text.contains($0) }
            best = max(best, (h && a) ? 2 : ((h || a) ? 1 : 0))
        }
        return best
    }

    /// Ways a team may be written in the guide: "Al Hilal", "Hilal", "الهلال", "هلال".
    static func tokens(_ name: String) -> [String] {
        var t = Set<String>()
        let en = name.lowercased()
        t.insert(en)
        let stripped = en.replacingOccurrences(of: "al-", with: "").replacingOccurrences(of: "al ", with: "")
        let common: Set<String> = ["united", "city", "club", "real", "sporting", "athletic", "fc", "saudi"]
        for w in stripped.split(separator: " ") where w.count >= 4 && !common.contains(String(w)) { t.insert(String(w)) }
        let ar = MatchesService.arabic(name)
        if ar != name {
            t.insert(ar)
            if ar.hasPrefix("ال"), ar.count > 4 { t.insert(String(ar.dropFirst(2))) }
        }
        return Array(t)
    }
}
