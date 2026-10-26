import SwiftUI

/// Left column of categories. Focusing a category shows it right away (no click needed).
struct CategoryColumn: View {
    let items: [Category]
    @Binding var selected: String
    @FocusState private var focused: String?

    var body: some View {
        ScrollViewReader { proxy in
            List(items) { c in
                Button { selected = c.id } label: {
                    HStack {
                        Text(c.name).lineLimit(1)
                        Spacer(minLength: 8)
                        if selected == c.id { Circle().fill(Theme.accent).frame(width: 12.k, height: 12.k) }
                    }
                }
                .listButton()
                .focused($focused, equals: c.id)
                .id(c.id)
            }
            .onChange(of: focused) { id in
                if let id = id, id != selected { selected = id }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .frame(width: 440.k)
        .tvFocusSection()
    }
}

/// One channel in a list. Guide line and quality badge update on their own,
/// so the (possibly huge) list never has to redraw as a whole.
struct ChannelRow: View {
    let channel: Channel
    let isFav: Bool
    @Environment(\.isFocused) private var focused

    var body: some View {
        HStack(spacing: 22.k) {
            Text("\(channel.number)").font(.th(26).monospacedDigit()).foregroundStyle(.secondary).frame(width: 70.k, alignment: .leading)
            VStack(spacing: 6.k) {
                RemoteImage(url: channel.logo, maxPixel: 180, contentMode: .fit) {
                    Image(systemName: "tv").foregroundStyle(.secondary)
                }
                .frame(width: 96.k, height: 60.k)
                ChannelQuality(channel: channel)
            }
            .frame(width: 120.k)
            VStack(alignment: .leading, spacing: 4.k) {
                HStack(spacing: 8.k) {
                    Text(channel.name).font(.th(30, .medium)).lineLimit(1)
                    if isFav { Image(systemName: "star.fill").font(.th(25)).foregroundStyle(Theme.accent) }
                }
                ChannelNow(channel: channel)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4.k)
        .onChange(of: focused) { f in if f { FocusWork.focused(channel) } }
    }
}

/// Current programme under a channel name.
struct ChannelNow: View {
    let channel: Channel
    @ObservedObject private var epg = EPGService.shared

    var body: some View {
        Group {
            if let n = epg.now(channel) {
                HStack(spacing: 10.k) {
                    Text(n.title).lineLimit(1)
                    ProgressView(value: n.progress).frame(width: 120.k)
                }
                .font(.th(25))
                .foregroundStyle(.secondary)
            }
        }
        .onAppear { epg.request(channel) }
    }
}

struct ChannelQuality: View {
    let channel: Channel
    @ObservedObject private var store = QualityStore.shared
    var body: some View { QualityBadge(quality: store.quality(channel)) }
}

/// Probe the stream quality only when you stay on a channel for a moment.
enum FocusWork {
    private static var pending: DispatchWorkItem?
    static func focused(_ ch: Channel) {
        pending?.cancel()
        let w = DispatchWorkItem { QualityStore.shared.request(ch) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
}

/// "4K · 50" pill under a channel logo. Faded when it's only a guess from the name.
struct QualityBadge: View {
    let quality: Quality?

    var body: some View {
        if let q = quality, !q.label.isEmpty {
            Text(q.label)
                .font(.th(19, .medium).monospacedDigit())
                .environment(\.layoutDirection, .leftToRight)
                .padding(.horizontal, 10.k).padding(.vertical, 3.k)
                .foregroundStyle(q.tier >= 2 ? Color.black : Color.white)
                .background(color(q.tier), in: Capsule())
                .opacity(q.source == .guessed ? 0.5 : 1)
                .lineLimit(1)
                .fixedSize()
        } else {
            Color.clear.frame(height: 24.k)
        }
    }

    private func color(_ tier: Int) -> Color {
        switch tier {
        case 3: return Color(red: 1.0, green: 0.78, blue: 0.25)      // 4K: gold
        case 2: return Color(red: 0.55, green: 0.80, blue: 1.0)      // 1080: light blue
        case 1: return Color.white.opacity(0.28)                     // 720
        default: return Color.white.opacity(0.16)                    // SD
        }
    }
}

struct PosterCard: View {
    let title: String
    let poster: String?
    var badge: String? = nil
    var progress: Double = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            RemoteImage(url: poster, maxPixel: 420) {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.18), Color(white: 0.1)], startPoint: .top, endPoint: .bottom)
                    Text(title).font(.th(30, .medium)).multilineTextAlignment(.center).padding(14.k)
                }
            }
            .frame(width: 240.k, height: 360.k)
            .clipped()

            VStack(alignment: .leading, spacing: 6.k) {
                Text(title).font(.th(25, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                if progress > 0 { ProgressView(value: progress).tint(Theme.accent) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12.k)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 240.k, height: 360.k)
        .overlay(alignment: .topLeading) {
            if let b = badge {
                Text(b).font(.th(22, .medium)).padding(.horizontal, 10.k).padding(.vertical, 4.k)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.black).padding(10.k)
            }
        }
    }
}

struct EmptyState: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 18.k) {
            Image(systemName: icon).font(.system(size: 70.k)).foregroundStyle(.secondary)
            Text(text).font(.th(36)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

let posterColumns = [GridItem(.adaptive(minimum: 240.k, maximum: 260.k), spacing: 44.k)]
