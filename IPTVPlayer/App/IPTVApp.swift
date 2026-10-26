import SwiftUI

@main
struct IPTVApp: App {
    init() { Typography.applyUIKit() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .font(.th(29))
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    static let accent = Color(red: 1.0, green: 0.55, blue: 0.22)
    static let bg = LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.11), Color(red: 0.02, green: 0.02, blue: 0.04)],
                                   startPoint: .top, endPoint: .bottom)
}

struct RootView: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var lib = Library.shared

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                WelcomeView()
            } else {
                TabView {
                    HomeView().tabItem { Label("الرئيسية".tw, systemImage: "house") }
                    LiveView().tabItem { Label("مباشر".tw, systemImage: "tv") }
                    MoviesView().tabItem { Label("أفلام".tw, systemImage: "film") }
                    SeriesView().tabItem { Label("مسلسلات".tw, systemImage: "rectangle.stack") }
                    FavoritesView().tabItem { Label("المفضلة".tw, systemImage: "star") }
                    SearchView().tabItem { Label("بحث".tw, systemImage: "magnifyingglass") }
                    SettingsView().tabItem { Label("الإعدادات".tw, systemImage: "gearshape") }
                }
                .overlay(alignment: .topLeading) { StatusBadge() }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { lib.load(store.active) }
        .onChange(of: store.activeId) { _ in lib.load(store.active) }
    }
}

/// Small "updating…" / error badge in the corner.
struct StatusBadge: View {
    @ObservedObject private var lib = Library.shared

    var body: some View {
        Group {
            if lib.loading {
                HStack(spacing: 12) { ProgressView(); Text(lib.catalog.isEmpty ? "جاري تحميل القوائم…" : "جاري التحديث…") }
            } else if let e = lib.error {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
        }
        .font(.th(27))
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(lib.loading || lib.error != nil ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), in: Capsule())
        .padding(40)
        .allowsHitTesting(false)
    }
}
