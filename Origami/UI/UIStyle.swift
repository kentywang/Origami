// SPDX-License-Identifier: GPL-3.0-or-later
//
// Shared visual vocabulary: named animations, the key cap, small helpers.

import AppKit
import SwiftUI

/// The four named animations from the design spec.
enum OrigamiMotion {
    static let snappy = Animation.spring(response: 0.30, dampingFraction: 0.86)
    static let settle = Animation.spring(response: 0.45, dampingFraction: 0.78)
    static let follow = Animation.interactiveSpring(response: 0.15, dampingFraction: 0.90)
    static let fade = Animation.easeOut(duration: 0.18)
    /// What every animation collapses to when Reduce Motion is on.
    static let reduced = Animation.easeOut(duration: 0.15)

    /// System-wide Reduce Motion, for code that runs outside a SwiftUI view.
    static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func pick(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

enum OrigamiLinks {
    static let repository = URL(string: "https://github.com/kentywang/Origami")!
    static let releases = URL(string: "https://github.com/kentywang/Origami/releases")!
    static let guide = URL(string: "https://github.com/kentywang/Origami/blob/HEAD/docs/GUIDE.md")!
    static let licence = URL(string: "https://github.com/kentywang/Origami/blob/HEAD/LICENSE")!
}

enum AppInfo {
    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.0"
    }

    static var build: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    }

    static var copyright: String {
        (Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String) ?? ""
    }
}

enum Announcer {
    /// Speaks a short status change through VoiceOver, if it is running.
    static func say(_ text: String) {
        let info: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ]
        NSAccessibility.post(element: NSApplication.shared,
                             notification: .announcementRequested,
                             userInfo: info)
    }
}

extension ModifierCombo {
    /// Single keys in the order Apple writes them.
    static let capOrder: [ModifierCombo] = [.function, .control, .option, .shift, .command]

    init(eventFlags: NSEvent.ModifierFlags) {
        var raw = 0
        if eventFlags.contains(.function) { raw |= ModifierCombo.function.rawValue }
        if eventFlags.contains(.control) { raw |= ModifierCombo.control.rawValue }
        if eventFlags.contains(.option) { raw |= ModifierCombo.option.rawValue }
        if eventFlags.contains(.shift) { raw |= ModifierCombo.shift.rawValue }
        if eventFlags.contains(.command) { raw |= ModifierCombo.command.rawValue }
        self.init(rawValue: raw)
    }

    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.function) { flags.insert(.function) }
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }

    /// The single keys contained in this combo, in display order.
    var keys: [ModifierCombo] {
        ModifierCombo.capOrder.filter { contains($0) }
    }
}

/// 1 pt hairline colour that strengthens under Increase Contrast.
func origamiSeparator(_ contrast: ColorSchemeContrast) -> Color {
    contrast == .increased ? Color.primary.opacity(0.5) : Color(nsColor: .separatorColor)
}

/// A keyboard key, 36 pt square. Display-only; `KeyCapToggleStyle` turns it
/// into a control.
struct KeyCap: View {
    let glyph: String
    let isOn: Bool
    var flashRed: Bool = false

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(glyph)
            .font(.system(size: glyph.count > 1 ? 12 : 15, weight: .medium, design: .rounded))
            .foregroundColor(isOn ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
            .frame(width: 36, height: 36)
            .background(shape.fill(isOn ? Color.accentColor : Color(nsColor: .controlBackgroundColor)))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 1)
            }
            .clipShape(shape)
            .overlay(
                // Selection is never carried by colour alone.
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(isOn ? Color.white.opacity(0.45) : Color.clear, lineWidth: 2)
                    .padding(3)
            )
            .overlay(
                shape.strokeBorder(flashRed ? Color.red : origamiSeparator(contrast),
                                   lineWidth: flashRed ? 2 : 1)
            )
    }
}

/// Makes a `Toggle` look like a key cap. The toggle's label must be a
/// `Text` holding the glyph. Space toggles it and it keeps the system focus
/// ring because it is an ordinary button underneath.
struct KeyCapToggleStyle: ToggleStyle {
    let glyph: String
    var flashRed: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        Button(action: { configuration.isOn.toggle() }) {
            KeyCap(glyph: glyph, isOn: configuration.isOn, flashRed: flashRed)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? Text("on") : Text("off"))
    }
}

/// The filled button at the end of each onboarding step.
///
/// It is drawn here instead of using the system's prominent style because
/// that style's focus ring did not follow the button when its title, and so
/// its width, changed between steps: the ring kept an earlier, wider frame.
/// Here the minimum width and padding are part of the label, and the shape,
/// the click area and the focus ring are all the same rounded rectangle, so
/// they cannot disagree.
///
/// Pass `isFocused` from a `@FocusState` on the button and add
/// `origamiSystemFocusEffectDisabled()` to it. From macOS 14 the ring is
/// drawn here; before that the system's ring cannot be turned off, so it is
/// left alone and given the same shape.
struct OrigamiPrimaryButtonStyle: ButtonStyle {
    static let height: CGFloat = 30

    var isFocused = false

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, isPressed: configuration.isPressed, isFocused: isFocused)
    }

    private struct Face<Content: View>: View {
        let label: Content
        let isPressed: Bool
        let isFocused: Bool

        @Environment(\.isEnabled) private var isEnabled

        private var drawsOwnRing: Bool {
            if #available(macOS 14.0, *) { return isFocused && isEnabled }
            return false
        }

        /// macOS 26 draws its push buttons as capsules; earlier releases
        /// use a rounded rectangle. The button follows the system it is on.
        private var cornerRadius: CGFloat {
            if #available(macOS 26.0, *) { return OrigamiPrimaryButtonStyle.height / 2 }
            return 7
        }

        var body: some View {
            let radius = cornerRadius
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            label
                .font(.body.weight(.medium))
                .lineLimit(1)
                .foregroundColor(Color(nsColor: .alternateSelectedControlTextColor))
                .padding(.horizontal, 16)
                .frame(minWidth: 116)
                .frame(height: OrigamiPrimaryButtonStyle.height)
                .background(shape.fill(Color.accentColor))
                .overlay(shape.fill(Color.black.opacity(isPressed ? 0.16 : 0)))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .overlay(
                    RoundedRectangle(cornerRadius: radius + 2.5, style: .continuous)
                        .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                        .padding(-2.5)
                        .opacity(drawsOwnRing ? 1 : 0)
                        .allowsHitTesting(false)
                )
        }
    }
}

extension View {
    /// Turns off the system's focus ring where that is possible (macOS 14
    /// and later), for a control that draws its own.
    @ViewBuilder
    func origamiSystemFocusEffectDisabled() -> some View {
        if #available(macOS 14.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }
}

/// Horizontal refusal shake: two quick oscillations that end at rest.
struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = -5 * sin(animatableData * CGFloat.pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// A window that closes on ⌘W (the app has no main menu to provide it) and,
/// optionally, on Esc.
final class OrigamiWindow: NSWindow {
    var closesOnEscape = true

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return false
    }

    override func cancelOperation(_ sender: Any?) {
        if closesOnEscape {
            performClose(sender)
        }
    }
}

// MARK: - Fallbacks for macOS 12

extension View {
    /// The grouped settings form of macOS 13 and later. macOS 12 has no
    /// grouped style, so the plain form is given margins and made to scroll
    /// inside the fixed-size settings pane.
    @ViewBuilder
    func origamiGroupedForm() -> some View {
        if #available(macOS 13.0, *) {
            formStyle(.grouped)
        } else {
            ScrollView {
                self
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A solid background for a popover's content. macOS 26 draws popovers
    /// as clear glass, and over a settings pane the text underneath shows
    /// through the guide's own text. Earlier releases already draw an
    /// opaque enough material and are left alone.
    @ViewBuilder
    func origamiPopoverBackground() -> some View {
        if #available(macOS 26.0, *) {
            background(Color(nsColor: .windowBackgroundColor))
                .presentationBackground(Color(nsColor: .windowBackgroundColor))
        } else {
            self
        }
    }

    /// Cross-fades text when it changes. Before macOS 13 the text simply
    /// changes.
    @ViewBuilder
    func origamiOpacityContentTransition() -> some View {
        if #available(macOS 13.0, *) {
            contentTransition(.opacity)
        } else {
            self
        }
    }
}
