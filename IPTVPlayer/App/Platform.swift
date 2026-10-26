import SwiftUI
import AVFoundation

/// One codebase for Apple TV and iPad.
/// The layout is designed at TV size (1920 pt wide); on iPad everything is scaled by `UI.k`.
enum UI {
    #if os(tvOS)
    static let k: CGFloat = 1
    static let isTV = true
    #else
    static let k: CGFloat = 0.64
    static let isTV = false
    #endif
}

extension Int {
    /// Size in TV points, scaled for the current device.
    var k: CGFloat { CGFloat(self) * UI.k }
}

extension Double {
    var k: CGFloat { CGFloat(self) * UI.k }
}

extension View {
    /// tvOS: the lift-on-focus card. iPad: a gentle press effect.
    @ViewBuilder func cardButton() -> some View {
        #if os(tvOS)
        self.buttonStyle(.card)
        #else
        self.buttonStyle(PressScaleStyle())
        #endif
    }

    /// List rows: keep normal text color on iPad (iPad tints list buttons with the accent color).
    @ViewBuilder func listButton() -> some View {
        #if os(tvOS)
        self
        #else
        self.buttonStyle(.plain)
        #endif
    }

    /// Groups focus on tvOS (no effect on iPad).
    @ViewBuilder func tvFocusSection() -> some View {
        #if os(tvOS)
        self.focusSection()
        #else
        self
        #endif
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Route-sharing policy that lets the app's sound go to AirPlay 2 speakers.
/// tvOS only has the audio flavour; iPadOS has a video one.
enum AudioPolicy {
    #if os(tvOS)
    static let longForm: AVAudioSession.RouteSharingPolicy = .longFormAudio
    #else
    static let longForm: AVAudioSession.RouteSharingPolicy = .longFormVideo
    #endif
}
