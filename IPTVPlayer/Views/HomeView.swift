import SwiftUI

/// First screen: top 3 matches (live or within two days), then your recent channels and unfinished movies.
struct HomeView: View {
    @ObservedObject private var matches = MatchesService.shared
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var epg = EPGService.shared
    @ObservedObject private var quality = QualityStore.shared
    @State private var pickFor: Match?
    @State private var play: PlayItem?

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
            ScrollView {
                VStack(alignment: .leading, spacing: 44.k) {
                    // Matches
                    VStack(alignment: .leading, spacing: 8.k) {
                        Text("أبرز المباريات".tw).font(.th(44, .medium))
                        Text("مباشر الحين أو خلال اليومين الجاية").font(.th(24)).foregroundStyle(.secondary)
                    }
                    if matches.top.isEmpty {
                        HStack(spacing: 16.k) {
                            if matches.loading { ProgressView() }
                            Text(matches.loading ? "جاري جلب المباريات…" : "ما فيه مباريات بارزة خلال اليومين الجاية")
                                .font(.th(28)).foregroundStyle(.secondary)
                        }
                        .frame(height: 300.k)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 40.k) {
                                ForEach(matches.top) { m in
                                    Button { pickFor = m } label: { MatchCard(match: m) }
                                        .cardButton()
                                }
                            }
                            .padding(.vertical, 20.k)
                        }
                        .tvFocusSection()
                    }

                    channelRow("آخر القنوات".tw, recents)
                    if !continueMovies.isEmpty {
                        Text("متابعة المشاهدة".tw).font(.th(38, .medium))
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
                    channelRow("قنواتك المفضلة".tw, favChannels)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 60.k)
                .padding(.vertical, 40.k)
            }
            .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
        }
        .onAppear { matches.refresh() }
        .task {
            // Keep live scores fresh while the home screen is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 90 * 1_000_000_000)
                if matches.top.contains(where: { $0.state == .live }) { matches.refresh(force: true) } else { matches.refresh() }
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

    @ViewBuilder
    private func channelRow(_ title: String, _ list: [Channel]) -> some View {
        if !list.isEmpty {
            Text(title).font(.th(38, .medium))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 36.k) {
                    ForEach(list) { ch in
                        Button { play = .live(ch, list: list) } label: {
                            VStack(spacing: 10.k) {
                                RemoteImage(url: ch.logo, maxPixel: 240, contentMode: .fit) { Image(systemName: "tv").font(.largeTitle) }
                                    .frame(width: 190.k, height: 110.k)
                                Text(ch.name).font(.th(24, .medium)).lineLimit(1)
                                QualityBadge(quality: quality.quality(ch))
                            }
                            .frame(width: 250.k, height: 220.k)
                        }
                        .cardButton()
                    }
                }
                .padding(.vertical, 30.k)
            }
        }
    }
}

struct MatchCard: View {
    let match: Match

    private var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(match.date) { return "اليوم" }
        if cal.isDateInTomorrow(match.date) { return "بكرة" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar")
        f.dateFormat = "EEEE"
        return f.string(from: match.date)
    }

    var body: some View {
        VStack(spacing: 18.k) {
            HStack {
                Text(match.league).font(.th(22, .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if match.state == .live {
                    HStack(spacing: 8.k) {
                        Circle().fill(.red).frame(width: 12.k, height: 12.k)
                        Text("مباشر").font(.th(22, .medium))
                    }
                    .padding(.horizontal, 12.k).padding(.vertical, 4.k)
                    .background(Color.red.opacity(0.22), in: Capsule())
                }
            }

            HStack(alignment: .center, spacing: 10.k) {
                TeamView(team: match.home)
                VStack(spacing: 6.k) {
                    if match.state == .live {
                        HStack(spacing: 12.k) {
                            Text(match.home.score ?? "0")
                            Text("-").foregroundStyle(.secondary)
                            Text(match.away.score ?? "0")
                        }
                        .font(.th(54, .medium).monospacedDigit())
                        Text(match.clock).font(.th(22)).foregroundStyle(.red)
                    } else {
                        Text(Fmt.time.string(from: match.date)).font(.th(40, .medium))
                        Text(dayLabel).font(.th(22)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 150.k)
                TeamView(team: match.away)
            }
        }
        .padding(28.k)
        .frame(width: 560.k, height: 310.k)
        .background(
            LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)
        )
    }
}

private struct TeamView: View {
    let team: Team
    var body: some View {
        VStack(spacing: 12.k) {
            RemoteImage(url: team.logo, maxPixel: 240, contentMode: .fit) {
                Image(systemName: "shield.fill").font(.system(size: 60.k)).foregroundStyle(.secondary)
            }
            .frame(width: 110.k, height: 110.k)
            Text(MatchesService.arabic(team.name)).font(.th(25, .medium)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Choose a channel for a match: sports channels first, and those matching the match's broadcasters on top.
struct MatchChannelPicker: View {
    let match: Match
    let onPick: (Channel, [Channel]) -> Void
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var quality = QualityStore.shared
    @ObservedObject private var store = AppStore.shared

    private static let sportWords = ["sport", "رياض", "bein", "ssc", "alkass", "الكاس", "ad sport", "dubai sport", "abu dhabi sport",
                                     "shahid", "thmanyah", "ثمانية", "espn", "sky sport", "bt sport", "tnt sport", "dazn", "canal+ sport", "supersport"]

    private var channels: [Channel] {
        let cats = Dictionary(lib.catalog.liveCats.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { a, _ in a })
        let tv = match.broadcasts.map { $0.lowercased() }
        let saudi = match.leagueSlug.hasPrefix("ksa") ? ["ssc", "thmanyah", "ثمانية", "shahid"] : []
        func score(_ c: Channel) -> Int {
            let name = c.name.lowercased(), cat = cats[c.categoryId] ?? ""
            var s = 0
            if tv.contains(where: { !$0.isEmpty && name.contains($0) }) { s += 200 }
            if saudi.contains(where: { name.contains($0) }) { s += 150 }
            if Self.sportWords.contains(where: { name.contains($0) || cat.contains($0) }) { s += 100 }
            s += (quality.quality(c)?.tier ?? 0) * 5
            return s
        }
        return lib.catalog.live.map { ($0, score($0)) }.filter { $0.1 >= 100 }
            .sorted { $0.1 > $1.1 }.prefix(80).map { $0.0 }
    }

    var body: some View {
        let list = channels
        VStack(alignment: .leading, spacing: 24.k) {
            Text("\(MatchesService.arabic(match.home.name)) × \(MatchesService.arabic(match.away.name))").font(.th(44, .medium))
            Text(match.broadcasts.isEmpty ? "اختر قناة رياضية" : "الناقل: " + match.broadcasts.joined(separator: "، "))
                .font(.th(26)).foregroundStyle(.secondary)
            if list.isEmpty {
                EmptyState(icon: "sportscourt", text: "ما لقيت قنوات رياضية في اشتراكك.\nدوّرها من تبويب المباشر.")
            } else {
                List(list) { ch in
                    Button { onPick(ch, list) } label: {
                        ChannelRow(channel: ch, now: EPGService.shared.now(ch), isFav: store.isFav("live", ch.id), quality: quality.quality(ch))
                    }
                    .listButton()
                }
            }
        }
        .padding(60.k)
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
    }
}
