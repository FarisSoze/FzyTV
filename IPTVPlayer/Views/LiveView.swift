import SwiftUI

struct LiveView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var epg = EPGService.shared
    @ObservedObject private var quality = QualityStore.shared
    @State private var probeTask: DispatchWorkItem?

    @State private var selected = "__all"
    @State private var play: PlayItem?
    @State private var epgTask: DispatchWorkItem?
    @FocusState private var focusedChannel: String?

    private var categories: [Category] {
        var c: [Category] = []
        if !favs.isEmpty { c.append(Category(id: "__fav", name: "⭐ المفضلة")) }
        if !recents.isEmpty { c.append(Category(id: "__recent", name: "🕘 آخر مشاهدة")) }
        c.append(Category(id: "__all", name: "كل القنوات"))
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
        case "__all": return lib.catalog.live
        default: return lib.channels(selected)
        }
    }

    var body: some View {
        HStack(spacing: 0.k) {
            CategoryColumn(items: categories, selected: $selected)

            let list = channels
            if list.isEmpty {
                EmptyState(icon: "tv", text: lib.loading ? "جاري تحميل القنوات…" : "ما فيه قنوات هنا")
            } else {
                List(list) { ch in
                    Button { play = .live(ch, list: list) } label: {
                        ChannelRow(channel: ch, now: epg.now(ch), isFav: store.isFav("live", ch.id), quality: quality.quality(ch))
                    }
                    .listButton()
                    .focused($focusedChannel, equals: ch.id)
                    .contextMenu {
                        Button(store.isFav("live", ch.id) ? "إزالة من المفضلة" : "إضافة للمفضلة") { store.toggleFav("live", ch.id) }
                    }
                }
                .tvFocusSection()
            }
        }
        .onChange(of: focusedChannel) { id in
            // Load the guide for the focused channel (and its neighbours) after a short pause.
            epgTask?.cancel()
            guard let id = id else { return }
            let list = channels
            let w = DispatchWorkItem {
                guard let i = list.firstIndex(where: { $0.id == id }) else { return }
                for j in max(0, i - 2)...min(list.count - 1, i + 6) { epg.request(list[j]) }
            }
            epgTask = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)

            // Check the stream quality only if you stay on the channel for a moment.
            probeTask?.cancel()
            let p = DispatchWorkItem { if let ch = list.first(where: { $0.id == id }) { quality.request(ch) } }
            probeTask = p
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: p)
        }
        .fullScreenCover(item: $play) { PlayerScreen(item: $0) }
        .onAppear {
            if Demo.on, Demo.open == "player" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if play == nil, let ch = lib.catalog.live.first { play = .live(ch, list: lib.channels(ch.categoryId)) }
                }
            }
        }
    }
}
