import SwiftUI

enum VideoAspect: String, CaseIterable, Identifiable {
    case fit, fill, stretch, ratio16x9, ratio4x3, ratio21x9
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fit: return "ملاءمة"
        case .fill: return "تعبئة"
        case .stretch: return "تمديد"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio21x9: return "21:9"
        }
    }
}

struct VLCVideoView: UIViewRepresentable {
    let controller: PlayerController
    func makeUIView(context: Context) -> UIView { controller.view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Full-screen player.
/// Remote: click = show info · up/down = change channel (live) · left/right = ± seek step (movies)
/// Play/Pause = pause (movies) or stream info (live) · Menu = back.
struct PlayerScreen: View {
    let item: PlayItem
    @Environment(\.dismiss) private var dismiss
    @StateObject private var pc = PlayerController()
    @StateObject private var intro = IntroSkip()
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var epg = EPGService.shared

    @State private var liveIndex = 0
    @State private var liveList: [Channel] = []
    @State private var overlay = true
    @State private var showStats = AppStore.shared.settings.showStats
    @State private var hideTask: DispatchWorkItem?
    @State private var zapBanner = false
    @State private var showTracks = false
    @State private var showError = false
    @State private var errorTask: DispatchWorkItem?
    @State private var saveTimer: Timer?
    @State private var episodeIndex = 0
    @FocusState private var focus: Focus?

    enum Focus: Hashable { case surface, stats, fav, tracks, aspect, next, scrub, skipIntro }

    /// Seconds per skip, from Settings (5, 10, 15 or 30).
    private var seekStep: Int { AppStore.Settings.seekStepValue(store.settings.seekStep) }
    private var isLive: Bool { if case .live = item { return true } else { return false } }
    private var channel: Channel? { liveList.indices.contains(liveIndex) ? liveList[liveIndex] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoView(controller: pc).ignoresSafeArea()

            #if os(tvOS)
            // Invisible full-screen button: receives clicks and arrow presses.
            Button(action: { toggleOverlay() }) { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(BareButtonStyle())
                .focused($focus, equals: .surface)
                .disabled((UI.isTV && overlay) || showTracks)
                .ignoresSafeArea()
            #else
            // iPad: tap, double-tap seek, volume / brightness drags, channel swipe (PlayerTouchLayer.swift).
            PlayerTouchLayer(pc: pc, isLive: isLive, seekStep: seekStep,
                             onSingleTap: { if !showTracks { toggleOverlay() } }, onZap: { zap($0) })
                .disabled(showTracks)
            #endif

            if pc.isLoading && !pc.failed {
                ProgressView().scaleEffect(1.6)
            }
            if showError && !pc.isPlaying {
                VStack(spacing: 12.k) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 56.k)).foregroundStyle(.yellow)
                    Text(isLive ? "ما قدرت أشغّل هذي القناة" : "ما قدرت أشغّل هذا الملف").font(.th(36, .medium))
                    Text(isLive ? "جرّب قناة ثانية، أو غيّر صيغة البث من الإعدادات" : "الملف مو متاح على السيرفر الحين. جرّب بعد شوي.")
                        .font(.th(25)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(40.k)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30.k, style: .continuous))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }

            if showStats {
                StatsPanel(stats: pc.stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(50.k)
                    .allowsHitTesting(false)
            }

            if zapBanner, let ch = channel, !overlay {
                ZapBanner(channel: ch, now: epg.now(ch))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 50.k)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if showTracks {
                TracksPanel(pc: pc, isLive: isLive, sources: audioSources) { showTracks = false; showOverlay() }
                    .transition(.opacity)
            }

            #if !os(tvOS)
            // The centre target remains available while the controls are hidden.
            Button {
                pc.togglePause()
                if pc.isPlaying { showOverlay(focused: false) }
            } label: {
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    if !pc.isPlaying && !pc.isLoading && !pc.failed {
                        Image(systemName: "play.fill")
                            .font(.system(size: 72, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(radius: 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: 150, height: 150)
            }
            .buttonStyle(.plain)
            .disabled(showTracks || pc.isLoading || pc.failed)
            .accessibilityLabel(pc.isPlaying ? "إيقاف مؤقت" : "تشغيل")
            #endif

            if intro.visible && !showTracks {
                // Bottom right (leading in this right-to-left layout), above the controls when they show.
                SkipIntroButton { intro.skip(pc); if focus == .skipIntro { focus = overlay ? .stats : .surface } }
                    .focused($focus, equals: .skipIntro)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 70.k)
                    .padding(.bottom, overlay ? (UI.phone ? 420.k : 300.k) : 90.k)     // phone: the bar wraps taller
                    .transition(.opacity)
            }

            if overlay && !showTracks {
                bottomBar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                #if !os(tvOS)
                touchControls.transition(.opacity)
                #endif
            }
        }
        .font(.th(29))
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear(perform: start)
        .onDisappear(perform: finish)
        .onChange(of: pc.failed) { failed in
            errorTask?.cancel()
            showError = failed && !pc.isPlaying
            if showError {
                let task = DispatchWorkItem { showError = false }
                errorTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: task)
            }
        }
        .onChange(of: pc.time) { _ in intro.update(pc) }
        .onChange(of: intro.visible) { shown in
            // Remote: over the bare picture the button takes focus, so a click skips.
            if shown, UI.isTV, !overlay, !showTracks { focus = .skipIntro }
            if !shown, focus == .skipIntro { focus = overlay ? .stats : .surface }
        }
        .animation(.easeOut(duration: 0.2), value: intro.visible)
        .onChange(of: pc.isPlaying) { playing in
            if playing { errorTask?.cancel(); showError = false }
        }
        #if os(tvOS)
        .onMoveCommand(perform: move)
        .onPlayPauseCommand {
            pc.togglePause(); showOverlay()
        }
        .onExitCommand {
            if showTracks { showTracks = false; showOverlay() }
            else if overlay { hideOverlay() } else { dismiss() }
        }
        #else
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
        .animation(.easeOut(duration: 0.22), value: overlay)
        .animation(.easeOut(duration: 0.22), value: zapBanner)
        .onChange(of: pc.stats) { s in
            if isLive, let ch = channel, s.height > 0 {
                QualityStore.shared.record(ch, width: s.width, height: s.height, fps: s.fps, codec: s.codecShort)
            }
        }
    }

    // MARK: Bottom bar
    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 18.k) {
            HStack(alignment: .center, spacing: 24.k) {
                if isLive, let ch = channel {
                    RemoteImage(url: ch.logo, maxPixel: 200, contentMode: .fit) {
                        Image(systemName: "tv").font(.system(size: 40.k)).foregroundStyle(.secondary)
                    }
                    .frame(width: 110.k, height: 80.k)
                    VStack(alignment: .leading, spacing: 6.k) {
                        Text("\(ch.number)  \(ch.name)").font(.th(46, .medium)).lineLimit(1)
                        if let ext = pc.externalAudio {
                            Label("الصوت من: \(ext.name)  (\(TracksPanel.delayText(pc.audioDelay)))", systemImage: "speaker.wave.2.fill")
                                .font(.th(25)).foregroundStyle(pc.externalFailed ? .orange : Theme.accent)
                        }
                        if let now = epg.now(ch) {
                            Text(now.title).font(.th(29, .medium)).foregroundStyle(.secondary).lineLimit(1)
                            ProgressView(value: now.progress).tint(Theme.accent).frame(maxWidth: 520.k)
                            Text("\(Fmt.time.string(from: now.start)) – \(Fmt.time.string(from: now.end))")
                                .font(.th(25)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let next = epg.items(ch).dropFirst().first {
                        VStack(alignment: .trailing, spacing: 4.k) {
                            Text("التالي · \(Fmt.time.string(from: next.start))").font(.th(25)).foregroundStyle(.secondary)
                            Text(next.title).font(.th(29, .medium)).lineLimit(1)
                        }.frame(maxWidth: 420.k, alignment: .trailing)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8.k) {
                        Text(title).font(.th(46, .medium)).lineLimit(1)
                        #if os(tvOS)
                        ScrubBar(pc: pc, onActivity: { showOverlay(focused: false) }, onUp: { hideOverlay() })
                            .focused($focus, equals: .scrub)
                        #else
                        HStack(spacing: 16.k) {
                            Text(Fmt.clock(pc.time)).monospacedDigit()
                            Slider(value: Binding(get: { pc.length > 0 ? pc.time / pc.length : 0 },
                                                  set: { pc.seek(to: $0); showOverlay(focused: false) }))
                                .tint(Theme.accent)
                            Text(Fmt.clock(pc.length)).monospacedDigit()
                        }
                        .font(.th(29, .medium))
                        .environment(\.layoutDirection, .leftToRight)   // timeline runs left → right, like Apple's player
                        #endif
                    }
                }
            }

            HStack(spacing: 20.k) {
                Button { pc.togglePause(); showOverlay() } label: {
                    Label(pc.isPlaying ? "إيقاف مؤقت" : "تشغيل", systemImage: pc.isPlaying ? "pause.fill" : "play.fill")
                }
                Button { showStats.toggle(); showOverlay() } label: {
                    Label(showStats ? "إخفاء بيانات البث" : "بيانات البث", systemImage: "waveform.path.ecg")
                }
                .focused($focus, equals: .stats)
                if isLive, let ch = channel {
                    Button { store.toggleFav("live", ch.id); showOverlay() } label: {
                        Label(store.isFav("live", ch.id) ? "إزالة من المفضلة" : "المفضلة",
                              systemImage: store.isFav("live", ch.id) ? "star.fill" : "star")
                    }
                    .focused($focus, equals: .fav)
                }
                Button { overlay = false; showTracks = true } label: { Label("الصوت والترجمة", systemImage: "captions.bubble") }
                    .focused($focus, equals: .tracks)
                // Cycles the modes (Menu needs tvOS 17; the app supports tvOS 16).
                Button {
                    let all = VideoAspect.allCases
                    let i = all.firstIndex(of: pc.aspect) ?? 0
                    pc.setAspect(all[(i + 1) % all.count])
                    showOverlay()
                } label: {
                    Label("الشاشة: \(pc.aspect.label)", systemImage: "aspectratio")
                }
                .focused($focus, equals: .aspect)
                HStack(spacing: 10.k) {
                    Button { pc.changeVolume(by: -10); showOverlay(focused: false) } label: { Image(systemName: "speaker.wave.1.fill") }
                        .accessibilityLabel("اخفض الصوت")
                    Text("\(pc.volume)%").font(.th(25, .medium)).monospacedDigit().frame(minWidth: 80.k)
                    Button { pc.changeVolume(by: 10); showOverlay(focused: false) } label: { Image(systemName: "speaker.wave.3.fill") }
                        .accessibilityLabel("ارفع الصوت")
                }
                .environment(\.layoutDirection, .leftToRight)
                if case .episode(_, _, let list) = item, episodeIndex + 1 < list.count {
                    Button { playEpisode(episodeIndex + 1) } label: { Label("الحلقة التالية", systemImage: "forward.end.fill") }
                        .focused($focus, equals: .next)
                }
            }
            .buttonStyle(.bordered)
            .phoneScroll()     // iPhone: the row is wider than the screen
        }
        .padding(.horizontal, 70.k)
        .padding(.top, 40.k)
        .padding(.bottom, 50.k)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    #if !os(tvOS)
    /// iPad: close, change channel, play / pause, ± seek step.
    private var touchControls: some View {
        VStack {
            HStack(spacing: 18) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("إغلاق")
                Spacer()
                if isLive, liveList.count > 1 {
                    Button { zap(-1) } label: {
                        Image(systemName: "chevron.up").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("القناة السابقة")
                    Button { zap(1) } label: {
                        Image(systemName: "chevron.down").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("القناة التالية")
                }
            }
            .padding(24)
            Spacer()
            if !isLive {
                // iPhone: wider apart, so they sit either side of the centre play / pause target, not on it.
                HStack(spacing: UI.phone ? 170 : 40) {
                    Button { pc.seek(by: Double(-seekStep)); showOverlay(focused: false) } label: {
                        Image(systemName: "gobackward.\(seekStep)").frame(width: 60, height: 60).contentShape(Rectangle())
                    }
                    .accessibilityLabel("ترجيع \(seekStep) ثانية")
                    Button { pc.seek(by: Double(seekStep)); showOverlay(focused: false) } label: {
                        Image(systemName: "goforward.\(seekStep)").frame(width: 60, height: 60).contentShape(Rectangle())
                    }
                    .accessibilityLabel("تقديم \(seekStep) ثانية")
                }
                .font(.system(size: 38))
                .foregroundStyle(.white)
                .environment(\.layoutDirection, .leftToRight)
            }
            Spacer()
            Spacer()
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
    #endif

    /// Channels offered as a sound source: favorites first, then this category.
    private var audioSources: [Channel] {
        let lib = Library.shared
        let p = "\(store.active?.id ?? "")|live|"
        let favs = store.favorites.filter { $0.hasPrefix(p) }.compactMap { lib.channelById[String($0.dropFirst(p.count))] }
        var seen = Set<String>([channel?.id ?? ""])
        return (favs + liveList).filter { seen.insert($0.id).inserted }.prefix(80).map { $0 }
    }

    private var title: String {
        switch item {
        case .live(let c, _): return c.name
        case .movie(let m): return m.name
        case .episode(let e, let s, _): return "\(s.name) · \(e.title)"
        }
    }

    // MARK: Actions
    private func start() {
        PlayerPresence.open += 1
        if case .episode(_, let s, _) = item { intro.reset(series: s.id) } else { intro.reset(series: nil) }
        let skipper = intro
        pc.onUserSeek = { [weak skipper] from, to in skipper?.userSeek(from: from, to: to) }
        switch item {
        case .live(let ch, let list):
            liveList = list.isEmpty ? [ch] : list
            liveIndex = liveList.firstIndex(of: ch) ?? 0
            playLive()
        case .movie(let m):
            pc.play(m.url, startAt: store.resumeTime("movie-" + m.id), live: false)
            pc.setNowPlaying(title: m.name, subtitle: "FzyTV", live: false)
            startSaving()
        case .episode(let e, _, let list):
            episodeIndex = list.firstIndex(of: e) ?? 0
            pc.play(e.url, startAt: store.resumeTime("ep-" + e.id), live: false)
            if case .episode(_, let s, _) = item { pc.setNowPlaying(title: e.title, subtitle: s.name, live: false) }
            startSaving()
        }
        showOverlay()
    }

    private func playLive() {
        guard let ch = channel else { return }
        pc.play(ch.url, live: true)
        pc.setNowPlaying(title: ch.name, subtitle: epg.now(ch)?.title ?? "FzyTV", live: true)
        store.addRecent(ch.id)
        epg.request(ch)
    }

    private func playEpisode(_ i: Int) {
        guard case .episode(_, _, let list) = item, list.indices.contains(i) else { return }
        saveProgress()
        episodeIndex = i
        let e = list[i]
        if case .episode(_, let s, _) = item { intro.reset(series: s.id) }
        pc.play(e.url, startAt: store.resumeTime("ep-" + e.id), live: false)
        showOverlay()
    }

    #if os(tvOS)
    private func move(_ d: MoveCommandDirection) {
        if showTracks { return }                 // arrows move inside the panel, never change channel
        if overlay {
            // Live: nothing sits above the buttons, so up closes the controls.
            if isLive && d == .up { hideOverlay() } else { showOverlay() }
            return
        }
        if isLive {
            switch d {
            case .up: zap(-1)
            case .down: zap(1)
            default: showOverlay()
            }
        } else {
            switch d {
            case .left: pc.seek(by: Double(-seekStep)); showOverlay(focused: false)
            case .right: pc.seek(by: Double(seekStep)); showOverlay(focused: false)
            default: showOverlay()
            }
        }
    }
    #endif

    private func zap(_ step: Int) {
        guard liveList.count > 1 else { return }
        liveIndex = (liveIndex + step + liveList.count) % liveList.count
        playLive()
        zapBanner = true
        let w = DispatchWorkItem { zapBanner = false }
        hideTask?.cancel(); hideTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func toggleOverlay() { overlay ? hideOverlay() : showOverlay() }

    private func showOverlay(focused: Bool = true) {
        if !overlay {
            overlay = true
            if focused { DispatchQueue.main.async { focus = .stats } }
        }
        if let ch = channel { epg.request(ch) }
        let w = DispatchWorkItem { hideOverlay() }
        hideTask?.cancel(); hideTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    private func hideOverlay() {
        hideTask?.cancel()
        overlay = false
        DispatchQueue.main.async { focus = UI.isTV && intro.visible ? .skipIntro : .surface }
    }

    // MARK: Resume points for movies / episodes
    private func startSaving() {
        saveTimer?.invalidate()
        let t = Timer(timeInterval: 10, repeats: true) { _ in saveProgress() }
        RunLoop.main.add(t, forMode: .common)
        saveTimer = t
    }

    private func saveProgress() {
        let key: String
        switch item {
        case .live: return
        case .movie(let m): key = "movie-" + m.id
        case .episode(_, _, let list):
            guard list.indices.contains(episodeIndex) else { return }
            key = "ep-" + list[episodeIndex].id
        }
        guard pc.length > 60 else { return }
        let t = pc.time, len = pc.length
        if isFinished(t, len) { store.setResume(key, 0) }
        else if t > 30 { store.setResume(key, t) }
        // Length, last-watched time and the Continue rows.
        switch item {
        case .live: break
        case .movie(let m): WatchProgress.shared.recordMovie(m, position: t, duration: len)
        case .episode(_, let s, let list):
            WatchProgress.shared.recordEpisode(list[episodeIndex], series: s, list: list, position: t, duration: len)
        }
    }

    private func finish() {
        errorTask?.cancel()
        PlayerPresence.open = max(0, PlayerPresence.open - 1)
        saveProgress()
        saveTimer?.invalidate()
        hideTask?.cancel()
        pc.stop()
    }
}

/// Button that draws nothing extra (used for the invisible tap surface).
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct StatsPanel: View {
    let stats: StreamStats

    var body: some View {
        VStack(alignment: .leading, spacing: 10.k) {
            Label("بيانات البث".tw, systemImage: "waveform.path.ecg").font(.th(29, .medium)).foregroundStyle(Theme.accent)
            row("الفيديو", stats.videoCodec)
            row("الدقة", stats.resolution)
            row("الفريمات", stats.nominalFPS == "—" ? stats.measuredFPS : "\(stats.nominalFPS) (فعلي \(stats.measuredFPS))")
            row("معدل البيانات", stats.bitrate)
            row("الصوت", stats.audioCodec)
            row("قنوات الصوت", stats.audioDetail)
            row("فريمات ضايعة", "\(stats.dropped)")
            if stats.buffering { Text("يحمّل…").font(.th(25)).foregroundStyle(.yellow) }
        }
        .font(.th(25))
        .padding(28.k)
        .frame(width: 560.k, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26.k, style: .continuous))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(.th(25, .medium)).monospacedDigit().environment(\.layoutDirection, .leftToRight)
        }
    }
}

struct ZapBanner: View {
    let channel: Channel
    let now: EPGItem?

    var body: some View {
        HStack(spacing: 20.k) {
            RemoteImage(url: channel.logo, maxPixel: 160, contentMode: .fit) { Image(systemName: "tv") }
                .frame(width: 80.k, height: 56.k)
            VStack(alignment: .leading, spacing: 4.k) {
                Text("\(channel.number)  \(channel.name)").font(.th(36, .medium)).lineLimit(1)
                if let n = now { Text(n.title).font(.th(25)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(.horizontal, 30.k).padding(.vertical, 18.k)
        .background(.ultraThinMaterial, in: Capsule())
        .frame(maxWidth: 1100.k)
    }
}

/// Audio / subtitle picker drawn inside the player, plus "sound from another channel".
struct TracksPanel: View {
    @ObservedObject var pc: PlayerController
    let isLive: Bool
    let sources: [Channel]
    let close: () -> Void
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30.k) {
            if choosing {
                chooser
            } else {
                HStack(alignment: .top, spacing: 60.k) {
                    column("الصوت".tw, pc.audioTracks, current: pc.currentAudio) { pc.setAudio($0) }
                    column("الترجمة".tw, pc.subtitleTracks, current: pc.currentSubtitle) { pc.setSubtitle($0) }
                    if isLive { externalColumn }
                }
                .phoneScroll([.horizontal, .vertical])     // iPhone: long track lists don't fit the height
                Button(action: close) { Label("رجوع", systemImage: "chevron.backward") }
            }
        }
        .padding(UI.phone ? 30.k : 50.k)
        .frame(maxWidth: 1600.k, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 34.k, style: .continuous))
        .tvFocusSection()
    }

    private func column(_ title: String, _ items: [PlayerController.Track], current: Int32, pick: @escaping (Int32) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 14.k) {
            Text(title).font(.th(36, .medium))
            if items.isEmpty { Text("ما فيه خيارات").foregroundStyle(.secondary) }
            ForEach(items) { t in
                Button { pick(t.id); close() } label: {
                    Label(t.name, systemImage: current == t.id ? "checkmark.circle.fill" : "circle")
                        .frame(minWidth: 340.k, alignment: .leading)
                }
            }
        }
    }

    // MARK: Sound from another channel
    private var externalColumn: some View {
        VStack(alignment: .leading, spacing: 14.k) {
            Text("صوت من قناة ثانية".tw).font(.th(36, .medium))
            if let ext = pc.externalAudio {
                Text("الصوت الحين من: \(ext.name)").font(.th(25, .medium))
                if pc.externalFailed {
                    Text("ما قدرت أشغّل صوت هذي القناة. غالباً اشتراكك يسمح باتصال واحد بس.")
                        .font(.th(22)).foregroundStyle(.orange).frame(maxWidth: 520.k, alignment: .leading)
                }
                Text("تأخير الصوت: \(Self.delayText(pc.audioDelay))").font(.th(29, .medium)).monospacedDigit()
                Text("زِد التأخير إذا الصوت يسبق الصورة، ونقّصه إذا الصوت متأخر.")
                    .font(.th(20)).foregroundStyle(.secondary).frame(maxWidth: 520.k, alignment: .leading)
                HStack(spacing: 12.k) {
                    Button("−1") { pc.setAudioDelay(pc.audioDelay - 1) }
                    Button("−¼") { pc.setAudioDelay(pc.audioDelay - 0.25) }
                    Button("+¼") { pc.setAudioDelay(pc.audioDelay + 0.25) }
                    Button("+1") { pc.setAudioDelay(pc.audioDelay + 1) }
                }
                .environment(\.layoutDirection, .leftToRight)
                Button { pc.setAudioDelay(0) } label: { Label("صفّر التأخير", systemImage: "arrow.counterclockwise") }
                Button { choosing = true } label: { Label("قناة ثانية", systemImage: "arrow.left.arrow.right") }
                Button { pc.stopExternalAudio() } label: { Label("رجّع صوت القناة", systemImage: "speaker.slash") }
            } else {
                Text("مثلاً: صورة البث الأجنبي مع تعليق عربي من قناة ثانية.")
                    .font(.th(22)).foregroundStyle(.secondary).frame(maxWidth: 520.k, alignment: .leading)
                if let n = Library.shared.catalog.maxConnections {
                    Text(n > 1 ? "اشتراكك يسمح بـ \(n) اتصالات" : "اشتراكك يسمح باتصال واحد، فغالباً ما راح تشتغل")
                        .font(.th(22)).foregroundStyle(n > 1 ? .green : .orange)
                }
                Button { choosing = true } label: { Label("اختر القناة", systemImage: "speaker.wave.2") }
            }
        }
    }

    private var chooser: some View {
        SourceChooser(favorites: sources) { ch in pc.startExternalAudio(ch); choosing = false } back: { choosing = false }
    }

    static func delayText(_ d: Double) -> String {
        if d == 0 { return "بدون" }
        var v = String(format: "%.2f", abs(d))
        while v.hasSuffix("0") { v.removeLast() }
        if v.hasSuffix(".") { v.removeLast() }
        return (d > 0 ? "+" : "−") + v + " ث"
    }
}

#if os(tvOS)
/// tvOS seek bar: select it, then press or swipe left / right to move (faster when you keep going);
/// it jumps there a moment after you stop, or right away when you click.
struct ScrubBar: View {
    @ObservedObject var pc: PlayerController
    let onActivity: () -> Void
    /// Up arrow: hide the controls and go back to the full picture.
    var onUp: (() -> Void)? = nil
    @State private var target: Double?
    @State private var commit: DispatchWorkItem?
    @State private var lastMove = Date.distantPast
    @State private var streak = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shown = target ?? pc.time
        let frac = pc.length > 0 ? max(0, min(1, shown / pc.length)) : 0
        HStack(spacing: 16.k) {
            Text(Fmt.clock(shown)).monospacedDigit().foregroundStyle(target == nil ? Color.primary : Theme.accent)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25))
                    Capsule().fill(Theme.accent).frame(width: g.size.width * frac)
                    Circle().fill(.white)
                        .frame(width: focused ? 30.k : 18.k, height: focused ? 30.k : 18.k)
                        .shadow(radius: 6)
                        .offset(x: g.size.width * frac - (focused ? 15.k : 9.k))
                }
                .frame(height: focused ? 14.k : 8.k)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 40.k)
            Text(Fmt.clock(pc.length)).monospacedDigit()
        }
        .font(.th(29, .medium))
        .padding(.vertical, 8.k).padding(.horizontal, 12.k)
        .background(Color.white.opacity(focused ? 0.12 : 0), in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
        .focusable(true)
        .focused($focused)
        .onMoveCommand { d in
            guard pc.length > 0 else { return }
            switch d {
            case .left: nudge(-1)
            case .right: nudge(1)
            case .up:
                if target != nil { apply() }
                onUp?()
            default: break
            }
        }
        .onPlayPauseCommand { apply() }
        .onTapGesture { apply() }
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    private func nudge(_ dir: Double) {
        onActivity()
        streak = Date().timeIntervalSince(lastMove) < 0.6 ? streak + 1 : 0
        lastMove = Date()
        let step: Double = streak < 3 ? 10 : (streak < 8 ? 30 : 60)
        target = max(0, min(pc.length - 2, (target ?? pc.time) + dir * step))
        commit?.cancel()
        let w = DispatchWorkItem { apply() }
        commit = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    private func apply() {
        commit?.cancel()
        guard let t = target, pc.length > 0 else { return }
        pc.seek(to: t / pc.length)
        target = nil
        onActivity()
    }
}
#endif

/// Pick the channel whose sound you want: search everything, or browse by category.
struct SourceChooser: View {
    let favorites: [Channel]
    let pick: (Channel) -> Void
    let back: () -> Void
    @ObservedObject private var lib = Library.shared
    @State private var query = ""
    @State private var cat = "__fav"

    private var list: [Channel] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.count >= 2 {
            let needle = q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return Array(lib.catalog.live.lazy.filter {
                $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle)
            }.prefix(80))
        }
        return cat == "__fav" ? favorites : lib.channels(cat)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16.k) {
            Text("اختر القناة اللي تبي صوتها".tw).font(.th(36, .medium))
            TextField("ابحث باسم القناة (مثلاً: SSC أو الكأس)", text: $query)
                .font(.th(29))
                .frame(maxWidth: 900.k)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12.k) {
                    chip("__fav", "المفضلة والتصنيف الحالي")
                    ForEach(lib.catalog.liveCats) { c in chip(c.id, c.name) }
                }
                .padding(.vertical, 10.k)
            }
            .tvFocusSection()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8.k) {
                    ForEach(list) { ch in
                        Button { pick(ch) } label: {
                            ChannelRow(channel: ch, isFav: false).frame(width: 1100.k, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 10.k)
            }
            .frame(maxHeight: UI.phone ? 300.k : 520.k)
            .tvFocusSection()
            Button(action: back) { Label("رجوع", systemImage: "chevron.backward") }
        }
    }

    private func chip(_ id: String, _ name: String) -> some View {
        Button { cat = id; query = "" } label: {
            Text(name).font(.th(25, cat == id ? .medium : .regular))
                .padding(.horizontal, 20.k).padding(.vertical, 8.k)
        }
        .buttonStyle(GlassButtonStyle(radius: 16, tint: cat == id ? Theme.purple : nil))
    }
}
