import SwiftUI

/// "وش تتابع؟": choose the competitions and clubs shown on the home match list.
/// Shown on first launch (after the name question) and from Settings. Port of the Windows follow_setup.dart.
/// Tap a card = follow the whole competition; "أندية" opens its clubs (= only my clubs); search finds any club.
struct FollowSetupView: View {
    var onDone: (() -> Void)? = nil

    @ObservedObject private var catalog = ClubCatalog.shared
    @State private var modes = AppStore.shared.settings.competitionModes
    @State private var clubs = AppStore.shared.settings.followedClubs
    @State private var query = ""
    @State private var expanded: String?

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        GeometryReader { g in
            VStack(alignment: .leading, spacing: 0) {
                header
                searchField.padding(.top, 24.k)
                if catalog.loading && catalog.clubs.isEmpty {
                    HStack(spacing: 14.k) {
                        ProgressView()
                        Text("جاري تحميل الأندية…").font(.th(22)).foregroundStyle(.secondary)
                    }
                    .padding(.top, 14.k)
                    .accessibilityElement(children: .combine)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        Group {
                            if trimmed.isEmpty { competitions(width: min(g.size.width - 2 * pad, 1800.k) - 12.k) } else { results }
                        }
                        .padding(.vertical, 16.k)
                        .padding(.horizontal, 6.k)
                    }
                    .onChange(of: expanded) { slug in
                        guard let s = slug else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo("panel-\(s)", anchor: .center) }
                        }
                    }
                }
                .padding(.top, 14.k)
                bottomBar.padding(.top, 14.k)
            }
            .frame(maxWidth: 1800.k)
            .padding(.horizontal, pad)
            .padding(.vertical, 40.k)
            .frame(maxWidth: .infinity)
        }
        .background(CalmBackground())
        .environment(\.layoutDirection, .rightToLeft)
        .font(.th(29))
        .onAppear {
            MatchesService.shared.refresh()
            catalog.load(selected: Set(modes.keys))
        }
        #if os(tvOS)
        // Menu button: clear the search, then close the open clubs panel; after that it leaves as usual.
        .onExitCommand(perform: (!query.isEmpty || expanded != nil) ? { escape() } : nil)
        #endif
    }

    private var pad: CGFloat { UI.isTV ? 80 : 28 }

    private func escape() {
        withAnimation(.easeOut(duration: 0.25)) {
            if !query.isEmpty { query = "" } else { expanded = nil }
        }
    }

    private func finish(save: Bool) {
        var s = AppStore.shared.settings
        if save {
            s.competitionModes = modes
            s.followedClubs = clubs
        }
        s.askedFollows = true
        AppStore.shared.settings = s
        onDone?()
    }

    // MARK: Header + search

    private var header: some View {
        HStack(spacing: 22.k) {
            Image(systemName: "soccerball")
                .font(.system(size: 44.k))
                .foregroundStyle(Theme.accent)
                .frame(width: 84.k, height: 84.k)
                .background(Theme.accent.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 6.k) {
                Text("وش تتابع؟".tw).font(.th(60, .medium))
                Text("اضغط البطاقة لمتابعة البطولة كاملة، أو «أندية» لمباريات أنديتك فقط. النادي اللي تتابعه يظهر في كل بطولة يلعبها.")
                    .font(.th(22)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    @ViewBuilder private var searchField: some View {
        #if os(tvOS)
        TextField("ابحث عن نادي بالعربي أو الإنجليزي… الهلال، Real Madrid", text: $query)
            .font(.th(29))
        #else
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("ابحث عن نادي بالعربي أو الإنجليزي… الهلال، Real Madrid", text: $query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .font(.th(29))
            if !query.isEmpty {
                Button { withAnimation { query = "" } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -13)
                .accessibilityLabel("مسح البحث")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
        .background(Color.black.opacity(0.4), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        #endif
    }

    // MARK: Competitions

    private func competitions(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FollowSectionTitle(text: "الدوريات", icon: "sportscourt")
            grid(followCompetitions.filter { !$0.cup }, width: width)
            FollowSectionTitle(text: "الكؤوس والبطولات القارية", icon: "trophy").padding(.top, 6.k)
            grid(followCompetitions.filter { $0.cup }, width: width)
        }
    }

    /// Rows of cards; the clubs panel of the open card shows under that card's row.
    private func grid(_ items: [FollowCompetition], width: CGFloat) -> some View {
        let gap = 18.k
        let minW: CGFloat = UI.isTV ? 230 : 132
        let cols = max(1, min(items.count, Int((width + gap) / (minW + gap))))
        let rows = stride(from: 0, to: items.count, by: cols).map { Array(items[$0..<min($0 + cols, items.count)]) }
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: gap) {
                    ForEach(row) { c in card(c).frame(maxWidth: .infinity) }
                    ForEach(row.count..<cols, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .tvFocusSection()
                if let open = row.first(where: { $0.slug == expanded }) {
                    panel(open)
                        .id("panel-\(open.slug)")
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.bottom, gap)
    }

    private func card(_ c: FollowCompetition) -> some View {
        let mode = modes[c.slug]
        let count = followedIn(c.slug, clubs, catalog.clubs)
        let isOpen = expanded == c.slug
        let accent: Color? = mode == "all" ? Theme.accent : count > 0 ? Theme.purple : isOpen ? .white.opacity(0.45) : nil
        let toggle = {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { toggleWhole(c.slug, &modes, clubs, catalog.clubs) }
        }
        let expand = {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expanded = isOpen ? nil : c.slug }
        }
        #if os(tvOS)
        // A button can't sit inside another on tvOS: the "أندية" pill is its own button under the card.
        return VStack(spacing: 12) {
            Button(action: toggle) { CompetitionCardLabel(competition: c, mode: mode, clubCount: count, pill: false) }
                .buttonStyle(FollowTileStyle(radius: 26, accent: accent))
            if !c.national {
                Button(action: expand) { ExpandPill(expanded: isOpen).frame(maxWidth: .infinity) }
                    .buttonStyle(FollowTileStyle(radius: 30, accent: nil))
            } else {
                Color.clear.frame(height: 50)
            }
        }
        #else
        // The pill sits over the card (not inside its button) so a tap on it opens the clubs, not the card.
        return Button(action: toggle) { CompetitionCardLabel(competition: c, mode: mode, clubCount: count, pill: !c.national) }
            .buttonStyle(FollowTileStyle(radius: 26, accent: accent))
            .overlay(alignment: .bottomTrailing) {
                if !c.national {
                    Button(action: expand) { ExpandPill(expanded: isOpen) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12.k).padding(.bottom, 11.k)
                }
            }
        #endif
    }

    private func panel(_ c: FollowCompetition) -> some View {
        let list = clubsIn(c.slug, catalog.clubs)
        let all = modes[c.slug] == "all"
        return VStack(alignment: .leading, spacing: 16.k) {
            HStack(spacing: 16.k) {
                FollowCrest(url: c.logo, size: 54.k, asset: c.asset, badge: c.badge, icon: c.cup ? "trophy.fill" : "soccerball")
                VStack(alignment: .leading, spacing: 4.k) {
                    Text("أندية \(c.arabic)").font(.th(29, .medium))
                    Text(all ? "تتابع البطولة كاملة. اختر نادي لتصير «أنديتي فقط»." : "اختر الأندية اللي تبي مبارياتها")
                        .font(.th(22)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expanded = nil } } label: {
                    Image(systemName: "chevron.up").font(.system(size: 22.k, weight: .semibold))
                        .frame(width: max(56.k, 44), height: max(56.k, 44))
                }
                .buttonStyle(FollowTileStyle(radius: 28, accent: nil))
                .accessibilityLabel("إغلاق قائمة الأندية")
            }
            if list.isEmpty {
                Text(catalog.loading ? "جاري تحميل الأندية…" : "ما لقينا أندية لهذه البطولة الحين.")
                    .font(.th(25)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(.vertical, 28.k)
            } else {
                clubGrid(list, inLeague: c.slug)
            }
        }
        .padding(20.k)
        .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 28.k, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28.k, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .tvFocusSection()
    }

    private func clubGrid(_ list: [ClubOption], inLeague: String? = nil) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: UI.isTV ? 168 : 92, maximum: UI.isTV ? 240 : 150), spacing: 14.k)],
                  spacing: 14.k) {
            ForEach(list) { k in
                let on = clubs.contains(k.id)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        toggleClub(k.id, &modes, &clubs, catalog.clubs, inLeague: inLeague)
                    }
                } label: { ClubTileLabel(club: k, selected: on) }
                .buttonStyle(FollowTileStyle(radius: 22, accent: on ? Theme.accent : nil))
            }
        }
        .padding(UI.isTV ? 12 : 2)
    }

    // MARK: Search results

    private var results: some View {
        let found = Array(searchClubs(catalog.clubs, trimmed, selected: Set(modes.keys)).prefix(80))
        return VStack(alignment: .leading, spacing: 0) {
            FollowSectionTitle(text: found.isEmpty ? "ما فيه نتائج" : "الأندية (\(found.count))", icon: "magnifyingglass")
            if found.isEmpty {
                Text(catalog.loading ? "جاري تحميل الأندية…" : "جرّب اسم ثاني، بالعربي أو الإنجليزي.")
                    .font(.th(25)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(36.k)
            } else {
                clubGrid(found)
            }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        let summary = followSummary(modes, clubs, catalog.clubs)
        return HStack(spacing: 18.k) {
            Image(systemName: "checklist").font(.system(size: 28.k)).foregroundStyle(Theme.accent)
            Text(summary).font(.th(25)).lineLimit(1).truncationMode(.tail)
                .id(summary).transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { finish(save: false) } label: {
                Text("تخطّي").font(.th(25)).foregroundStyle(.secondary).padding(.horizontal, 26.k).padding(.vertical, 12.k)
            }
            .buttonStyle(FollowTileStyle(radius: 30, accent: nil))
            Button { finish(save: true) } label: {
                Label("تم", systemImage: "checkmark").font(.th(29, .medium))
                    .padding(.horizontal, 40.k).padding(.vertical, 14.k)
            }
            .buttonStyle(AccentButtonStyle())
        }
        .padding(.horizontal, 28.k).padding(.vertical, 14.k)
        .glass(40.k)
        .animation(.easeOut(duration: 0.18), value: summary)
        .tvFocusSection()
    }
}

/// Settings row that opens the picker ("البطولات والأندية المتابعة").
struct FollowSettingsRow: View {
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4.k) {
                    Text("البطولات والأندية المتابعة")
                    Text("غيّر المباريات التي تظهر في الرئيسية").font(.th(25)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").font(.system(size: 20.k, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
        .listButton()
        .fullScreenCover(isPresented: $open) { FollowSetupView { open = false } }
    }
}

// MARK: - Pieces

/// Competition card: crest, name, "كامل" / "n أندية" chip, check when followed in full.
struct CompetitionCardLabel: View {
    let competition: FollowCompetition
    let mode: String?
    let clubCount: Int
    /// iPad: leave room for the "أندية" pill laid over the card. tvOS: false (the pill is its own button).
    let pill: Bool

    var body: some View {
        let c = competition
        let all = mode == "all"
        let some = !all && clubCount > 0
        return VStack(spacing: 8.k) {
            FollowCrest(url: c.logo, size: 70.k, asset: c.asset, badge: c.badge, icon: c.cup ? "trophy.fill" : "soccerball")
            Text(c.arabic).font(.th(22, .medium)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.6)
                .frame(maxHeight: .infinity)
            HStack(spacing: 6.k) {
                if all {
                    FollowChip(text: "كامل", color: Theme.accent)
                } else if some {
                    FollowChip(text: clubCount == 1 ? "نادي" : "\(clubCount) أندية", color: Theme.purple)
                } else {
                    Color.clear.frame(width: 1, height: 30.k)
                }
                Spacer(minLength: 0)
                if pill { ExpandPill(expanded: false).hidden() }
            }
        }
        .padding(.horizontal, 12.k).padding(.top, 16.k).padding(.bottom, 11.k)
        .frame(maxWidth: .infinity)
        .frame(height: 210.k)
        .overlay(alignment: .topLeading) { CheckBadge(on: all, size: 28.k).padding(11.k) }
    }
}

/// Club crest tile with a check when picked; Arabic name, English under it when translated.
struct ClubTileLabel: View {
    let club: ClubOption
    let selected: Bool

    var body: some View {
        let arabic = club.arabic
        let translated = arabic != club.name
        return VStack(spacing: 6.k) {
            FollowCrest(url: club.logo, size: 66.k)
                .scaleEffect(selected ? 1.06 : 1)
            Text(arabic).font(.th(22, .medium)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.55)
                .environment(\.layoutDirection, translated ? .rightToLeft : .leftToRight)
                .frame(maxHeight: .infinity)
            if translated {
                Text(club.name).font(.th(20)).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.6)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(.horizontal, 8.k).padding(.top, 14.k).padding(.bottom, 10.k)
        .frame(maxWidth: .infinity)
        .frame(height: 180.k)
        .overlay(alignment: .topLeading) { CheckBadge(on: selected, size: 26.k).padding(9.k) }
    }
}

/// Round crest: the logo on a soft disc, or an icon when there is none. ESPN's dark-background logo first.
struct FollowCrest: View {
    let url: String?
    let size: CGFloat
    var asset: String? = nil
    var badge = false
    var icon = "shield"

    private static var assets: [String: UIImage] = [:]
    private static func bundled(_ name: String) -> UIImage? {
        if let i = assets[name] { return i }
        let img = UIImage(named: name) ?? Bundle.main.path(forResource: name, ofType: nil).flatMap(UIImage.init(contentsOfFile:))
        assets[name] = img
        return img
    }

    var body: some View {
        if badge {
            TrophyBadge(size: size)
        } else {
            ZStack {
                if let a = asset, let img = Self.bundled(a) {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    RemoteImage(url: Self.darkLogo(url), maxPixel: 160, contentMode: .fit) {
                        RemoteImage(url: url, maxPixel: 160, contentMode: .fit) {
                            Image(systemName: icon).font(.system(size: size * 0.45)).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(size * 0.12)
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.09), in: Circle())
        }
    }

    /// ESPN keeps a dark-background version of each logo; dark crests (Premier League, Spurs) stay visible.
    static func darkLogo(_ url: String?) -> String? {
        url?.replacingOccurrences(of: "/soccer/500/", with: "/soccer/500-dark/")
    }
}

/// Saudi-green disc with a gold rim and trophy, for cups without a usable logo (King's Cup).
struct TrophyBadge: View {
    let size: CGFloat
    private static let gold = Color(red: 0.906, green: 0.776, blue: 0.42)
    private static let green = Color(red: 0.078, green: 0.627, blue: 0.353)

    var body: some View {
        Image(systemName: "trophy.fill")
            .font(.system(size: size * 0.48))
            .foregroundStyle(Self.gold)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [Self.green, Color(red: 0, green: 0.424, blue: 0.208)],
                                       startPoint: .top, endPoint: .bottom), in: Circle())
            .overlay(Circle().stroke(Self.gold, lineWidth: size * 0.045))
    }
}

/// Small round check that pops in when on.
struct CheckBadge: View {
    let on: Bool
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: size, height: size)
            .background(Theme.accent, in: Circle())
            .scaleEffect(on ? 1 : 0.6)
            .opacity(on ? 1 : 0)
            .animation(on ? .spring(response: 0.3, dampingFraction: 0.7) : .easeOut(duration: 0.12), value: on)
            .accessibilityHidden(!on)
            .accessibilityLabel("مختار")
    }
}

struct FollowChip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.th(20, .medium)).lineLimit(1)
            .padding(.horizontal, 11.k).padding(.vertical, 2.k)
            .background(color.opacity(0.22), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.6), lineWidth: 1))
    }
}

/// "أندية ⌄": opens the clubs of a competition.
struct ExpandPill: View {
    let expanded: Bool
    var body: some View {
        HStack(spacing: 4.k) {
            Text("أندية").font(.th(20))
            Image(systemName: "chevron.down").font(.system(size: 14.k, weight: .semibold))
                .rotationEffect(.degrees(expanded ? 180 : 0))
        }
        .padding(.horizontal, 12.k).padding(.vertical, 5.k)
        .background(Color.white.opacity(expanded ? 0.22 : 0.1), in: Capsule())
    }
}

/// Section title with a thin rule.
struct FollowSectionTitle: View {
    let text: String
    let icon: String
    var body: some View {
        HStack(spacing: 12.k) {
            Image(systemName: icon).font(.system(size: 26.k)).foregroundStyle(Theme.accent)
            Text(text).font(.th(29, .medium))
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
        }
        .padding(.top, 10.k).padding(.bottom, 16.k)
    }
}

/// Glass tile: accent edge and glow when picked; grows when focused (tvOS) or pressed (iPad).
struct FollowTileStyle: ButtonStyle {
    var radius: CGFloat
    var accent: Color?
    func makeBody(configuration: Configuration) -> some View {
        FollowTileBody(configuration: configuration, radius: radius * UI.k, accent: accent)
    }
}

private struct FollowTileBody: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    let accent: Color?
    @Environment(\.isFocused) private var focused

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .glass(radius, tint: accent.map { $0.opacity(0.6) })
            .overlay(shape.stroke(accent ?? .white.opacity(0.16), lineWidth: accent == nil ? 1 : 2.5))
            .overlay(shape.stroke(Color.white.opacity(focused ? 0.85 : 0), lineWidth: 3))
            .scaleEffect(configuration.isPressed ? 0.96 : (focused ? 1.06 : 1))
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 24, y: 12)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
            .animation(.easeOut(duration: 0.2), value: accent)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Filled accent button ("تم").
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { AccentButtonBody(configuration: configuration) }
}

private struct AccentButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @Environment(\.isFocused) private var focused

    var body: some View {
        configuration.label
            .foregroundStyle(.black)
            .background(Theme.accent, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(focused ? 0.9 : 0), lineWidth: 3))
            .scaleEffect(configuration.isPressed ? 0.96 : (focused ? 1.08 : 1))
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 20, y: 10)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: focused)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
