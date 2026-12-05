import SwiftUI

/// Left column of categories. Focusing a category shows it right away (no click needed).
struct CategoryColumn: View {
    let items: [Category]
    @Binding var selected: String
    @FocusState private var focused: String?

    /// The app's own lists (favorites, recently watched) carry a symbol; the provider's categories don't.
    private static func icon(_ id: String) -> String? {
        switch id {
        case "__fav": return "star.fill"
        case "__recent": return "clock.arrow.circlepath"
        default: return nil
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List(items) { c in
                Button { selected = c.id } label: {
                    HStack(spacing: 12.k) {
                        if let icon = Self.icon(c.id) {
                            Image(systemName: icon).font(.system(size: 22.k, weight: .semibold)).foregroundStyle(Theme.accent)
                        }
                        Text(c.name).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 8)
                        if selected == c.id { Circle().fill(Theme.accent).frame(width: 12.k, height: 12.k) }
                    }
                }
                .listButton()
                .focused($focused, equals: c.id)
                .accessibilityAddTraits(selected == c.id ? .isSelected : [])
                .id(c.id)
            }
            .onChange(of: focused) { id in
                if let id = id, id != selected { selected = id }
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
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
            // Four digits fit; a longer number shrinks instead of wrapping.
            Text(verbatim: "\(channel.number)").font(.th(25).monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 70.k, alignment: .leading)
            VStack(spacing: 6.k) {
                RemoteImage(url: channel.logo, maxPixel: 180, contentMode: .fit) {
                    Image(systemName: "tv").font(.system(size: 30.k)).foregroundStyle(.tertiary)
                }
                .frame(width: 96.k, height: 60.k)
                ChannelQuality(channel: channel)
            }
            .frame(width: 120.k)
            VStack(alignment: .leading, spacing: 4.k) {
                HStack(spacing: 8.k) {
                    Text(channel.name).font(.th(29, .medium)).lineLimit(1)
                    if isFav {
                        Image(systemName: "star.fill").font(.system(size: 20.k)).foregroundStyle(Theme.accent)
                            .accessibilityLabel("في المفضلة")
                    }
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
                .font(.th(20, .medium).monospacedDigit())
                .environment(\.layoutDirection, .leftToRight)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10.k).padding(.vertical, 3.k)
                .foregroundStyle(q.tier >= 2 ? Color.black : Color.white)
                .background(color(q.tier), in: Capsule())
                .opacity(q.source == .guessed ? 0.5 : 1)
                .frame(maxWidth: 120.k)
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

/// The flat surface drawn where a picture is missing or still loading.
let placeholderFill = Color.white.opacity(0.07)

struct PosterCard: View {
    let title: String
    let poster: String?
    /// Rating out of 10, already formatted ("7.4"). Drawn with a star.
    var rating: String? = nil
    var progress: Double = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            // No poster: a quiet film mark. The title is already written below, so it is not repeated here.
            RemoteImage(url: poster, maxPixel: 420) {
                ZStack {
                    placeholderFill
                    Image(systemName: "film").font(.system(size: 56.k, weight: .light)).foregroundStyle(.tertiary)
                        .offset(y: -40.k)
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
            if let r = rating {
                RatingLabel(value: r)
                    .font(.th(22, .medium))
                    .padding(.horizontal, 10.k).padding(.vertical, 4.k)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.black).padding(10.k)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Star + "7.4". Digits stay left to right inside the Arabic layout.
struct RatingLabel: View {
    let value: String
    var body: some View {
        HStack(spacing: 5.k) {
            Image(systemName: "star.fill").imageScale(.small)
            Text(verbatim: value).monospacedDigit()
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("التقييم \(value) من 10")
    }
}

/// A screen with nothing to show: what is missing and, when there is one, the way forward.
struct EmptyState: View {
    let icon: String
    let text: String
    var detail: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 18.k) {
            Image(systemName: icon).font(.system(size: 64.k, weight: .light)).foregroundStyle(.tertiary)
            Text(text).font(.th(36)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let d = detail, !d.isEmpty {
                Text(d).font(.th(25)).foregroundStyle(.tertiary).multilineTextAlignment(.center).lineLimit(3)
            }
            if let t = actionTitle, let run = action {
                Button(action: run) { Label(t, systemImage: "arrow.clockwise").padding(.horizontal, 20.k) }
                    .padding(.top, 12.k)
            }
        }
        .padding(.horizontal, 60.k)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What a library screen shows when its list is empty: the outline of the content while it loads,
/// the reason and a retry when loading failed, and a plain "nothing here" otherwise.
struct LibraryEmpty<Skeleton: View>: View {
    let icon: String
    let empty: String
    let failed: String
    @ViewBuilder var skeleton: () -> Skeleton
    @ObservedObject private var lib = Library.shared

    var body: some View {
        if lib.loading {
            skeleton()
        } else if let reason = lib.error, lib.catalog.isEmpty {
            EmptyState(icon: "wifi.exclamationmark", text: failed, detail: reason, actionTitle: "حاول مرة ثانية") {
                lib.load(AppStore.shared.active, force: true)
            }
        } else {
            EmptyState(icon: icon, text: empty)
        }
    }
}

// MARK: - Loading outlines

/// Slow breathing for loading outlines. Still when Reduce Motion is on.
struct Breathing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.45 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// The poster grid's outline while the library loads.
struct PosterSkeletonGrid: View {
    var body: some View {
        LazyVGrid(columns: posterColumns, spacing: 50.k) {
            ForEach(0..<12, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 12.k, style: .continuous).fill(placeholderFill)
                    .frame(width: 240.k, height: 360.k)
            }
        }
        .padding(40.k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .modifier(Breathing())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("جاري التحميل")
    }
}

/// The channel list's outline while the library loads. Same measures as `ChannelRow`.
struct ChannelSkeletonList: View {
    var rows = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 34.k) {
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: 22.k) {
                    bar(44, 20).frame(width: 70.k, alignment: .leading)
                    RoundedRectangle(cornerRadius: 8.k, style: .continuous).fill(placeholderFill)
                        .frame(width: 96.k, height: 60.k).frame(width: 120.k)
                    VStack(alignment: .leading, spacing: 12.k) {
                        bar(i % 3 == 0 ? 420 : (i % 3 == 1 ? 300 : 360), 24)
                        bar(i % 2 == 0 ? 240 : 320, 16)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 40.k).padding(.vertical, 30.k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .modifier(Breathing())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("جاري التحميل")
    }

    private func bar(_ width: CGFloat, _ height: CGFloat) -> some View {
        Capsule().fill(placeholderFill).frame(width: width * UI.k, height: height * UI.k)
    }
}

// MARK: - Shelves

/// A titled row that scrolls sideways. The title sits close to its own row and far from the row above.
struct Shelf<Content: View>: View {
    let title: String
    var spacing: CGFloat = 40
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.th(36, .medium))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: spacing * UI.k) { content() }
                    // room for the focused card to grow without being cut at the edges
                    .padding(.horizontal, 20.k).padding(.vertical, 26.k)
            }
            .padding(.horizontal, -20.k)
        }
        .tvFocusSection()
    }
}

/// Channel tile for shelves (favorites, search): logo, name, and the current programme when known.
struct ChannelTile: View {
    let channel: Channel
    var now: String? = nil
    /// Keeps a line for the programme even when it is unknown, so tiles in one shelf line up.
    var reservesNowLine = false

    var body: some View {
        VStack(spacing: 10.k) {
            RemoteImage(url: channel.logo, maxPixel: 240, contentMode: .fit) {
                Image(systemName: "tv").font(.system(size: 48.k, weight: .light)).foregroundStyle(.tertiary)
            }
            .frame(width: 190.k, height: 112.k)
            Text(channel.name).font(.th(25, .medium)).lineLimit(1)
            if reservesNowLine || now != nil {
                Text(now ?? " ").font(.th(22)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 14.k)
        .frame(width: 260.k, height: reservesNowLine ? 220.k : 190.k)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Counts

enum Count {
    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")     // Latin digits, like the rest of the app
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        return f
    }()

    /// "12,480".
    static func number(_ n: Int) -> String { grouped.string(from: NSNumber(value: n)) ?? "\(n)" }

    /// Arabic counting: 1 "قناة واحدة" · 2 "قناتان" · 3–10 "5 قنوات" · 11+ "12,480 قناة".
    static func arabic(_ n: Int, one: String, two: String, few: String, many: String) -> String {
        switch n {
        case 1: return one
        case 2: return two
        default:
            let tail = n % 100
            return "\(number(n)) \(n >= 3 && (3...10).contains(tail) ? few : many)"
        }
    }

    static func channels(_ n: Int) -> String { arabic(n, one: "قناة واحدة", two: "قناتان", few: "قنوات", many: "قناة") }
    static func movies(_ n: Int) -> String { arabic(n, one: "فيلم واحد", two: "فيلمان", few: "أفلام", many: "فيلم") }
    static func series(_ n: Int) -> String { arabic(n, one: "مسلسل واحد", two: "مسلسلان", few: "مسلسلات", many: "مسلسل") }
}

let posterColumns = [GridItem(.adaptive(minimum: 240.k, maximum: 260.k), spacing: 44.k)]
