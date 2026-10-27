import SwiftUI

// MARK: Favorites

struct FavoritesView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var epg = EPGService.shared
    @State private var play: PlayItem?

    private func ids(_ kind: String) -> [String] {
        let p = "\(store.active?.id ?? "")|\(kind)|"
        return store.favorites.filter { $0.hasPrefix(p) }.map { String($0.dropFirst(p.count)) }
    }

    var body: some View {
        let channels = ids("live").compactMap { lib.channelById[$0] }
        let movies = ids("movie").compactMap { lib.movieById[$0] }
        let series = ids("series").compactMap { lib.seriesById[$0] }
        NavigationStack {
            if channels.isEmpty && movies.isEmpty && series.isEmpty {
                EmptyState(icon: "star", text: "ما أضفت شي للمفضلة للحين.\nاضغط ضغطة طويلة على أي قناة، أو استخدم زر المفضلة في صفحة الفيلم.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 50.k) {
                        if !channels.isEmpty {
                            Text("القنوات".tw).font(.th(38, .medium))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 40.k) {
                                    ForEach(channels) { ch in
                                        Button { play = .live(ch, list: channels) } label: {
                                            VStack(spacing: 12.k) {
                                                RemoteImage(url: ch.logo, maxPixel: 240, contentMode: .fit) { Image(systemName: "tv").font(.largeTitle) }
                                                    .frame(width: 200.k, height: 120.k)
                                                Text(ch.name).font(.th(25, .medium)).lineLimit(1)
                                                Text(epg.now(ch)?.title ?? " ").font(.th(22)).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            .frame(width: 260.k, height: 220.k)
                                        }
                                        .cardButton()
                                    }
                                }
                                .padding(.vertical, 30.k)
                            }
                        }
                        if !movies.isEmpty {
                            Text("الأفلام".tw).font(.th(38, .medium))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 40.k) {
                                    ForEach(movies) { m in
                                        NavigationLink(value: m) { PosterCard(title: m.name, poster: m.poster) }.cardButton()
                                    }
                                }
                                .padding(.vertical, 30.k)
                            }
                        }
                        if !series.isEmpty {
                            Text("المسلسلات".tw).font(.th(38, .medium))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 40.k) {
                                    ForEach(series) { s in
                                        NavigationLink(value: s) { PosterCard(title: s.name, poster: s.poster) }.cardButton()
                                    }
                                }
                                .padding(.vertical, 30.k)
                            }
                        }
                    }
                    .padding(60.k)
                }
                .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
                .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
            }
        }
        .onAppear { channels.forEach { epg.request($0) } }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }
}

// MARK: Search

struct SearchView: View {
    @ObservedObject private var lib = Library.shared
    @State private var query = ""
    @State private var results: (live: [Channel], movies: [Movie], series: [Series]) = ([], [], [])
    @State private var play: PlayItem?
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40.k) {
                    if query.count < 2 {
                        EmptyState(icon: "magnifyingglass", text: "اكتب اسم قناة أو فيلم أو مسلسل").frame(height: 500.k)
                    } else if results.live.isEmpty && results.movies.isEmpty && results.series.isEmpty {
                        EmptyState(icon: "magnifyingglass", text: "ما لقيت نتائج").frame(height: 500.k)
                    }
                    if !results.live.isEmpty {
                        Text("القنوات".tw).font(.th(38, .medium))
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 30.k) {
                                ForEach(results.live) { ch in
                                    Button { play = .live(ch, list: results.live) } label: {
                                        VStack(spacing: 10.k) {
                                            RemoteImage(url: ch.logo, maxPixel: 220, contentMode: .fit) { Image(systemName: "tv").font(.largeTitle) }
                                                .frame(width: 180.k, height: 110.k)
                                            Text(ch.name).font(.th(25, .medium)).lineLimit(1)
                                        }
                                        .frame(width: 240.k, height: 190.k)
                                    }
                                    .cardButton()
                                }
                            }
                            .padding(.vertical, 30.k)
                        }
                    }
                    if !results.movies.isEmpty {
                        Text("الأفلام".tw).font(.th(38, .medium))
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 40.k) {
                                ForEach(results.movies) { m in
                                    NavigationLink(value: m) { PosterCard(title: m.name, poster: m.poster) }.cardButton()
                                }
                            }
                            .padding(.vertical, 30.k)
                        }
                    }
                    if !results.series.isEmpty {
                        Text("المسلسلات".tw).font(.th(38, .medium))
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 40.k) {
                                ForEach(results.series) { s in
                                    NavigationLink(value: s) { PosterCard(title: s.name, poster: s.poster) }.cardButton()
                                }
                            }
                            .padding(.vertical, 30.k)
                        }
                    }
                }
                .padding(.horizontal, 60.k)
            }
            .searchable(text: $query, prompt: "ابحث في القنوات والأفلام والمسلسلات")
            .onChange(of: query) { q in
                searchTask?.cancel()
                guard q.count >= 2 else { results = ([], [], []); return }
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if Task.isCancelled { return }
                    let r = await lib.search(q)
                    if !Task.isCancelled { results = r }
                }
            }
            .navigationDestination(for: Movie.self) { MovieDetailView(movie: $0) }
            .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }
}

// MARK: Settings

struct SettingsView: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var lib = Library.shared
    @State private var confirmDelete: Account?
    @State private var demoAdd = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section("الحسابات".tw) {
                    ForEach(store.accounts) { a in
                        Button { store.activeId = a.id } label: {
                            HStack {
                                Image(systemName: store.active?.id == a.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(store.active?.id == a.id ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 4.k) {
                                    Text(a.name)
                                    Text(a.kind == .xtream ? "Xtream · \(a.username)" : "M3U").font(.th(25)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contextMenu { Button("حذف الحساب", role: .destructive) { confirmDelete = a } }
                    }
                    NavigationLink { AddAccountView() } label: { Label("إضافة حساب", systemImage: "plus") }
                }

                Section("الملف الشخصي".tw) {
                    TextField("اسمك (يطلع في الرئيسية)", text: $store.settings.userName)
                }

                Section("المباريات".tw) { FollowSettingsRow() }

                Section("التشغيل".tw) {
                    Toggle("إظهار بيانات البث دائماً", isOn: $store.settings.showStats)
                    Toggle("فحص جودة القناة في القائمة (مثل 4K · 50)", isOn: $store.settings.probeQuality)
                    VStack(alignment: .leading, spacing: 12.k) {
                        Text("صيغة البث المباشر").foregroundStyle(.secondary)
                        Picker("صيغة البث المباشر", selection: $store.settings.liveFormat) {
                            Text("TS (أسرع)").tag("ts")
                            Text("HLS (m3u8)").tag("m3u8")
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 12.k) {
                        Text("التخزين المؤقت").foregroundStyle(.secondary)
                        Picker("التخزين المؤقت", selection: $store.settings.bufferMs) {
                            Text("منخفض · تبديل أسرع").tag(500)
                            Text("عادي").tag(1000)
                            Text("عالي · للإنترنت الضعيف").tag(3000)
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("القوائم".tw) {
                    Button { lib.load(store.active, force: true) } label: { Label("تحديث القوائم الحين", systemImage: "arrow.clockwise") }
                    NavigationLink { PhoneLinkView(mode: .backup) } label: { Label("نسخة احتياطية عبر الجوال", systemImage: "iphone.and.arrow.forward") }
                }

                Section("حذف البيانات".tw) {
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("حذف جميع البيانات", systemImage: "trash").foregroundStyle(.red)
                    }
                }

                Section {
                    Text("\(appDisplayName) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 1100.k)
            .onChange(of: store.settings.liveFormat) { _ in lib.load(store.active, force: true) }
            .navigationDestination(isPresented: $demoAdd) { AddAccountView() }
            .onAppear { if Demo.on, Demo.open == "add" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { demoAdd = true } } }
            .alert("حذف الحساب؟", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
                Button("حذف", role: .destructive) { if let a = confirmDelete { store.remove(a.id) }; confirmDelete = nil }
                Button("إلغاء", role: .cancel) { confirmDelete = nil }
            } message: {
                Text(confirmDelete?.name ?? "")
            }
            .fullScreenCover(isPresented: $confirmReset) {
                EraseAllConfirmView(cancel: { confirmReset = false }, erase: {
                    confirmReset = false
                    FactoryReset.run()
                })
            }
        }
    }
}

/// "Erase all data" confirmation, same text as Windows. Cancel has the focus, so a stray click erases nothing.
struct EraseAllConfirmView: View {
    let cancel: () -> Void
    let erase: () -> Void
    private enum Choice { case cancel, erase }
    @FocusState private var focus: Choice?

    var body: some View {
        VStack(spacing: 40.k) {
            Image(systemName: "trash.circle.fill").font(.system(size: 90.k)).foregroundStyle(.red)
            Text("حذف جميع البيانات من هذا الجهاز؟").font(.th(48, .medium)).foregroundStyle(.red)
                .multilineTextAlignment(.center)
            Text("سيتم حذف جميع الحسابات وبيانات الاشتراكات، المفضلة، الأندية والبطولات المتابعة، القنوات المحفوظة لكل بطولة، سجل المشاهدة والتقدم، اسمك المحفوظ، أدلة البرامج المحمّلة وكل ملفات التخزين المؤقت من هذا الجهاز. سيبدأ التطبيق كأنه ثُبّت للتو.\n\nاشتراك IPTV نفسه لن يتأثر، لكن ستحتاج إلى إضافته مرة أخرى. لا يمكن التراجع عن هذا الإجراء.")
                .font(.th(28))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 1000.k)
            HStack(spacing: 40.k) {
                Button(action: cancel) { Text("إلغاء").padding(.horizontal, 40.k) }
                    .focused($focus, equals: .cancel)
                Button(role: .destructive, action: erase) {
                    Text("حذف كل شيء").foregroundStyle(.white).padding(.horizontal, 40.k)
                }
                .tint(.red)
                .buttonStyle(.borderedProminent)
                .focused($focus, equals: .erase)
            }
        }
        .padding(80.k)
        .glass(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CalmBackground())
        .onAppear { DispatchQueue.main.async { focus = .cancel } }
        #if os(tvOS)
        .onExitCommand(perform: cancel)
        #endif
    }
}
