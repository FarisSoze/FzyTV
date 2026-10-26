import SwiftUI

/// Home: info bar at the top, three big glass cards (Live / Movies / Series),
/// and the upcoming matches below.
struct HomeView: View {
    @Binding var tab: Int
    @ObservedObject private var matches = MatchesService.shared
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var pickFor: Match?
    @State private var reopenMatch: Match?
    @State private var play: PlayItem?
    @State private var appeared = false

    private var lastChannel: Channel? { store.recents.first.flatMap { lib.channelById[$0] } }
    private var continueMovie: Movie? {
        let p = "\(store.active?.id ?? "")|movie-"
        return store.resume.keys.filter { $0.hasPrefix(p) }.compactMap { lib.movieById[String($0.dropFirst(p.count))] }.first
    }

    var body: some View {
        ZStack {
            CalmBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 44.k) {
                    InfoBar().reveal(appeared, 0)

                    HStack(spacing: 36.k) {
                        Button { tab = 1 } label: {
                            HomeCard(icon: "dot.radiowaves.left.and.right", color: Color(red: 0.25, green: 0.75, blue: 0.75),
                                     title: "البث المباشر".tw,
                                     subtitle: "\(lib.catalog.live.count) قناة · \(lib.catalog.liveCats.count) تصنيف",
                                     detail: lastChannel.map { "آخر قناة: \($0.name)" })
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34, tint: Color(red: 0.2, green: 0.6, blue: 0.6)))

                        Button { tab = 2 } label: {
                            HomeCard(icon: "film.stack", color: Color(red: 1.0, green: 0.62, blue: 0.32),
                                     title: "الأفلام".tw,
                                     subtitle: "\(lib.catalog.movies.count) فيلم · \(lib.catalog.movieCats.count) تصنيف",
                                     detail: continueMovie.map { "كمّل: \($0.name)" })
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34, tint: Color(red: 0.8, green: 0.45, blue: 0.2)))

                        Button { tab = 3 } label: {
                            HomeCard(icon: "rectangle.stack.fill", color: Color(red: 0.6, green: 0.55, blue: 1.0),
                                     title: "المسلسلات".tw,
                                     subtitle: "\(lib.catalog.series.count) مسلسل · \(lib.catalog.seriesCats.count) تصنيف",
                                     detail: nil)
                        }
                        .buttonStyle(GlassButtonStyle(radius: 34, tint: Color(red: 0.4, green: 0.35, blue: 0.8)))
                    }
                    .tvFocusSection()
                    .reveal(appeared, 1)

                    matchesSection.reveal(appeared, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 70.k)
                .padding(.vertical, 40.k)
            }
        }
        .onAppear {
            matches.refresh()
            withAnimation(.easeOut(duration: 0.7)) { appeared = true }
        }
        .task {
            // Keep live scores fresh while home is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 90 * 1_000_000_000)
                matches.refresh(force: matches.top.contains { $0.state == .live })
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

    @ViewBuilder
    private var matchesSection: some View {
        VStack(alignment: .leading, spacing: 6.k) {
            HStack(alignment: .firstTextBaseline, spacing: 16.k) {
                Text("المباريات القادمة".tw).font(.th(32, .medium))
                if matches.loading { ProgressView().scaleEffect(0.7) }
            }
            Text("اضغط على المباراة وأوديك للقنوات اللي تنقلها حسب دليل البرامج").font(.th(22)).foregroundStyle(.secondary)
            if matches.top.isEmpty {
                Text(matches.loading ? "جاري جلب المباريات…" : "ما فيه مباريات بارزة خلال اليومين الجاية")
                    .font(.th(24)).foregroundStyle(.tertiary).padding(.vertical, 20.k)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 28.k) {
                        ForEach(matches.top) { m in
                            Button { pickFor = m } label: { MatchChip(match: m) }
                                .buttonStyle(GlassButtonStyle(radius: 24))
                        }
                    }
                    .padding(.vertical, 26.k)
                    .padding(.horizontal, 10.k)
                }
                .tvFocusSection()
            }
        }
    }
}

// MARK: - Top info bar

/// Useful details at a glance: time and dates, subscription, connections, lists.
struct InfoBar: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared

    private var greeting: (String, String) {
        let h = Calendar.current.component(.hour, from: Date())
        if h >= 4 && h < 12 { return ("صباح الخير", "sun.max.fill") }
        if h >= 12 && h < 18 { return ("مساء الخير", "sun.haze.fill") }
        return ("مساء الخير", "moon.stars.fill")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 30.k) {
                HStack(spacing: 18.k) {
                    Image(systemName: greeting.1).font(.system(size: 40.k)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4.k) {
                        Text(greeting.0).font(.th(40, .medium))
                        Text(Fmt.time.string(from: ctx.date)).font(.th(26)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 20.k)
                chip("calendar", "التاريخ", "\(Self.day(ctx.date))\n\(Self.hijri(ctx.date))", .white)
                subscriptionChip
                if let info = lib.accountInfo, let max = info.maxConnections {
                    chip("person.2.fill", "الاتصالات", "\(info.activeConnections ?? 0) من \(max)",
                         (info.activeConnections ?? 0) >= max ? .orange : .white)
                }
                chip("arrow.clockwise", "تحديث القوائم", lib.loading ? "يحدّث الحين…" : Self.ago(lib.catalog.updated), .white)
            }
            .padding(.horizontal, 34.k).padding(.vertical, 22.k)
            .glass(30)
        }
    }

    @ViewBuilder private var subscriptionChip: some View {
        if let acc = store.active {
            let s = SubscriptionStatus.make(lib.accountInfo?.expiry ?? lib.catalog.expiry, isM3U: acc.kind == .m3u,
                                            known: lib.accountInfo != nil || acc.kind == .m3u)
            chip("person.crop.circle.fill", acc.name, s.text, s.color)
        }
    }

    private func chip(_ icon: String, _ label: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12.k) {
            Image(systemName: icon).font(.system(size: 24.k)).foregroundStyle(color.opacity(0.9)).padding(.top, 4.k)
            VStack(alignment: .leading, spacing: 2.k) {
                Text(label).font(.th(19)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.th(22, .medium)).foregroundStyle(color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 300.k, alignment: .leading)
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "EEEE d MMMM"
        return f.string(from: d)
    }
    static func hijri(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.calendar = Calendar(identifier: .islamicUmmAlQura)
        f.dateFormat = "d MMMM yyyy"
        return f.string(from: d)
    }
    static func ago(_ d: Date) -> String {
        guard d > .distantPast else { return "—" }
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "ar"); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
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

// MARK: - Pieces

/// Big home card: icon, title, counts, one useful line.
struct HomeCard: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14.k) {
            Image(systemName: icon)
                .font(.system(size: 54.k, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 100.k, height: 100.k)
                .background(color.opacity(0.16), in: Circle())
            Spacer(minLength: 10.k)
            Text(title).font(.th(46, .medium))
            Text(subtitle).font(.th(24)).foregroundStyle(.secondary)
            Text(detail ?? " ").font(.th(22)).foregroundStyle(color).lineLimit(1)
        }
        .padding(36.k)
        .frame(maxWidth: .infinity, minHeight: 400.k, alignment: .leading)
    }
}

/// Soft colors that drift slowly behind the home screen.
struct CalmBackground: View {
    @State private var phase = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.11), Color(red: 0.02, green: 0.03, blue: 0.05)],
                               startPoint: .top, endPoint: .bottom)
                blob(Color(red: 0.16, green: 0.45, blue: 0.50), g.size, x: phase ? 0.15 : 0.30, y: phase ? 0.20 : 0.05, r: 0.55)
                blob(Color(red: 0.95, green: 0.55, blue: 0.30), g.size, x: phase ? 0.85 : 0.70, y: phase ? 0.80 : 0.95, r: 0.45)
                blob(Color(red: 0.35, green: 0.33, blue: 0.70), g.size, x: phase ? 0.60 : 0.45, y: phase ? 0.35 : 0.55, r: 0.40)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) { phase.toggle() }
        }
    }

    private func blob(_ c: Color, _ s: CGSize, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        Circle()
            .fill(c.opacity(0.24))
            .frame(width: s.width * r, height: s.width * r)
            .blur(radius: s.width * 0.09)
            .position(x: s.width * x, y: s.height * y)
    }
}

/// Small match card: crests, names, time or live score.
struct MatchChip: View {
    let match: Match

    private var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(match.date) { return "اليوم" }
        if cal.isDateInTomorrow(match.date) { return "بكرة" }
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "EEEE"
        return f.string(from: match.date)
    }

    var body: some View {
        VStack(spacing: 10.k) {
            HStack {
                Text(match.league).font(.th(18)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if match.state == .live {
                    HStack(spacing: 6.k) {
                        Circle().fill(.red).frame(width: 9.k, height: 9.k)
                        Text("مباشر \(match.clock)").font(.th(18, .medium)).foregroundStyle(.red)
                    }
                }
            }
            HStack(spacing: 12.k) {
                team(match.home)
                VStack(spacing: 2.k) {
                    if match.state == .live {
                        Text("\(match.home.score ?? "0") - \(match.away.score ?? "0")")
                            .font(.th(34, .medium).monospacedDigit())
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Text(Fmt.time.string(from: match.date)).font(.th(28, .medium))
                        Text(dayLabel).font(.th(18)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 120.k)
                team(match.away)
            }
        }
        .padding(.horizontal, 22.k).padding(.vertical, 16.k)
        .frame(width: 500.k, height: 150.k)
    }

    private func team(_ t: Team) -> some View {
        HStack(spacing: 10.k) {
            RemoteImage(url: t.logo, maxPixel: 120, contentMode: .fit) {
                Image(systemName: "shield.fill").foregroundStyle(.secondary)
            }
            .frame(width: 48.k, height: 48.k)
            Text(MatchesService.arabic(t.name)).font(.th(22, .medium)).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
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

/// Finds the channels whose programme guide lists the match:
/// "sure" = both team names in a programme covering kick-off; "maybe" = one team.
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
                                     "shahid", "thmanyah", "ثمانية", "espn", "sky sport", "bt sport", "tnt sport", "dazn", "canal+ sport",
                                     "supersport", "eleven", "arena sport", "sport tv", "football", "كرة"]

    /// Sports channels, those named after the broadcaster first.
    private var candidates: [Channel] {
        let cats = Dictionary(lib.catalog.liveCats.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { a, _ in a })
        let tv = match.broadcasts.map { $0.lowercased() }
        let saudi = match.leagueSlug.hasPrefix("ksa") ? ["ssc", "thmanyah", "ثمانية", "shahid"] : []
        func score(_ c: Channel) -> Int {
            let name = c.name.lowercased(), cat = cats[c.categoryId] ?? ""
            var s = 0
            if tv.contains(where: { !$0.isEmpty && name.contains($0) }) { s += 200 }
            if saudi.contains(where: { name.contains($0) }) { s += 150 }
            if Self.sportWords.contains(where: { name.contains($0) || cat.contains($0) }) { s += 100 }
            return s
        }
        return lib.catalog.live.map { ($0, score($0)) }.filter { $0.1 >= 100 }
            .sorted { $0.1 > $1.1 }.prefix(150).map { $0.0 }
    }

    var body: some View {
        let cands = candidates
        let shown = Set((sure + maybe).map { $0.id })
        let others = cands.filter { !shown.contains($0.id) }
        VStack(alignment: .leading, spacing: 20.k) {
            Text("\(MatchesService.arabic(match.home.name)) × \(MatchesService.arabic(match.away.name))").font(.th(44, .medium))
            HStack(spacing: 14.k) {
                if scanning { ProgressView() }
                Text(status(cands.count)).font(.th(24)).foregroundStyle(.secondary)
            }
            if cands.isEmpty {
                EmptyState(icon: "sportscourt", text: "ما لقيت قنوات رياضية في اشتراكك.\nدوّرها من تبويب المباشر.")
            } else {
                List {
                    if !sure.isEmpty {
                        Section("تنقل المباراة (الفريقين في دليل البرامج)".tw) { ForEach(sure) { ch in row(ch, sure) } }
                    }
                    if !maybe.isEmpty {
                        Section("ممكن تنقلها (فريق واحد في الدليل)".tw) { ForEach(maybe) { ch in row(ch, maybe) } }
                    }
                    Section("قنوات رياضية أخرى".tw) { ForEach(others) { ch in row(ch, others) } }
                }
            }
        }
        .padding(60.k)
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
        .task { await start(cands) }
    }

    private func row(_ ch: Channel, _ list: [Channel]) -> some View {
        Button { onPick(ch, list) } label: { ChannelRow(channel: ch, isFav: store.isFav("live", ch.id)) }
            .listButton()
    }

    private func status(_ total: Int) -> String {
        if scanning { return "أدوّر في دليل البرامج… (\(checked)/\(total))" }
        if sure.isEmpty && maybe.isEmpty { return "ما لقيت المباراة في دليل البرامج. هذي القنوات الرياضية في اشتراكك." }
        if sure.isEmpty { return "ما لقيت قناة مؤكدة. فيه \(maybe.count) قناة ممكن تنقلها." }
        return "لقيتها مؤكدة على \(sure.count) قناة"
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
