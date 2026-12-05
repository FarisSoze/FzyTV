import SwiftUI
import UIKit
import AVFoundation

/// One codebase for Apple TV, iPad and iPhone.
/// The layout is designed at TV size (1920 pt wide); on iPad and iPhone everything is scaled by `UI.k`.
enum UI {
    #if os(tvOS)
    static let k: CGFloat = 1
    static let f: CGFloat = 1
    static let isTV = true
    static let phone = false
    /// Smallest text drawn anywhere (read from the sofa).
    static let minText: CGFloat = 20
    #else
    /// Short side of the screen in points (the same in any orientation).
    private static let shortSide: CGFloat = {
        let s = UIScreen.main.bounds.size
        return min(s.width, s.height)
    }()
    /// Phone-sized screen (short side under 500 pt: every iPhone, no iPad). The app runs landscape there.
    /// Decided from the screen size, not the device model.
    static let phone = shortSide < 500
    /// iPad: 0.64. iPhone: short side / 1000 (0.375 on a 375 pt SE, 0.44 on a 440 pt Pro Max),
    /// which leaves a canvas of about 1780–1900 TV points across the safe area: the width range iPads already show.
    static let k: CGFloat = phone ? shortSide / 1000 : 0.64
    /// Text scale. Phone text is a little larger than the layout scale so it stays readable.
    static let f: CGFloat = phone ? k * 1.2 : k
    static let isTV = false
    /// Smallest text drawn anywhere: Apple's 11 pt floor for iPhone and iPad.
    static let minText: CGFloat = 11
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

    /// iPhone: puts content that is too big for the phone in a scroll view. Unchanged on iPad and Apple TV.
    @ViewBuilder func phoneScroll(_ axes: Axis.Set = .horizontal) -> some View {
        #if os(iOS)
        if UI.phone {
            ScrollView(axes, showsIndicators: false) { self }
        } else {
            self
        }
        #else
        self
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

// MARK: - Liquid glass

extension View {
    /// Apple's Liquid Glass on tvOS / iPadOS 26; frosted glass with a light edge before that.
    @ViewBuilder func glass(_ radius: CGFloat, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if compiler(>=6.2)
        if #available(tvOS 26.0, iOS 26.0, *) {
            if let t = tint { self.glassEffect(.regular.tint(t.opacity(0.35)), in: shape) }
            else { self.glassEffect(.regular, in: shape) }
        } else {
            self.modifier(FrostedGlass(shape: shape, tint: tint))
        }
        #else
        self.modifier(FrostedGlass(shape: shape, tint: tint))
        #endif
    }
}

struct FrostedGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    func body(content: Content) -> some View {
        content
            .background((tint ?? .white).opacity(tint == nil ? 0.04 : 0.16), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
    }
}

/// Glass card button: grows and brightens when focused (tvOS) or pressed (iPad).
struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 30
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(configuration: configuration, radius: radius, tint: tint)
    }
}

private struct GlassButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    let tint: Color?
    @Environment(\.isFocused) private var focused

    var body: some View {
        configuration.label
            .glass((radius * UI.k), tint: tint)
            .overlay(RoundedRectangle(cornerRadius: (radius * UI.k), style: .continuous)
                .stroke(Theme.accent.opacity(focused ? 0.9 : 0), lineWidth: 3))
            .scaleEffect(configuration.isPressed ? 0.97 : (focused ? 1.06 : 1))
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 30, y: 16)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: focused)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
