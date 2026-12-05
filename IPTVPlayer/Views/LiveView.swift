import SwiftUI

struct LiveView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared

    // Empty until first shown: then favorites if you have any, else the first category
    // (opening on "all channels" with thousands of rows is what made the screen slow).
    @State private var selected = ""
    @State private var play: PlayItem?
    @State private var showAll = false

    private var categories: [Category] {
        var c: [Category] = []
        if !favs.isEmpty { c.append(Category(id: "__fav", name: "المفضلة")) }
        if !recents.isEmpty { c.append(Category(id: "__recent", name: "آخر مشاهدة")) }
        return c + lib.catalog.liveCats
    }

    private var favs: [Channel] {
        let prefix = "\(store.active?.id ?? "")|live|"
        return store.favorites.filter { $0.hasPrefix(prefix) }.compactMap { lib.channelById[String($0.dropFirst(prefix.count))] }
    }
    private var recents: [Channel] { store.recents.compactMap { lib.channelById[$0] } }

    private var channels: [Channel] {
        switch selected {
        case "__fav": return favs
        case "__recent": return recents
        case "": return []
        default: return lib.channels(selected)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10.k) {
                // "All channels" is its own screen, so passing over it never loads thousands of rows.
                Button { showAll = true } label: {
                    HStack {
                        Label("كل القنوات".tw, systemImage: "list.bullet.rectangle")
                        Spacer()
                        Text(verbatim: Count.number(lib.catalog.live.count)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.th(29, .medium))
                    .padding(.horizontal, 24.k).padding(.vertical, 18.k)
                }
                .buttonStyle(GlassButtonStyle(radius: 20))
                .padding(.horizontal, 20.k).padding(.top, 10.k)
                CategoryColumn(items: categories, selected: $selected)
            }
            .frame(width: 440.k)

            let list = channels
            if list.isEmpty {
                LibraryEmpty(icon: "tv", empty: lib.catalog.live.isEmpty ? "ما فيه قنوات في اشتراكك" : "ما فيه قنوات في هذا التصنيف",
                             failed: "ما قدرنا نحمّل القنوات") { ChannelSkeletonList() }
            } else {
                List(list) { ch in
                    Button { play = .live(ch, list: list) } label: {
                        ChannelRow(channel: ch, isFav: store.isFav("live", ch.id))
                    }
                    .listButton()
                    .contextMenu {
                        Button(store.isFav("live", ch.id) ? "إزالة من المفضلة" : "إضافة للمفضلة") { store.toggleFav("live", ch.id) }
                    }
                }
                .tvFocusSection()
            }
        }
        .onAppear(perform: pickStartCategory)
        .onChange(of: lib.catalog.liveCats.count) { _ in pickStartCategory() }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
        .fullScreenCover(isPresented: $showAll) { AllChannelsView() }
        .onAppear {
            if Demo.on, Demo.open == "player" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if play == nil, let ch = lib.catalog.live.first { play = .live(ch, list: lib.channels(ch.categoryId)) }
                }
            }
        }
    }

    private func pickStartCategory() {
        guard selected.isEmpty else { return }
        if !favs.isEmpty { selected = "__fav" }
        else if let first = lib.catalog.liveCats.first { selected = first.id }
    }
}

/// Every channel in one list, with search. Opened on purpose from its own button.
struct AllChannelsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @State private var query = ""
    @State private var play: PlayItem?

    private var list: [Channel] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return lib.catalog.live }
        let needle = q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return lib.catalog.live.filter { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle) }
    }

    var body: some View {
        NavigationStack {
            let items = list
            List(items) { ch in
                Button { play = .live(ch, list: items) } label: { ChannelRow(channel: ch, isFav: store.isFav("live", ch.id)) }
                    .listButton()
            }
            .searchable(text: $query, prompt: "ابحث باسم القناة")
            .navigationTitle("كل القنوات (\(Count.number(items.count)))")
            .overlay {
                if items.isEmpty {
                    EmptyState(icon: "magnifyingglass", text: lib.catalog.live.isEmpty ? "ما فيه قنوات في اشتراكك" : "ما لقينا قناة بهذا الاسم")
                        .allowsHitTesting(false)
                }
            }
            #if !os(tvOS)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            #endif
        }
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
    }
}
