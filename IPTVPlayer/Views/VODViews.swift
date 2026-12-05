import SwiftUI

// MARK: Movies

struct MoviesView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var wp = WatchProgress.shared
    @State private var selected = "__all"
    @State private var demoOpen = false
    @State private var play: PlayItem?

    private var categories: [Category] {
        var c: [Category] = []
        if !favs.isEmpty { c.append(Category(id: "__fav", name: "المفضلة")) }
        c.append(Category(id: "__all", name: "كل الأفلام"))
        return c + lib.catalog.movieCats
    }
    private var favs: [Movie] {
        let p = "\(store.active?.id ?? "")|movie|"
        return store.favorites.filter { $0.hasPrefix(p) }.compactMap { lib.movieById[String($0.dropFirst(p.count))] }
    }
    private var movies: [Movie] {
        switch selected {
        case "__fav": return favs
        case "__all": return lib.catalog.movies
        default: return lib.movies(selected)
        }
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0.k) {
                CategoryColumn(items: categories, selected: $selected)
                    .frame(width: 520.k)
                let list = movies
                let cont = selected == "__all" ? wp.row("movie") : []
                if list.isEmpty && cont.isEmpty {
                    LibraryEmpty(icon: "film", empty: selected == "__all" ? "ما فيه أفلام في اشتراكك" : "ما فيه أفلام في هذا التصنيف",
                                 failed: "ما قدرنا نحمّل الأفلام") { PosterSkeletonGrid() }
                } else {
                    ScrollView {
                        ContinueRow(title: "كمّل فيلمك", entries: cont, onOpen: { e in
                            play = .movie(lib.movieById[e.itemId] ?? Movie(id: e.itemId, name: e.name, poster: e.poster, categoryId: "",
                                                                          url: e.url, rating: nil, streamId: nil))
                        }, onRemove: { wp.remove($0) })
                        LazyVGrid(columns: posterColumns, spacing: 50.k) {
                            ForEach(list) { m in
                                NavigationLink(value: m) {
                                    PosterCard(title: m.name, poster: m.poster, rating: m.rating.flatMap(ratingText),
                                               progress: store.resumeTime("movie-" + m.id) > 0 ? wp.fraction("movie-" + m.id) : 0)
                                }
                                .cardButton()
                            }
                        }
                        .padding(40.k)
                    }
                    .tvFocusSection()
                }
            }
            .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
            .navigationDestination(isPresented: $demoOpen) {
                if let m = lib.catalog.movies.first { MovieDetailView(movie: m) }
            }
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
        .onAppear { if Demo.on, Demo.open == "movie" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { demoOpen = true } } }
    }
}

/// "7.4" from the provider's rating (some send it out of 100). nil when there is none.
func ratingText(_ r: String) -> String? {
    guard let v = Double(r), v > 0 else { return nil }
    return String(format: "%.1f", v > 10 ? v / 10 : v)
}

struct MovieDetailView: View {
    let movie: Movie
    @ObservedObject private var store = AppStore.shared
    @State private var info = XtreamClient.VodInfo()
    @State private var play: PlayItem?
    @State private var fromStart = false

    var body: some View {
        let resume = store.resumeTime("movie-" + movie.id)
        ZStack {
            RemoteImage(url: info.backdrop ?? movie.poster, maxPixel: 1280) { Color.clear }
                .ignoresSafeArea()
                .blur(radius: info.backdrop == nil ? 40 : 0)
                .overlay(LinearGradient(colors: [.black.opacity(0.95), .black.opacity(0.55)], startPoint: .trailing, endPoint: .leading).ignoresSafeArea())

            HStack(alignment: .top, spacing: 70.k) {
                PosterCard(title: movie.name, poster: movie.poster)
                    .clipShape(RoundedRectangle(cornerRadius: 16.k, style: .continuous))
                    .scaleEffect(UI.phone ? 1 : 1.25)
                    .padding(.top, UI.phone ? 0 : 50.k)
                VStack(alignment: .leading, spacing: 22.k) {
                    Text(movie.name).font(.th(60, .medium)).lineLimit(2)
                    HStack(spacing: 24.k) {
                        if let r = movie.rating.flatMap(ratingText) { RatingLabel(value: r) }
                        if let y = info.year { Text(y) }
                        if let d = info.duration { Text(d) }
                        if let g = info.genre { Text(g).lineLimit(1) }
                    }
                    .foregroundStyle(.secondary)
                    if let p = info.plot { Text(p).font(.th(29)).lineLimit(UI.phone ? 3 : 6).foregroundStyle(.secondary) }
                    if let c = info.cast { Text("بطولة: \(c)").font(.th(29)).lineLimit(2).foregroundStyle(.tertiary) }

                    HStack(spacing: 24.k) {
                        Button { play = .movie(movie) } label: {
                            Label(resume > 0 ? "متابعة من \(Fmt.clock(resume))" : "تشغيل", systemImage: "play.fill")
                        }
                        if resume > 0 {
                            Button { store.setResume("movie-" + movie.id, 0); play = .movie(movie) } label: {
                                Label("من البداية", systemImage: "backward.end.fill")
                            }
                        }
                        Button { store.toggleFav("movie", movie.id) } label: {
                            Label(store.isFav("movie", movie.id) ? "في المفضلة" : "المفضلة",
                                  systemImage: store.isFav("movie", movie.id) ? "star.fill" : "star")
                        }
                    }
                    .padding(.top, UI.phone ? 8.k : 20.k)
                }
                Spacer(minLength: 0)
            }
            .padding(UI.phone ? 40.k : 80.k)
        }
        .task {
            if let sid = movie.streamId, let acc = store.active, acc.kind == .xtream {
                info = await XtreamClient(account: acc, liveFormat: store.settings.liveFormat).vodInfo(sid)
            }
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }
}

// MARK: Series

struct SeriesView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var wp = WatchProgress.shared
    @State private var selected = "__all"
    @State private var demoOpen = false
    @State private var play: PlayItem?

    private var categories: [Category] {
        var c: [Category] = []
        if !favs.isEmpty { c.append(Category(id: "__fav", name: "المفضلة")) }
        c.append(Category(id: "__all", name: "كل المسلسلات"))
        return c + lib.catalog.seriesCats
    }
    private var favs: [Series] {
        let p = "\(store.active?.id ?? "")|series|"
        return store.favorites.filter { $0.hasPrefix(p) }.compactMap { lib.seriesById[String($0.dropFirst(p.count))] }
    }
    private var list: [Series] {
        switch selected {
        case "__fav": return favs
        case "__all": return lib.catalog.series
        default: return lib.series(selected)
        }
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0.k) {
                CategoryColumn(items: categories, selected: $selected)
                    .frame(width: 520.k)
                let items = list
                let cont = selected == "__all" ? wp.row("series") : []
                if items.isEmpty && cont.isEmpty {
                    LibraryEmpty(icon: "rectangle.stack",
                                 empty: selected == "__all" ? "ما فيه مسلسلات في اشتراكك" : "ما فيه مسلسلات في هذا التصنيف",
                                 failed: "ما قدرنا نحمّل المسلسلات") { PosterSkeletonGrid() }
                } else {
                    ScrollView {
                        ContinueRow(title: "كمّل مسلسلك", entries: cont, onOpen: { e in Task { await resume(e) } },
                                    onRemove: { wp.remove($0) })
                        LazyVGrid(columns: posterColumns, spacing: 50.k) {
                            ForEach(items) { s in
                                NavigationLink(value: s) {
                                    PosterCard(title: s.name, poster: s.poster, rating: s.rating.flatMap(ratingText))
                                }
                                .cardButton()
                            }
                        }
                        .padding(40.k)
                    }
                    .tvFocusSection()
                }
            }
            .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
            .navigationDestination(isPresented: $demoOpen) {
                if let s = lib.catalog.series.first { SeriesDetailView(series: s) }
            }
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
        .onAppear { if Demo.on, Demo.open == "series" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { demoOpen = true } } }
    }

    /// Plays the episode a Continue card points at, with its season around it so "next" works.
    @MainActor private func resume(_ e: WatchProgress.Entry) async {
        guard let saved = e.episode else { return }
        let s = lib.seriesById[e.itemId] ?? Series(id: e.itemId, name: e.name, poster: e.poster, categoryId: "",
                                                   plot: nil, rating: nil, seriesId: nil, episodes: nil)
        var all = s.episodes ?? wp.episodesBySeries[s.id] ?? []
        if all.isEmpty, let sid = s.seriesId, let acc = store.active {
            all = (try? await XtreamClient(account: acc, liveFormat: store.settings.liveFormat).seriesEpisodes(sid)) ?? []
        }
        if !all.isEmpty { wp.episodesBySeries[s.id] = all }
        let ep = all.first(where: { $0.id == saved.id }) ?? saved
        let season = all.filter { $0.season == ep.season }
        play = .episode(ep, series: s, list: season.contains(where: { $0.id == ep.id }) ? season : [ep])
    }
}

/// "Continue" row: newest first, tap resumes, long-press (context menu) removes.
struct ContinueRow: View {
    let title: String
    let entries: [WatchProgress.Entry]
    let onOpen: (WatchProgress.Entry) -> Void
    let onRemove: (WatchProgress.Entry) -> Void

    static func subtitle(_ e: WatchProgress.Entry) -> String {
        guard let ep = e.episode else {
            return e.duration > 0 ? "باقي \(Int(((e.duration - e.position) / 60).rounded(.up))) د" : ""
        }
        let se = "م\(ep.season) · ح\(ep.number)"
        return e.position > 0 ? "\(se) · \(ep.title)" : "\(se) · الحلقة التالية"
    }

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 14.k) {
                Text(title).font(.th(36, .medium)).padding(.horizontal, 40.k)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 44.k) {
                        ForEach(entries) { e in
                            VStack(alignment: .leading, spacing: 10.k) {
                                Button { onOpen(e) } label: {
                                    PosterCard(title: e.name, poster: e.poster, progress: e.fraction)
                                }
                                .cardButton()
                                .contextMenu {
                                    Button(role: .destructive) { onRemove(e) } label: {
                                        Label("إزالة من «\(title)»", systemImage: "xmark.circle")
                                    }
                                }
                                Text(Self.subtitle(e)).font(.th(22)).foregroundStyle(.secondary).lineLimit(1)
                                    .frame(width: 240.k, alignment: .leading)
                            }
                        }
                    }
                    .padding(.horizontal, 40.k)
                    .padding(.vertical, 24.k)
                }
            }
            .padding(.top, 30.k)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tvFocusSection()
        }
    }
}

struct SeriesDetailView: View {
    let series: Series
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var wp = WatchProgress.shared
    @State private var episodes: [Episode] = []
    @State private var season = 1
    @State private var loading = true
    @State private var play: PlayItem?

    private var seasons: [Int] { Array(Set(episodes.map { $0.season })).sorted() }
    private var seasonEpisodes: [Episode] { episodes.filter { $0.season == season } }

    var body: some View {
        HStack(alignment: .top, spacing: 60.k) {
            VStack(alignment: .leading, spacing: 20.k) {
                PosterCard(title: series.name, poster: series.poster).clipShape(RoundedRectangle(cornerRadius: 16.k, style: .continuous))
                Text(series.name).font(.th(46, .medium)).lineLimit(2).frame(width: 300.k, alignment: .leading)
                if let p = series.plot { Text(p).font(.th(25)).foregroundStyle(.secondary).lineLimit(UI.phone ? 3 : 8).frame(width: 300.k, alignment: .leading) }
                Button { store.toggleFav("series", series.id) } label: {
                    Label(store.isFav("series", series.id) ? "في المفضلة" : "المفضلة",
                          systemImage: store.isFav("series", series.id) ? "star.fill" : "star")
                }
            }
            .frame(width: 320.k)
            .phoneScroll(.vertical)     // iPhone: poster + text can be taller than the screen
            .frame(width: 320.k)        // keeps the scroll view to the column's width

            VStack(alignment: .leading, spacing: 24.k) {
                if loading {
                    EpisodeSkeletonList()
                } else if episodes.isEmpty {
                    EmptyState(icon: "rectangle.stack", text: "ما لقينا حلقات لهذا المسلسل",
                               detail: "ممكن السيرفر ما رد. جرّب مرة ثانية.", actionTitle: "حاول مرة ثانية") {
                        loading = true
                        Task { await load() }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16.k) {
                            ForEach(seasons, id: \.self) { s in
                                Button { season = s } label: { Text("الموسم \(s)").font(.th(29, season == s ? .medium : .regular)) }
                                    .buttonStyle(.bordered)
                                    .tint(season == s ? Theme.accent : nil)
                            }
                        }
                        .padding(.vertical, 20.k)
                    }
                    .tvFocusSection()
                    List(seasonEpisodes) { e in
                        Button { play = .episode(e, series: series, list: seasonEpisodes) } label: {
                            HStack(spacing: 24.k) {
                                RemoteImage(url: e.image, maxPixel: 320) {
                                    ZStack { placeholderFill; Text(verbatim: "\(e.number)").font(.th(46, .medium)).foregroundStyle(.secondary) }
                                }
                                .frame(width: 200.k, height: 112.k).clipShape(RoundedRectangle(cornerRadius: 10.k, style: .continuous))
                                VStack(alignment: .leading, spacing: 6.k) {
                                    Text("\(e.number). \(e.title)").font(.th(29, .medium)).lineLimit(1)
                                    if let p = e.plot { Text(p).font(.th(25)).foregroundStyle(.secondary).lineLimit(2) }
                                    let r = store.resumeTime("ep-" + e.id)
                                    let pt = wp.point("ep-" + e.id)
                                    if r > 0 {
                                        Text("متابعة من \(Fmt.clock(r))").font(.th(22)).foregroundStyle(Theme.accent)
                                        if let pt, pt.d > 0 { ProgressView(value: progressFraction(r, pt.d)).tint(Theme.accent).frame(maxWidth: 420.k) }
                                    } else if let pt, isFinished(pt.p, pt.d) {
                                        Text("تمت المشاهدة").font(.th(22)).foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .listButton()
                    }
                    .tvFocusSection()
                }
            }
        }
        .padding(UI.phone ? 30.k : 60.k)
        .task { await load() }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }

    private func load() async {
        if let eps = series.episodes {
            episodes = eps
        } else if let sid = series.seriesId, let acc = store.active {
            episodes = (try? await XtreamClient(account: acc, liveFormat: store.settings.liveFormat).seriesEpisodes(sid)) ?? []
        }
        if !episodes.isEmpty { WatchProgress.shared.episodesBySeries[series.id] = episodes }
        season = seasons.first ?? 1
        loading = false
    }
}

/// The episode list's outline while a series loads. Same measures as an episode row.
struct EpisodeSkeletonList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 30.k) {
            ForEach(0..<5, id: \.self) { i in
                HStack(spacing: 24.k) {
                    RoundedRectangle(cornerRadius: 10.k, style: .continuous).fill(placeholderFill)
                        .frame(width: 200.k, height: 112.k)
                    VStack(alignment: .leading, spacing: 14.k) {
                        Capsule().fill(placeholderFill).frame(width: (i % 2 == 0 ? 380 : 300).k, height: 24.k)
                        Capsule().fill(placeholderFill).frame(width: 520.k, height: 16.k)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.top, 30.k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .modifier(Breathing())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("جاري تحميل الحلقات")
    }
}
