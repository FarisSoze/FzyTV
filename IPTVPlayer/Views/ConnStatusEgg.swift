import SwiftUI

// MARK: - Connection count on the home greeting

/// "N اتصال من M" at the far end of the greeting line (Xtream accounts only). Same rules as Windows (conn_status.dart).
struct ConnStatus: Equatable {
    enum Tone { case normal, busy, denied }
    let text: String
    let tone: Tone
    var hint: String? = nil

    var color: Color {
        switch tone {
        case .normal: return .white
        case .busy: return Color(red: 1.0, green: 0.84, blue: 0.25)     // amber
        case .denied: return Color(red: 1.0, green: 0.35, blue: 0.35)
        }
    }

    /// `active`/`max` come from player_api user_info; `httpError` is the status of the last failed call.
    /// While this app plays, its own stream is one of the `active` connections and is not "another device".
    /// nil = show nothing (M3U, or the server does not report the fields).
    static func make(xtream: Bool, active: Int?, max: Int?, httpError: Int? = nil, playing: Bool = false) -> ConnStatus? {
        guard xtream else { return nil }
        if let e = httpError, e == 401 || e == 403 { return ConnStatus(text: "الاشتراك مرفوض (\(e))", tone: .denied) }
        guard let active = active, let max = max, max > 0 else { return nil }
        let others = active - (playing ? 1 : 0)
        if others >= max { return ConnStatus(text: "\(active) اتصال من \(max)", tone: .busy, hint: "مشغول في جهاز ثاني") }
        return ConnStatus(text: "\(active) اتصال من \(max)", tone: .normal)
    }
}

struct ConnPill: View {
    let status: ConnStatus

    var body: some View {
        HStack(spacing: 10.k) {
            Image(systemName: status.tone == .denied ? "nosign" : "person.2.fill").font(.system(size: 22.k, weight: .semibold))
            Text(status.text).font(.th(24, .medium))
            if let h = status.hint {
                Text("·").foregroundStyle(.tertiary)
                Text(h).font(.th(21)).opacity(0.85)
            }
        }
        .foregroundStyle(status.color)
        .padding(.horizontal, 22.k).padding(.vertical, 11.k)
        .glass(30.k, tint: status.tone == .normal ? nil : status.color)
    }
}

/// Open player screens; their stream counts as one of the account's connections.
enum PlayerPresence {
    static var open = 0 {
        didSet {
            // After the last player closes, give the panel a moment to drop the stream, then recount.
            if open == 0 && oldValue > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if open == 0 { Library.shared.refreshConnections() } }
            }
        }
    }
}

// MARK: - Hidden card

/// Counts quick taps: `tap()` is true on the `count`th tap inside `window` seconds, then starts over.
final class TapBurst {
    let count: Int
    let window: TimeInterval
    private var taps: [Date] = []
    init(count: Int = 7, window: TimeInterval = 3) { self.count = count; self.window = window }

    func tap(_ now: Date = Date()) -> Bool {
        taps.append(now)
        taps.removeAll { now.timeIntervalSince($0) > window }
        if taps.count >= count { taps.removeAll(); return true }
        return false
    }
}

/// Written by the human; keep every word and comma. The card breaks the line after each comma.
let eggText = "البرنامج اهداء لمن ولِد من رحم المعاناة, يا من كل البرامج تعانده وكل الاجهزة تخرب على يده, العظيم ابو منور"

/// The card. Dismissed by a tap / select, Menu on the remote, or Esc on a keyboard.
struct EggCard: View {
    let close: () -> Void

    var body: some View {
        let parts = eggText.components(separatedBy: ", ")
        let lines = parts.enumerated().map { $0.offset < parts.count - 1 ? $0.element + "," : $0.element }
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture(perform: close)
            Button(action: close) {
                VStack(spacing: 10.k) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        let last = i == lines.count - 1
                        Text(l).font(.th(last ? 40 : 28, last ? .medium : .regular))
                            .foregroundStyle(last ? Theme.accent : .white)
                            .multilineTextAlignment(.center)
                            .padding(.top, last ? 14.k : 0)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 50.k).padding(.vertical, 44.k)
                .frame(maxWidth: 900.k)
                .glass(40.k)
            }
            .buttonStyle(BareButtonStyle())
            #if !os(tvOS)
            .keyboardShortcut(.cancelAction)
            #endif
        }
        #if os(tvOS)
        .onExitCommand(perform: close)
        #endif
        .environment(\.layoutDirection, .rightToLeft)
    }
}

extension View {
    /// Shows the hidden card over everything while `isPresented` is true.
    @ViewBuilder func eggCover(_ isPresented: Binding<Bool>) -> some View {
        if #available(iOS 16.4, tvOS 16.4, *) {
            self.fullScreenCover(isPresented: isPresented) {
                EggCard { isPresented.wrappedValue = false }.presentationBackground(.clear)
            }
        } else {
            self.fullScreenCover(isPresented: isPresented) { EggCard { isPresented.wrappedValue = false } }
        }
    }
}
