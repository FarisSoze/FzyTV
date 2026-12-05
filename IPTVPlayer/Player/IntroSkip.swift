import SwiftUI

/// Intro of a series episode, in seconds. Saved per series in settings "introMarks" (same key on every platform).
struct IntroMark: Codable, Equatable {
    var start: Double
    var end: Double

    var isValid: Bool { start >= 0 && end > start }
}

/// "تخطي المقدمة" for series episodes. Where the intro comes from, in order:
/// 1. a chapter in the file named like an intro (intro / opening / مقدمة),
/// 2. the mark saved for this series,
/// 3. learning: the first forward jump of 30–180 s in the first 5 minutes is saved as the series mark.
final class IntroSkip: ObservableObject {
    /// The button is on screen.
    @Published private(set) var visible = false
    private(set) var intro: IntroMark?

    private var seriesId: String?
    private var chapterTries = 0
    private var learnedThisEpisode = false
    private var skipping = false
    // A run of seeks close together (several presses, a slider drag) counts as one jump.
    private var seekFrom: Double?
    private var seekTo: Double = 0
    private var settle: DispatchWorkItem?

    static let learnWindow: Double = 300
    static let learnRange: ClosedRange<Double> = 30...180
    static let hideAfter: Double = 3

    /// A new episode starts (or nothing to do: pass nil for live and movies).
    func reset(series: String?) {
        seriesId = series
        settle?.cancel(); settle = nil
        seekFrom = nil
        chapterTries = 0
        learnedThisEpisode = false
        skipping = false
        intro = series.flatMap { AppStore.shared.settings.introMarks[$0] }.flatMap { $0.isValid ? $0 : nil }
        visible = false
    }

    /// Called on every time update of the player.
    func update(_ pc: PlayerController) {
        guard seriesId != nil else { if visible { visible = false }; return }
        // Chapters show up once the file is open; look a few times, then stop.
        if chapterTries < 20, pc.length > 0 {
            chapterTries += 1
            if let ch = pc.introChapter() {
                intro = ch
                chapterTries = 20
            }
        }
        let t = pc.time
        let show: Bool
        if let i = intro, !skipping { show = t >= i.start && t < i.end + Self.hideAfter } else { show = false }
        if show != visible { visible = show }
    }

    /// Jump to the end of the intro.
    func skip(_ pc: PlayerController) {
        guard let i = intro else { return }
        visible = false
        guard pc.time < i.end, pc.length > 0 else { return }
        skipping = true
        pc.seek(by: i.end - pc.time)
        // Let the new time arrive before the button may show again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.skipping = false }
    }

    /// A seek the user made (remote, slider, buttons). Learns the intro when none is known yet.
    func userSeek(from: Double, to: Double) {
        guard seriesId != nil, !skipping, !learnedThisEpisode, intro == nil else { return }
        if seekFrom == nil { seekFrom = from }
        seekTo = to
        settle?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.finishSeek() }
        settle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    private func finishSeek() {
        defer { seekFrom = nil; settle = nil }
        guard let from = seekFrom, let id = seriesId, intro == nil else { return }
        let jump = seekTo - from
        guard from < Self.learnWindow, Self.learnRange.contains(jump) else { return }
        let mark = IntroMark(start: max(0, from), end: seekTo)
        learnedThisEpisode = true
        intro = mark
        AppStore.shared.settings.introMarks[id] = mark
    }

    /// Chapter titles that mean "intro".
    static func isIntroTitle(_ name: String) -> Bool {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        if n == "op" || n == "intro" { return true }
        return n.contains("intro") || n.contains("opening") || n.contains("مقدمة") || n.contains("مقدّمة") || n.contains("المقدمة")
    }
}

/// The skip button. Remote: focusable (it takes focus when it appears over the bare picture).
/// iPad: tap, or S on a keyboard.
struct SkipIntroButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("تخطي المقدمة", systemImage: "forward.fill")
                .font(.th(29, .medium))
                .padding(.horizontal, 12.k).padding(.vertical, 4.k)
        }
        .buttonStyle(.bordered)
        #if !os(tvOS)
        .keyboardShortcut("s", modifiers: [])
        #endif
        .accessibilityLabel("تخطي المقدمة")
    }
}

/// Settings row: how many series have a saved intro, and a button that forgets them all.
struct IntroMarksRow: View {
    @ObservedObject private var store = AppStore.shared
    @State private var confirm = false

    var body: some View {
        let n = store.settings.introMarks.count
        Button(role: .destructive) { confirm = true } label: {
            Label(n > 0 ? "مسح مقدمات المسلسلات المحفوظة (\(n))" : "ما فيه مقدمات مسلسلات محفوظة", systemImage: "forward.end")
        }
        .disabled(n == 0)
        .confirmationDialog("مسح مقدمات المسلسلات المحفوظة؟", isPresented: $confirm, titleVisibility: .visible) {
            Button("مسح", role: .destructive) { store.settings.introMarks = [:] }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("زر «تخطي المقدمة» يرجع يتعلّم المقدمة من أول تقديم تسويه.")
        }
    }
}
