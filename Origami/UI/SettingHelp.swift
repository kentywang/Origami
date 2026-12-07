// SPDX-License-Identifier: GPL-3.0-or-later
//
// The small "how does this work" guide behind the info button beside a
// setting: a drawing, two or three numbered steps and one remark. Each
// setting supplies only its content; the button and the popover are shared.

import AppKit
import SwiftUI

/// What one setting's guide says.
struct SettingHelp: Equatable {
    /// The settings that have a guide.
    enum Topic: String, CaseIterable {
        case keys, speed, snapToEdges, singleAxis, swipes, mouse, ignoredApps
        case indicator, bringToFront, haptics, exactSize, updates, diagnostics, sizeShortcut
    }

    /// What the drawing shows: how the gesture is made, and what it does.
    enum Picture: Equatable {
        case keyCaps
        case trackpad(fingers: Int, effect: String)
        case mouse(effect: String)
        case symbol(String)
    }

    let topic: Topic
    /// The setting's name, as shown beside its control.
    let title: String
    let picture: Picture
    /// Numbered in the popover, in this order.
    let steps: [String]
    /// When it is useful, or what to watch for.
    let note: String

    /// The guide for a setting. `keys` is the glyphs of the user's current
    /// combination, so the steps name the keys they really have to hold.
    static func content(for topic: Topic, keys: String, hasNotch: Bool = false) -> SettingHelp {
        switch topic {
        case .keys:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Keys to hold"),
                picture: .keyCaps,
                steps: [
                    String(localized: "Click the key caps to choose the keys that start Origami. At least two are needed."),
                    String(localized: "Hold them with the pointer over a window, then touch the trackpad."),
                ],
                note: String(localized: "Choose keys you don't already hold for other shortcuts. Origami acts only while they are held."))
        case .speed:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Speed"),
                picture: .trackpad(fingers: 1, effect: "arrow.left.and.right"),
                steps: [
                    String(localized: "Drag a slider towards Fast and the window travels further for the same finger movement."),
                    String(localized: "Hold \(keys) over the test area to try the new speed."),
                ],
                note: String(localized: "Slow gives finer control. Move and Resize are set separately."))
        case .snapToEdges:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Snap to screen edges"),
                picture: .trackpad(fingers: 1, effect: "rectangle.lefthalf.filled"),
                steps: [
                    String(localized: "Hold \(keys) and move a window with one finger."),
                    String(localized: "Take the pointer to a screen edge to fill that half, or to a corner for that quarter."),
                    String(localized: "Lift your finger to drop the window there."),
                ],
                note: String(localized: "Nothing snaps unless the pointer reaches the edge, so windows can still sit near it."))
        case .singleAxis:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Resize one direction at a time"),
                picture: .trackpad(fingers: 2, effect: "arrow.left.and.right"),
                steps: [
                    String(localized: "Hold \(keys) and put two fingers on the trackpad."),
                    String(localized: "Pinch or spread mostly sideways: only the width changes."),
                    String(localized: "Pinch or spread mostly up and down: only the height changes."),
                ],
                note: String(localized: "A diagonal pinch still changes both."))
        case .swipes:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Three-finger swipes"),
                picture: .trackpad(fingers: 3, effect: "rectangle.righthalf.filled"),
                steps: [
                    String(localized: "Hold \(keys) with the pointer over a window."),
                    String(localized: "Swipe left or right with three fingers to fill that half of the screen."),
                    String(localized: "Swipe up to fill the screen, or down to put the window back."),
                ],
                note: String(localized: "Swipes count only while the keys are held, so the system's three-finger gestures keep working."))
        case .mouse:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Use with a mouse"),
                picture: .mouse(effect: "arrow.up.left.and.arrow.down.right"),
                steps: [
                    String(localized: "Hold \(keys)."),
                    String(localized: "Press the left mouse button on any window and drag: the window moves."),
                    String(localized: "Press the right button and drag: the corner nearest the pointer follows."),
                ],
                note: String(localized: "The mouse does this only while the keys are held, so ordinary clicks are unaffected."))
        case .ignoredApps:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Ignored apps"),
                picture: .symbol("nosign"),
                steps: [
                    String(localized: "Click the add button (+) and choose an app."),
                    String(localized: "Origami then does nothing while the pointer is over that app's windows."),
                    String(localized: "To undo, select the app and click the remove button (−)."),
                ],
                note: String(localized: "Useful for apps that use the same keys themselves."))
        case .indicator:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Gesture indicator"),
                picture: .trackpad(fingers: 2, effect: "textformat.123"),
                steps: [
                    String(localized: "Hold \(keys) and move or resize a window."),
                    String(localized: "A small label shows the window's size until you let go."),
                ],
                note: hasNotch
                    ? String(localized: "On a display with a notch, Automatic shows it in the notch. Floating only keeps it as a label.")
                    : String(localized: "Turn it off if you prefer nothing on screen."))
        case .bringToFront:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Bring window to front"),
                picture: .trackpad(fingers: 1, effect: "square.on.square"),
                steps: [
                    String(localized: "Hold \(keys) over a window that is behind others."),
                    String(localized: "On: the window comes to the front as the gesture starts. Off: it moves or resizes where it is."),
                ],
                note: String(localized: "Off is handy for arranging a background window without leaving the app you are in."))
        case .exactSize:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Window sizes"),
                picture: .trackpad(fingers: 2, effect: "textformat.123"),
                steps: [
                    String(localized: "Hold \(keys) and resize a window, then click the size that stays on screen for a moment."),
                    String(localized: "Type a width and a height in points, or click one of these sizes, and press Return."),
                    String(localized: "Or choose a size from Resize Window To in the Origami menu."),
                ],
                note: String(localized: "If the app does not allow that size, Origami shows the size it accepted."))
        case .sizeShortcut:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Exact size shortcut"),
                picture: .symbol("keyboard"),
                steps: [
                    String(localized: "Click the shortcut and press the keys you want, with at least one of Control, Option or Command."),
                    String(localized: "In any app, point at a window and press the shortcut. The panel opens with that window's size."),
                    String(localized: "Type a width and a height and press Return. Esc, or the shortcut again, closes the panel."),
                ],
                note: String(localized: "With no window under the pointer, the size goes to the front window of the app you are in. The clear button (✕) removes the shortcut."))
        case .updates:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Updates"),
                picture: .symbol("arrow.down.circle"),
                steps: [
                    String(localized: "On: a new version downloads in the background and is installed when you quit Origami. A banner under the menu bar icon says what changed."),
                    String(localized: "Off: the banner tells you a new version is available. Choose Install Update there when you are ready."),
                    String(localized: "Check Now looks for a new version straight away."),
                ],
                note: String(localized: "Origami looks for a new version once a day. Every update is signed, and the signature is checked before it is installed."))
        case .diagnostics:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Diagnostics"),
                picture: .symbol("doc.text.magnifyingglass"),
                steps: [
                    String(localized: "Origami keeps a short list of its own recent events, and any crash reports macOS wrote for it. They stay on this Mac."),
                    String(localized: "Copy Diagnostics puts your Origami and macOS versions, your Mac model, your settings and that list on the clipboard, ready to paste into a bug report."),
                    String(localized: "Report a Problem opens a new issue on GitHub with a short summary filled in. Nothing is sent until you submit it there."),
                ],
                note: String(localized: "Origami never records window titles, app names, what you type or where your fingers are. It keeps at most 10 reports, for 30 days."))
        case .haptics:
            return SettingHelp(
                topic: topic,
                title: String(localized: "Haptic feedback"),
                picture: .trackpad(fingers: 1, effect: "waveform"),
                steps: [
                    String(localized: "Hold \(keys) and touch the trackpad over a window."),
                    String(localized: "The trackpad gives a light tap when Origami takes hold of the window, and when the window reaches a snap position."),
                ],
                note: String(localized: "Only trackpads with Force Touch can tap. A mouse never does."))
        }
    }
}

/// The info button beside a setting. Opens the guide in a popover, which
/// closes on Esc or a click elsewhere. An ordinary button, so it is reached
/// with Tab when keyboard navigation is on and pressed with Space.
struct SettingHelpButton: View {
    let help: SettingHelp
    var modifiers: ModifierCombo = .default

    @State private var isShown = false
    @State private var escapeMonitor: Any?

    var body: some View {
        Button(action: { isShown.toggle() }) {
            Image(systemName: "info.circle")
                .foregroundColor(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("How \(help.title) works"))
        .help(Text("How \(help.title) works"))
        .popover(isPresented: $isShown, arrowEdge: .trailing) {
            SettingHelpView(help: help, modifiers: modifiers)
                .origamiPopoverBackground()
                .onExitCommand { isShown = false }
        }
        .onChange(of: isShown) { shown in watchEscape(shown) }
        .onDisappear { watchEscape(false) }
    }

    /// Esc closes the guide. `onExitCommand` only hears it when something
    /// inside the popover has keyboard focus, which, without "Keyboard
    /// navigation" switched on in System Settings, nothing has. So the key
    /// is also watched for here while the guide is open.
    private func watchEscape(_ watching: Bool) {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        guard watching else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            isShown = false
            return nil
        }
    }
}

/// The inside of the popover.
struct SettingHelpView: View {
    let help: SettingHelp
    let modifiers: ModifierCombo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(help.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            SettingHelpPicture(picture: help.picture, modifiers: modifiers)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(help.steps.enumerated()), id: \.offset) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(item.offset + 1)")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundColor(.secondary)
                            .frame(width: 14, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(item.element)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Step \(item.offset + 1) of \(help.steps.count): \(item.element)"))
                }
            }

            Text(help.note)
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Link(destination: OrigamiLinks.guide) {
                Text("User Guide")
            }
            .font(.footnote)
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// The drawing at the top of a guide, in the vocabulary of the practice
/// sheet: a trackpad with finger dots, a mouse, key caps, and what happens
/// to the window. It does not move, so there is nothing to stop under
/// Reduce Motion.
struct SettingHelpPicture: View {
    let picture: SettingHelp.Picture
    let modifiers: ModifierCombo

    var body: some View {
        HStack(spacing: 12) {
            switch picture {
            case .keyCaps:
                HStack(spacing: 6) {
                    ForEach(modifiers.keys, id: \.rawValue) { key in
                        KeyCap(glyph: key.symbols, isOn: true)
                    }
                }
            case .trackpad(let fingers, let effect):
                TrackpadGlyph(fingers: fingers)
                arrow
                WindowGlyph(symbol: effect)
            case .mouse(let effect):
                MouseGlyph()
                arrow
                WindowGlyph(symbol: effect)
            case .symbol(let name):
                WindowGlyph(symbol: name)
            }
        }
        // The cause is on the left and the effect on the right in every
        // language, like the key caps.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)
    }
}

/// A small window frame with a symbol for what happens to it.
struct WindowGlyph: View {
    let symbol: String
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.accentColor)
            .frame(width: 52, height: 36)
            .background(shape.fill(Color(nsColor: .textBackgroundColor)))
            .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
    }
}

/// A mouse seen from above, with both buttons picked out.
struct MouseGlyph: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                Rectangle().fill(Color.accentColor.opacity(0.55))
                Rectangle().fill(Color.accentColor.opacity(0.25))
            }
            .frame(height: 15)
            Rectangle()
                .fill(origamiSeparator(contrast))
                .frame(height: 1)
            Spacer(minLength: 0)
        }
        .frame(width: 28, height: 40)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(shape)
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
    }
}
