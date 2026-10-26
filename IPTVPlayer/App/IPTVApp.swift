import SwiftUI

@main
struct IPTVApp: App {
    init() {
        Typography.applyUIKit()
        Demo.setup()
    }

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
    @State private var tab = Demo.on ? Demo.tab : 0

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                WelcomeView()
            } else {
                TabView(selection: $tab) {
                    HomeView(tab: $tab).tabItem { Label("الرئيسية".tw, systemImage: "house") }.tag(0)
                    LiveView().tabItem { Label("مباشر".tw, systemImage: "tv") }.tag(1)
                    MoviesView().tabItem { Label("أفلام".tw, systemImage: "film") }.tag(2)
                    SeriesView().tabItem { Label("مسلسلات".tw, systemImage: "rectangle.stack") }.tag(3)
                    FavoritesView().tabItem { Label("المفضلة".tw, systemImage: "star") }.tag(4)
                    SearchView().tabItem { Label("بحث".tw, systemImage: "magnifyingglass") }.tag(5)
                    SettingsView().tabItem { Label("الإعدادات".tw, systemImage: "gearshape") }.tag(6)
                }
                .overlay(alignment: .topLeading) { StatusBadge() }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { lib.load(store.active); Demo.forceLandscape() }
        .onChange(of: store.activeId) { _ in lib.load(store.active) }
    }
}

/// Small "updating…" / error badge in the corner.
struct StatusBadge: View {
    @ObservedObject private var lib = Library.shared

    var body: some View {
        Group {
            if lib.loading {
                HStack(spacing: 12.k) { ProgressView(); Text(lib.catalog.isEmpty ? "جاري تحميل القوائم…" : "جاري التحديث…") }
            } else if let e = lib.error {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
        }
        .font(.th(27))
        .padding(.horizontal, 24.k).padding(.vertical, 12.k)
        .background(lib.loading || lib.error != nil ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), in: Capsule())
        .padding(40.k)
        .allowsHitTesting(false)
    }
}
