#if os(iOS)
import SwiftUI
import UIKit

/// iPad player gestures, drawn under the controls:
/// · tap = show / hide controls
/// · double tap right / left half = forward / back by the seek step; more taps keep adding (movies and episodes)
/// · drag up / down on the right third = volume, left third = brightness (restored when the player closes)
/// · drag up / down in the middle third = change channel (live)
struct PlayerTouchLayer: View {
    @ObservedObject var pc: PlayerController
    let isLive: Bool
    let seekStep: Int
    let onSingleTap: () -> Void
    let onZap: (Int) -> Void

    private enum Zone { case brightness, volume, middle }
    private struct Ripple: Identifiable { let id = UUID(); let point: CGPoint }

    @State private var pending: DispatchWorkItem?
    @State private var pendingSide = 0
    @State private var seeking = false
    @State private var seekSide = 1
    @State private var seekTotal = 0
    @State private var seekEnd: DispatchWorkItem?
    @State private var ripples: [Ripple] = []

    @State private var zone: Zone?
    @State private var panStart: Double = 0
    @State private var savedBrightness: CGFloat?
    @State private var level: Double?
    @State private var levelIsVolume = true
    @State private var levelHide: DispatchWorkItem?

    var body: some View {
        GeometryReader { g in
            ZStack {
                GestureSurface(onTap: tap, onPan: pan)
                if seeking {
                    seekFeedback(g.size).allowsHitTesting(false).transition(.opacity)
                }
                ForEach(ripples) { r in
                    RippleView().position(r.point).allowsHitTesting(false)
                }
                if let lv = level {
                    // Bar height follows the screen (a landscape iPhone is ~375 pt tall); clear of the notch.
                    LevelBar(value: lv, isVolume: levelIsVolume, percent: levelIsVolume ? pc.volume : Int((lv * 100).rounded()),
                             barHeight: min(180, g.size.height * 0.35))
                        .padding(.leading, 48 + g.safeAreaInsets.leading)
                        .padding(.trailing, 48 + g.safeAreaInsets.trailing)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: levelIsVolume ? .trailing : .leading)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)   // right half = forward, as on the timeline
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: seeking)
        .animation(.easeOut(duration: 0.2), value: level == nil)
        .onDisappear {
            pending?.cancel(); seekEnd?.cancel(); levelHide?.cancel()
            if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
        }
    }

    // MARK: Taps
    private func tap(_ p: CGPoint, _ size: CGSize) {
        guard !isLive, size.width > 0 else { onSingleTap(); return }
        let side = p.x < size.width / 2 ? -1 : 1
        if seeking && seekSide == side { addSeek(side, at: p); return }      // keeps adding: 10, 20, 30 …
        if pending != nil && pendingSide == side {                            // second tap: start seeking
            pending?.cancel(); pending = nil
            addSeek(side, at: p)
            return
        }
        if let old = pending { old.cancel(); pending = nil; onSingleTap() }
        if seeking { seekEnd?.cancel(); seeking = false }
        pendingSide = side
        let w = DispatchWorkItem { pending = nil; onSingleTap() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: w)
    }

    private func addSeek(_ side: Int, at p: CGPoint) {
        if !seeking || seekSide != side { seekTotal = 0 }
        seekSide = side
        seekTotal += seekStep
        seeking = true
        pc.seek(by: Double(side * seekStep))
        let r = Ripple(point: p)
        ripples.append(r)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ripples.removeAll { $0.id == r.id } }
        seekEnd?.cancel()
        let w = DispatchWorkItem { seeking = false }
        seekEnd = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
    }

    private func seekFeedback(_ size: CGSize) -> some View {
        let half = size.width / 2
        let forward = seekSide > 0
        return ZStack {
            Ellipse()
                .fill(Color.white.opacity(0.14))
                .frame(width: half * 1.4, height: size.height * 1.5)
                .offset(x: forward ? half * 0.3 : -half * 0.3)
            VStack(spacing: 8) {
                Image(systemName: forward ? "forward.fill" : "backward.fill")
                    .font(.system(size: 34, weight: .semibold))
                Text(verbatim: "\(forward ? "+" : "−")\(seekTotal) ث")
                    .font(.system(size: 24, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .shadow(radius: 6)
        }
        .frame(width: half, height: size.height)
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: forward ? .trailing : .leading)
    }

    // MARK: Vertical drags
    private func pan(_ state: UIGestureRecognizer.State, _ start: CGPoint, _ t: CGPoint, _ size: CGSize) {
        switch state {
        case .began:
            let x = start.x
            zone = x < size.width / 3 ? .brightness : (x > size.width * 2 / 3 ? .volume : .middle)
            if zone == .brightness {
                if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
                panStart = Double(UIScreen.main.brightness)
            } else if zone == .volume {
                panStart = Double(pc.volume)
            }
        case .changed:
            let travel = Double(-t.y / max(1, size.height * 0.7))   // 70 % of the screen = full range
            if zone == .brightness {
                let v = max(0, min(1, panStart + travel))
                UIScreen.main.brightness = CGFloat(v)
                showLevel(v, volume: false)
            } else if zone == .volume {
                let v = max(0, min(200, Int((panStart + travel * 200).rounded())))
                if v != pc.volume { pc.changeVolume(by: v - pc.volume) }
                showLevel(Double(v) / 200, volume: true)
            }
        case .ended:
            if zone == .middle, isLive, abs(t.y) > 40, abs(t.y) > abs(t.x) { onZap(t.y < 0 ? 1 : -1) }
            zone = nil
            hideLevelSoon()
        case .cancelled, .failed:
            zone = nil
            hideLevelSoon()
        default: break
        }
    }

    private func showLevel(_ v: Double, volume: Bool) {
        levelHide?.cancel()
        levelIsVolume = volume
        level = v
    }

    private func hideLevelSoon() {
        guard level != nil else { return }
        let w = DispatchWorkItem { level = nil }
        levelHide?.cancel(); levelHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
}

/// Expanding circle where the finger tapped.
private struct RippleView: View {
    @State private var grown = false
    var body: some View {
        Circle()
            .fill(Color.white.opacity(grown ? 0 : 0.35))
            .frame(width: 180, height: 180)
            .scaleEffect(grown ? 1.2 : 0.2)
            .onAppear { withAnimation(.easeOut(duration: 0.5)) { grown = true } }
    }
}

/// Volume / brightness level shown at the screen edge while dragging.
private struct LevelBar: View {
    let value: Double        // 0 … 1
    let isVolume: Bool
    let percent: Int
    var barHeight: CGFloat = 180

    private var icon: String {
        if !isVolume { return "sun.max.fill" }
        return percent == 0 ? "speaker.slash.fill" : (percent < 70 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold))
            GeometryReader { g in
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.white.opacity(0.25))
                    Capsule().fill(Theme.accent).frame(height: g.size.height * max(0, min(1, value)))
                }
            }
            .frame(width: 8, height: barHeight)
            Text(verbatim: "\(percent)%").font(.system(size: 16, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.vertical, 18).padding(.horizontal, 14)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// UIKit recognizers: one-finger taps (each reported at once, the layer times doubles itself)
/// and a pan that only starts when the drag is more vertical than horizontal.
private struct GestureSurface: UIViewRepresentable {
    var onTap: (CGPoint, CGSize) -> Void
    var onPan: (UIGestureRecognizer.State, CGPoint, CGPoint, CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        v.addGestureRecognizer(tap)
        v.addGestureRecognizer(pan)
        context.coordinator.parent = self
        return v
    }

    func updateUIView(_ v: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: GestureSurface?
        private var start = CGPoint.zero

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            parent?.onTap(g.location(in: v), v.bounds.size)
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let t = g.translation(in: v)
            if g.state == .began {
                let p = g.location(in: v)
                start = CGPoint(x: p.x - t.x, y: p.y - t.y)
            }
            parent?.onPan(g.state, start, t, v.bounds.size)
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, let v = p.view else { return true }
            let vel = p.velocity(in: v)
            return abs(vel.y) > abs(vel.x)
        }
    }
}
#endif
