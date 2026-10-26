import SwiftUI

/// Home: calm animated background, greeting + clock, your channels and shows,
/// and small match cards at the bottom.
struct HomeView: View {
    @ObservedObject private var matches = MatchesService.shared
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var pickFor: Match?
    @State private var play: PlayItem?
    @State private var appeared = false

    private var recents: [Channel] { store.recents.compactMap { lib.channelById[$0] } }
    private var continueMovies: [Movie] {
        let p = "\(store.active?.id ?? "")|movie-"
        return store.resume.keys.filter { $0.hasPrefix(p) }.compactMap { lib.movieById[String($0.dropFirst(p.count))] }
    }
    private var favChannels: [Channel] {
        let p = "\(store.active?.id ?? "")|live|"
        return store.favorites.filter { $0.hasPrefix(p) }.compactMap { lib.channelById[String($0.dropFirst(p.count))] }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CalmBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 46.k) {
                        HStack(alignment: .center) {
                            HomeHeader()
                            Spacer(minLength: 30.k)
                            SubscriptionBadge()
                        }
                        .reveal(appeared, 0)

                        channelRow("آخر القنوات".tw, recents).reveal(appeared, 1)

                        if !continueMovies.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("متابعة المشاهدة".tw).font(.th(34, .medium))
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 40.k) {
                                        ForEach(continueMovies) { m in
                                            NavigationLink(value: m) { PosterCard(title: m.name, poster: m.poster, progress: 0.5) }
                                                .cardButton()
                                        }
                                    }
                                    .padding(.vertical, 30.k)
                                }
                            }
                            .reveal(appeared, 2)
                        }

                        channelRow("قنواتك المفضلة".tw, favChannels).reveal(appeared, 3)

                        matchesSection.reveal(appeared, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 70.k)
                    .padding(.vertical, 50.k)
                }
            }
            .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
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
                pickFor = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { play = .live(ch, list: list) }
            }
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }

    // MARK: Sections
    @ViewBuilder
    private func channelRow(_ title: String, _ list: [Channel]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.th(34, .medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 34.k) {
                        ForEach(list) { ch in
                            Button { play = .live(ch, list: list) } label: { ChannelTile(channel: ch) }
                                .cardButton()
                        }
                    }
                    .padding(.vertical, 30.k)
                }
            }
        }
    }

    @ViewBuilder
    private var matchesSection: some View {
        VStack(alignment: .leading, spacing: 6.k) {
            HStack(alignment: .firstTextBaseline, spacing: 16.k) {
                Text("مباريات اليوم وبكرة".tw).font(.th(30, .medium))
                if matches.loading { ProgressView().scaleEffect(0.7) }
            }
            Text("اضغط على المباراة وأوديك للقنوات اللي تنقلها").font(.th(22)).foregroundStyle(.secondary)
            if matches.top.isEmpty {
                Text(matches.loading ? "جاري جلب المباريات…" : "ما فيه مباريات بارزة خلال اليومين الجاية")
                    .font(.th(24)).foregroundStyle(.tertiary).padding(.vertical, 20.k)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 28.k) {
                        ForEach(matches.top) { m in
                            Button { pickFor = m } label: { MatchChip(match: m) }
                                .cardButton()
                        }
                    }
                    .padding(.vertical, 24.k)
                }
                .tvFocusSection()
            }
        }
    }
}

// MARK: - Pieces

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
            .fill(c.opacity(0.22))
            .frame(width: s.width * r, height: s.width * r)
            .blur(radius: s.width * 0.09)
            .position(x: s.width * x, y: s.height * y)
    }
}

struct HomeHeader: View {
    private var greeting: (String, String) {
        let h = Calendar.current.component(.hour, from: Date())
        if h >= 4 && h < 12 { return ("صباح الخير", "sun.max.fill") }
        if h >= 12 && h < 18 { return ("مساء الخير", "sun.haze.fill") }
        return ("مساء الخير", "moon.stars.fill")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(alignment: .center, spacing: 22.k) {
                Image(systemName: greeting.1).font(.system(size: 44.k)).foregroundStyle(Theme.accent.opacity(0.9))
                VStack(alignment: .leading, spacing: 6.k) {
                    Text(greeting.0).font(.th(58, .medium))
                    Text("\(Fmt.time.string(from: ctx.date)) · \(Self.day(ctx.date)) · \(Self.hijri(ctx.date))")
                        .font(.th(26)).foregroundStyle(.secondary)
                }
            }
        }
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
}

/// Subscription name and days left, e.g. "اشتراك البيت · باقي 23 يوم".
struct SubscriptionBadge: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        if let acc = store.active {
            let info = Self.status(lib.catalog.expiry, isM3U: acc.kind == .m3u)
            HStack(spacing: 14.k) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 34.k)).foregroundStyle(info.color)
                VStack(alignment: .leading, spacing: 2.k) {
                    Text(acc.name).font(.th(22, .medium)).lineLimit(1)
                    Text(info.text).font(.th(20)).foregroundStyle(info.color)
                }
            }
            .padding(.horizontal, 22.k).padding(.vertical, 12.k)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }

    static func status(_ expiry: Date?, isM3U: Bool) -> (text: String, color: Color) {
        guard let exp = expiry else { return (isM3U ? "قائمة M3U" : "بدون تاريخ انتهاء", .secondary) }
        let days = Int((exp.timeIntervalSinceNow / 86400).rounded(.up))
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "d MMMM"
        let date = f.string(from: exp)
        let color: Color = days <= 3 ? .red : (days <= 14 ? .orange : .green)
        switch days {
        case ..<1 where exp < Date(): return ("انتهى الاشتراك", .red)
        case ..<1: return ("ينتهي اليوم", .red)
        case 1: return ("باقي يوم واحد · \(date)", color)
        case 2: return ("باقي يومين · \(date)", color)
        case 3...10: return ("باقي \(days) أيام · \(date)", color)
        default: return ("باقي \(days) يوم · \(date)", color)
        }
    }
}

/// Channel card on home: logo, name, what's on now, quality.
struct ChannelTile: View {
    let channel: Channel
    var body: some View {
        VStack(spacing: 10.k) {
            RemoteImage(url: channel.logo, maxPixel: 260, contentMode: .fit) { Image(systemName: "tv").font(.system(size: 44.k)) }
                .frame(width: 190.k, height: 100.k)
            Text(channel.name).font(.th(24, .medium)).lineLimit(1)
            ChannelNow(channel: channel).lineLimit(1)
            ChannelQuality(channel: channel)
        }
        .padding(.horizontal, 14.k)
        .frame(width: 290.k, height: 260.k)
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
        .background(Color.white.opacity(0.05))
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

/// Finds the channels whose programme guide lists the match (team names around kick-off),
/// then shows the other sports channels below.
struct MatchChannelPicker: View {
    let match: Match
    let onPick: (Channel, [Channel]) -> Void
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var found: [Channel] = []
    @State private var scores: [String: Int] = [:]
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
        let foundIds = Set(found.map { $0.id })
        let others = cands.filter { !foundIds.contains($0.id) }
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
                    if !found.isEmpty {
                        Section("تنقل المباراة حسب دليل البرامج".tw) {
                            ForEach(found) { ch in row(ch, found) }
                        }
                    }
                    Section("قنوات رياضية أخرى".tw) {
                        ForEach(others) { ch in row(ch, others) }
                    }
                }
            }
        }
        .padding(60.k)
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
        .task { await scan(cands) }
    }

    private func row(_ ch: Channel, _ list: [Channel]) -> some View {
        Button { onPick(ch, list) } label: { ChannelRow(channel: ch, isFav: store.isFav("live", ch.id)) }
            .listButton()
    }

    private func status(_ total: Int) -> String {
        if scanning { return "أدوّر في دليل البرامج عن القنوات اللي تنقلها… (\(checked)/\(total))" }
        if found.isEmpty { return "ما لقيت المباراة في دليل البرامج. هذي القنوات الرياضية في اشتراكك." }
        return "لقيتها على \(found.count) قناة"
    }

    // MARK: Guide search
    private func scan(_ cands: [Channel]) async {
        let home = Self.tokens(match.home.name), away = Self.tokens(match.away.name)
        let from = match.date.addingTimeInterval(-40 * 60), to = match.date.addingTimeInterval(150 * 60)
        let batches = stride(from: 0, to: cands.count, by: 6).map { Array(cands[$0..<min($0 + 6, cands.count)]) }
        for batch in batches {
            if Task.isCancelled { return }
            let results: [(Channel, Int)] = await withTaskGroup(of: (Channel, Int).self) { group in
                for ch in batch {
                    group.addTask {
                        let items = await EPGService.shared.fetch(ch)
                        return (ch, Self.score(items, home: home, away: away, from: from, to: to))
                    }
                }
                var out: [(Channel, Int)] = []
                for await r in group { out.append(r) }
                return out
            }
            checked += batch.count
            for (ch, s) in results where s > 0 { scores[ch.id] = s; found.append(ch) }
            found.sort { (scores[$0.id] ?? 0) > (scores[$1.id] ?? 0) }
        }
        scanning = false
    }

    /// 2 = both teams in a programme around kick-off, 1 = one team, 0 = none.
    static func score(_ items: [EPGItem], home: [String], away: [String], from: Date, to: Date) -> Int {
        var best = 0
        for it in items where it.end > from && it.start < to {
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
        let common: Set<String> = ["united", "city", "club", "real", "sporting", "athletic", "fc"]
        for w in stripped.split(separator: " ") where w.count >= 4 && !common.contains(String(w)) { t.insert(String(w)) }
        let ar = MatchesService.arabic(name)
        if ar != name {
            t.insert(ar)
            if ar.hasPrefix("ال"), ar.count > 4 { t.insert(String(ar.dropFirst(2))) }
        }
        return Array(t)
    }
}
