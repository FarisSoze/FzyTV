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
                        if selected == c.id { Circle().fill(Theme.accent).frame(width: 12, height: 12) }
                    }
                }
                .focused($focused, equals: c.id)
                .id(c.id)
            }
            .onChange(of: focused) { id in
                if let id = id, id != selected { selected = id }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .frame(width: 440)
        .focusSection()
    }
}

struct ChannelRow: View {
    let channel: Channel
    let now: EPGItem?
    let isFav: Bool

    var body: some View {
        HStack(spacing: 22) {
            Text("\(channel.number)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            RemoteImage(url: channel.logo, maxPixel: 180, contentMode: .fit) {
                Image(systemName: "tv").foregroundStyle(.secondary)
            }
            .frame(width: 96, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(channel.name).font(.headline).lineLimit(1)
                    if isFav { Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.accent) }
                }
                if let n = now {
                    HStack(spacing: 10) {
                        Text(n.title).lineLimit(1)
                        ProgressView(value: n.progress).frame(width: 120)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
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
                    Text(title).font(.headline).multilineTextAlignment(.center).padding(14)
                }
            }
            .frame(width: 240, height: 360)
            .clipped()

            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption.bold()).lineLimit(2).multilineTextAlignment(.leading)
                if progress > 0 { ProgressView(value: progress).tint(Theme.accent) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 240, height: 360)
        .overlay(alignment: .topLeading) {
            if let b = badge {
                Text(b).font(.caption2.bold()).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.black).padding(10)
            }
        }
    }
}

struct EmptyState: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: icon).font(.system(size: 70)).foregroundStyle(.secondary)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

let posterColumns = [GridItem(.adaptive(minimum: 240, maximum: 260), spacing: 44)]
