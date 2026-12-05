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
        }
    }
}

/// Color themes (same ids as the Flutter app: "orange", "navy", "emerald", "purple"; missing or unknown = orange).
struct AppTheme: Identifiable, Equatable {
    let id: String
    let name: String          // Arabic name shown in Settings
    let accent: Color         // buttons, progress, focus edge and glow
    let second: Color         // second highlight (picked clubs, categories)
    let bgTop: Color
    let bgBottom: Color

    static let all: [AppTheme] = [
        AppTheme(id: "orange", name: "برتقالي", accent: Color(red: 1.0, green: 0.55, blue: 0.22),
                 second: Color(red: 0.49, green: 0.42, blue: 1.0),
                 bgTop: Color(red: 0.07, green: 0.07, blue: 0.11), bgBottom: Color(red: 0.02, green: 0.02, blue: 0.04)),
        AppTheme(id: "navy", name: "أزرق غامق", accent: Color(red: 0.29, green: 0.56, blue: 1.0),
                 second: Color(red: 0.25, green: 0.85, blue: 0.95),
                 bgTop: Color(red: 0.04, green: 0.07, blue: 0.16), bgBottom: Color(red: 0.01, green: 0.02, blue: 0.06)),
        AppTheme(id: "emerald", name: "أخضر زمردي", accent: Color(red: 0.16, green: 0.80, blue: 0.53),
                 second: Color(red: 0.98, green: 0.80, blue: 0.30),
                 bgTop: Color(red: 0.03, green: 0.10, blue: 0.08), bgBottom: Color(red: 0.01, green: 0.03, blue: 0.02)),
        AppTheme(id: "purple", name: "بنفسجي", accent: Color(red: 0.64, green: 0.42, blue: 1.0),
                 second: Color(red: 1.0, green: 0.42, blue: 0.74),
                 bgTop: Color(red: 0.09, green: 0.05, blue: 0.16), bgBottom: Color(red: 0.03, green: 0.01, blue: 0.06)),
    ]

    static func find(_ id: String) -> AppTheme { all.first { $0.id == id } ?? all[0] }
}

/// App colors. They read the saved theme each time, so a theme change shows as soon as views redraw
/// (RootView rebuilds everything when the theme changes).
enum Theme {
    static var current: AppTheme { AppTheme.find(AppStore.shared.settings.theme) }
    static var accent: Color { current.accent }
    static var purple: Color { current.second }
    static var bg: LinearGradient {
        LinearGradient(colors: [current.bgTop, current.bgBottom], startPoint: .top, endPoint: .bottom)
    }
}

struct RootView: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var lib = Library.shared
    @State private var tab = Demo.on ? Demo.tab : 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                WelcomeView()
            } else if !store.settings.askedName && !Demo.on {
                NameSetupView()
            } else if !store.settings.askedFollows && !Demo.on {
                FollowSetupView()
            } else if UI.phone {
                PhoneTabs(tab: $tab)
                    .overlay(alignment: .topTrailing) { StatusBadge() }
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
                .overlay(alignment: .topTrailing) {     // physical left in Arabic layout
                    StatusBadge()
                }
            }
        }
        .id(store.settings.theme)            // live theme switch: redraw every screen with the new colors
        .tint(Theme.accent)
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { lib.load(store.active); Demo.forceLandscape() }
        .onChange(of: store.activeId) { _ in lib.load(store.active) }
        .onChange(of: phase) { p in if p == .active { lib.refreshConnections() } }   // back from the background
        .onChange(of: store.accounts.isEmpty) { empty in if empty { tab = 0 } }   // after "erase all data", start on home
    }
}

/// iPhone: the seven tabs in a slim rail at the side (a phone tab bar holds five, then hides the rest under
/// "More", and a bottom bar costs height a landscape phone can't spare).
/// Right side in the Arabic layout, next to the content; the rail's glass runs into the notch area.
struct PhoneTabs: View {
    @Binding var tab: Int

    private static let items: [(title: String, icon: String)] = [
        ("الرئيسية", "house"), ("مباشر", "tv"), ("أفلام", "film"), ("مسلسلات", "rectangle.stack"),
        ("المفضلة", "star"), ("بحث", "magnifyingglass"), ("الإعدادات", "gearshape"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            rail
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case 0: HomeView(tab: $tab)
        case 1: LiveView()
        case 2: MoviesView()
        case 3: SeriesView()
        case 4: FavoritesView()
        case 5: SearchView()
        default: SettingsView()
        }
    }

    private var rail: some View {
        VStack(spacing: 0) {
            ForEach(Self.items.indices, id: \.self) { i in
                let on = tab == i
                Button { tab = i } label: {
                    VStack(spacing: 3) {
                        Image(systemName: Self.items[i].icon)
                            .symbolVariant(on ? .fill : .none)
                            .font(.system(size: 18, weight: on ? .semibold : .regular))
                            .frame(height: 22)
                        Text(Self.items[i].title)
                            .font(.custom(on ? ThWeight.medium.name : ThWeight.regular.name, size: 11))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? Theme.accent : Color.white.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .frame(width: 64)
        .background(.ultraThinMaterial)
        .accessibilityElement(children: .contain)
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
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow).lineLimit(2)
            }
        }
        .font(.th(29))
        .padding(.horizontal, 24.k).padding(.vertical, 12.k)
        .background(lib.loading || lib.error != nil ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), in: Capsule())
        .padding(40.k)
        .frame(maxWidth: 900.k, alignment: .trailing)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: lib.loading)
    }
}

/// First launch: "what should we call you?" (can be changed later in settings).
struct NameSetupView: View {
    @ObservedObject private var store = AppStore.shared
    @State private var name = ""

    var body: some View {
        VStack(spacing: UI.phone ? 22.k : 34.k) {
            if !UI.phone {     // phone: room for the keyboard
                Image(systemName: "person.crop.circle").font(.system(size: 84.k, weight: .light)).foregroundStyle(Theme.accent)
            }
            Text("وش نناديك؟".tw).font(.th(60, .medium))
            Text("يطلع اسمك في الشاشة الرئيسية، وتقدر تغيّره من الإعدادات").font(.th(25)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            TextField("اسمك", text: $name)
                .font(.th(36))
                .frame(maxWidth: 700.k)
            HStack(spacing: 30.k) {
                Button {
                    store.settings.userName = name.trimmingCharacters(in: .whitespaces)
                    store.settings.askedName = true
                } label: { Label("تم", systemImage: "checkmark").padding(.horizontal, 30.k) }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { store.settings.askedName = true } label: { Text("تخطي").padding(.horizontal, 30.k) }
            }
        }
        .padding(UI.phone ? 40.k : 80.k)
        .glass(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CalmBackground())
    }
}
