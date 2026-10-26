import SwiftUI

struct LiveView: View {
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var store = AppStore.shared

    // Empty until first shown: then favorites if you have any, else the first category
    // (opening on "all channels" with thousands of rows is what made the screen slow).
    @State private var selected = ""
    @State private var play: PlayItem?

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
        case "__all", "": return lib.catalog.live
        default: return lib.channels(selected)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            CategoryColumn(items: categories, selected: $selected)

            let list = channels
            if list.isEmpty {
                EmptyState(icon: "tv", text: lib.loading ? "جاري تحميل القنوات…" : "ما فيه قنوات هنا")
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
