// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: AppSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var dotNamespace
    @FocusState private var primaryIsFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                stage
                    .id(model.step)
                    .transition(stepTransition(delay: 0))
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 180, idealHeight: 220, maxHeight: 220)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            ZStack {
                textBlock
                    .id(model.step)
                    .transition(stepTransition(delay: 0.04))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)

            Spacer(minLength: 4)

            footer
                .frame(height: 52)
        }
        .padding(.horizontal, 32)
        .padding(.top, 32)
        .padding(.bottom, 8)
        .frame(width: 520, height: 420)
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.regularMaterial)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: Stage

    @ViewBuilder
    private var stage: some View {
        switch model.step {
        case .practice:
            ZStack(alignment: .bottom) {
                PracticeStage(model: model.practice, state: model.env.state, modifiers: settings.modifiers)
                    .padding(.bottom, 44)
                KeyComboPicker(model: model.practice, settings: settings)
                    .padding(.bottom, 6)
            }
        case .permission:
            if showsManualSteps {
                ManualPermissionSteps()
            } else {
                VStack(spacing: 14) {
                    PermissionFacsimile(granted: model.granted,
                                        action: { model.openAccessibilityList() })
                    if !model.granted {
                        StaleEntryHelp(permissions: model.env.permissions,
                                       reset: { model.resetAndAskAgain() },
                                       restart: { model.restart() })
                    }
                }
                .padding(.horizontal, 24)
            }
        case .ready:
            MenuBarFacsimile(modifiers: settings.modifiers, hasAccess: !model.skippedPermission)
        }
    }

    /// The numbered instructions replace the picture of the switch until
    /// access is granted, on a macOS that no longer adds Origami to the list
    /// itself.
    private var showsManualSteps: Bool {
        model.usesManualSteps && !model.granted
    }

    // MARK: Text

    private var keys: String {
        settings.modifiers.symbols
    }

    private var title: String {
        switch model.step {
        case .practice:
            return String(localized: "Hold \(keys) and touch the trackpad")
        case .permission:
            if model.granted { return String(localized: "Access granted") }
            return model.usesManualSteps
                ? String(localized: "Add Origami in System Settings")
                : String(localized: "Let Origami move your windows")
        case .ready:
            return String(localized: "Origami is in your menu bar")
        }
    }

    private var bodyText: String {
        switch model.step {
        case .practice:
            return String(localized: "One finger moves the sheet. Two fingers, pinched or spread, resize it. It works the same way on any window.")
        case .permission:
            if showsManualSteps {
                return String(localized: "This version of macOS no longer offers to add Origami for you. This window continues on its own once access is on.")
            }
            return String(localized: "macOS asks for Accessibility access before any app can move or resize other apps' windows. Origami uses it only for that.")
        case .ready:
            if model.skippedPermission {
                return String(localized: "Origami will ask for access again the first time you hold \(keys). Until then it stays out of the way.")
            }
            return String(localized: "Hold \(keys) over any window and drag or pinch. Pause it or change the keys from the menu bar icon.")
        }
    }

    private var textBlock: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text(bodyText)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 400)

            extras
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var extras: some View {
        switch model.step {
        case .practice:
            if model.hasTrackpad {
                PracticeChecklist(model: model.practice)
            } else {
                Text("No trackpad is connected. You can drag the sheet with the mouse, but Origami needs a trackpad to work.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .permission:
            if showsManualSteps {
                Button(action: { model.revealInFinder() }) {
                    Text("Reveal Origami in Finder")
                }
                .controlSize(.small)
                .help(Text("Shows the Origami app so you can drag it into the list in System Settings."))
            } else if !model.granted {
                // The switch itself cannot live in Origami: macOS keeps it
                // in its own settings. Say so, instead of leaving the user
                // to look for it here.
                Text(SystemSettingsName.onlyThere)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
            }
        case .ready:
            if model.isFirstRun {
                Toggle(isOn: $model.openAtLogin) {
                    Text("Open Origami at login")
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    // MARK: Footer

    private var primaryTitle: String {
        switch model.step {
        case .practice:
            return model.isLastStep ? String(localized: "Done") : String(localized: "Continue")
        case .permission:
            if model.granted { return String(localized: "Access granted") }
            // The manual steps keep the button, so System Settings can be
            // opened again; the spinner beside it shows Origami is waiting.
            return model.isWaiting && !model.usesManualSteps
                ? String(localized: "Waiting for access…")
                : SystemSettingsName.open
        case .ready:
            return String(localized: "Done")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.steps.count > 1 {
                progressDots
            }
            Spacer(minLength: 8)

            if model.step == .permission, model.isWaiting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }

            if model.step == .permission, !model.granted {
                Button(action: { model.notNow() }) {
                    Text("Not now")
                }
                .buttonStyle(.link)
                .keyboardShortcut(.cancelAction)
            } else if model.step == .ready {
                Button(action: { model.openSettings() }) {
                    Text("Open Settings")
                }
                .buttonStyle(.link)
            }

            Button(action: { model.primaryAction() }) {
                // The minimum width and padding are in the button style, so
                // the focus ring and the drawn shape share one frame.
                Text(primaryTitle)
                    .origamiOpacityContentTransition()
            }
            .buttonStyle(OrigamiPrimaryButtonStyle(isFocused: primaryIsFocused))
            .focused($primaryIsFocused)
            .origamiSystemFocusEffectDisabled()
            .keyboardShortcut(.defaultAction)
            .disabled(model.step == .permission
                      && (model.granted || (model.isWaiting && !model.usesManualSteps)))
            .animation(OrigamiMotion.fade, value: primaryTitle)
        }
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.steps.indices), id: \.self) { position in
                if position == model.index {
                    if reduceMotion {
                        Capsule()
                            .fill(Color.primary)
                            .frame(width: 18, height: 6)
                    } else {
                        Capsule()
                            .fill(Color.primary)
                            .frame(width: 18, height: 6)
                            .matchedGeometryEffect(id: "dot", in: dotNamespace)
                    }
                } else {
                    Circle()
                        .fill(Color.primary.opacity(0.2))
                        .frame(width: 6, height: 6)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(model.index + 1) of \(model.steps.count)"))
    }

    // MARK: Motion

    private func stepTransition(delay: Double) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(OrigamiMotion.reduced)
        }
        let insertion = AnyTransition.opacity.combined(with: AnyTransition.offset(x: 24, y: 0))
        let removal = AnyTransition.opacity.combined(with: AnyTransition.offset(x: -24, y: 0))
        return AnyTransition.asymmetric(insertion: insertion, removal: removal)
            .animation(OrigamiMotion.snappy.delay(delay))
    }
}

// MARK: - Step 1 pieces

/// "Move" and "Resize", ticked the first time each is done. Never a gate.
struct PracticeChecklist: View {
    @ObservedObject var model: PracticeModel

    var body: some View {
        HStack(spacing: 24) {
            item(String(localized: "Move"), done: model.didMove)
            item(String(localized: "Resize"), done: model.didResize)
        }
    }

    private func item(_ title: String, done: Bool) -> some View {
        HStack(spacing: 6) {
            ZStack {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .transition(AnyTransition.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Image(systemName: "circle")
                        .foregroundColor(.secondary)
                }
            }
            Text(title)
                .foregroundColor(done ? Color.primary : Color.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(done ? Text("Done") : Text("Not done yet"))
    }
}

// MARK: - Step 2 pieces

/// A quiet copy of the one System Settings row the user has to switch on.
///
/// The switch cannot be made to work from here, because macOS only lets the
/// user turn it on in its own settings. So the whole row is a button that
/// goes there, the same as the primary button, instead of a picture that
/// looks clickable and is not.
struct PermissionFacsimile: View {
    let granted: Bool
    var action: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false
    @State private var cursorPushed = false

    var body: some View {
        Button(action: action) {
            row
        }
        .buttonStyle(FacsimileRowStyle(isHovering: isHovering && !granted, reduceMotion: reduceMotion))
        .disabled(granted)
        .onHover { inside in
            isHovering = inside
            setPointer(inside && !granted)
        }
        .onDisappear { setPointer(false) }
        .help(granted ? Text(verbatim: "") : Text(SystemSettingsName.openToAllow))
        .accessibilityLabel(granted
                            ? Text("Origami is switched on in Accessibility settings")
                            : Text(SystemSettingsName.openToAllow))
    }

    /// The pointing hand says "this goes somewhere" before the click does.
    private func setPointer(_ pointing: Bool) {
        guard pointing != cursorPushed else { return }
        cursorPushed = pointing
        if pointing {
            NSCursor.pointingHand.push()
        } else {
            NSCursor.pop()
        }
    }

    private var row: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
            Text(verbatim: "Origami")
                .font(.body)
                .foregroundColor(.primary)
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.green)
                    .transition(reduceMotion
                                ? AnyTransition.opacity
                                : AnyTransition.scale(scale: 0.5).combined(with: .opacity))
            }
            drawnSwitch
        }
        .padding(.horizontal, 16)
        .frame(width: 320, height: 56)
        .background(shape.fill(Color(nsColor: .textBackgroundColor)))
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
        .animation(reduceMotion
                   ? OrigamiMotion.reduced
                   : Animation.spring(response: 0.35, dampingFraction: 0.6),
                   value: granted)
    }

    private var drawnSwitch: some View {
        Capsule()
            .fill(granted ? Color.green : Color.primary.opacity(0.2))
            .frame(width: 38, height: 22)
            .overlay(
                Circle()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.15), radius: 1, x: 0, y: 1)
                    .frame(width: 18, height: 18)
                    .offset(x: granted ? 8 : -8)
            )
    }
}

/// Press and pointer feedback for the pictured row.
private struct FacsimileRowStyle: ButtonStyle {
    let isHovering: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .overlay(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.07 : 0)))
            .overlay(shape.strokeBorder(Color.accentColor.opacity(isHovering ? 0.7 : 0), lineWidth: 1.5))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .animation(OrigamiMotion.pick(OrigamiMotion.fade, reduceMotion: reduceMotion),
                       value: configuration.isPressed)
            .animation(OrigamiMotion.pick(OrigamiMotion.fade, reduceMotion: reduceMotion),
                       value: isHovering)
    }
}

/// Offered when the user has been waiting for access for a while (see
/// `PermissionTroubleshooting`): what is probably wrong, in one sentence,
/// and two ways out. Draws nothing until then. Shared by onboarding and
/// Settings.
struct StaleEntryHelp: View {
    @ObservedObject var permissions: PermissionManager
    var centered = true
    let reset: () -> Void
    let restart: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 8) {
            if permissions.showsStaleEntryHelp, !permissions.isTrusted {
                Text("An older Origami may still be in the list. This one is added as a new row.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(centered ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if permissions.resetFailed {
                    Text("Couldn't reset the entry. Remove Origami from the list with the minus button, then try again.")
                        .font(.footnote)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(centered ? .center : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button(action: reset) {
                        Text("Reset and Ask Again")
                    }
                    .help(Text("Forgets Origami's entry in the list, and the one left behind by the original Origami, so macOS asks again and adds this copy."))
                    Button(action: restart) {
                        Text("Restart Origami")
                    }
                    .help(Text("Quits Origami and opens it again, for when macOS applies the change only to a newly opened app."))
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: centered ? 380 : .infinity, alignment: centered ? .center : .leading)
        .animation(OrigamiMotion.pick(OrigamiMotion.fade, reduceMotion: reduceMotion),
                   value: permissions.showsStaleEntryHelp)
    }
}

/// The steps for adding Origami by hand, for a macOS that no longer adds it
/// to the list when asked (27.3 and later; see `PermissionFlow`).
///
/// UNVERIFIED: the names used here ("System & App Protection Override",
/// "Override System Protections") are the ones reported from the 27.3 betas
/// and may differ in the release.
struct ManualPermissionSteps: View {
    private var steps: [String] {
        [
            String(localized: "In System Settings, open Privacy & Security, then System & App Protection Override."),
            String(localized: "Click the add button (+) and choose Origami. If it is not listed, drag it in from Finder."),
            String(localized: "Choose Override System Protections, then confirm each warning."),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { item in
                let position = item.offset
                let text = item.element
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(position + 1)")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 16, alignment: .trailing)
                        .accessibilityHidden(true)
                    Text(text)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Step \(position + 1) of \(steps.count): \(text)"))
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
        .padding(.horizontal, 16)
    }
}

// MARK: - Step 3 pieces

/// What to do next, drawn: the right-hand end of a menu bar with Origami's
/// glyph picked out and its menu open beneath it (there is no Dock icon, so
/// this is where the app went), and beside it the two gestures.
///
/// A decoration only. It is hidden from VoiceOver, and the title and text
/// under it say the same thing in words.
struct MenuBarFacsimile: View {
    let modifiers: ModifierCombo
    /// Accessibility access is on, so the menu's first line is the status
    /// and not the request for access.
    var hasAccess = true

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Spacer()
                Image("StatusBarItemImage")
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                    .foregroundColor(Color(nsColor: .alternateSelectedControlTextColor))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor))
                Image(systemName: "wifi")
                Image(systemName: "magnifyingglass")
                Text(verbatim: "9:41")
                    .font(.callout.monospacedDigit())
            }
            .font(.system(size: 13))
            .foregroundColor(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.7))

            Rectangle()
                .fill(origamiSeparator(contrast))
                .frame(height: 1)

            HStack(alignment: .top, spacing: 16) {
                GestureRecap()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                menu
            }
            .padding(.leading, 20)
            .padding(.trailing, 10)
            .padding(.top, 5)
            .padding(.bottom, 8)
        }
        .accessibilityHidden(true)
    }

    private enum MenuRow {
        case status(String)
        case item(String)
        case submenu(String)
        case separator
    }

    /// The real items of the status menu, in the order it shows them.
    private var menuRows: [MenuRow] {
        var rows: [MenuRow] = []
        if hasAccess {
            rows.append(.status(String(localized: "Origami is on — hold \(modifiers.symbols)")))
            rows.append(.item(String(localized: "Pause Origami")))
            rows.append(.submenu(String(localized: "Resize Window To")))
        } else {
            rows.append(.status(String(localized: "Accessibility access needed")))
            rows.append(.item(SystemSettingsName.turnOn))
            rows.append(.item(String(localized: "Pause Origami")))
        }
        rows.append(.separator)
        rows.append(.item(String(localized: "How It Works")))
        rows.append(.item(String(localized: "Settings…")))
        rows.append(.separator)
        rows.append(.item(String(localized: "Quit Origami")))
        return rows
    }

    private var menu: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(menuRows.enumerated()), id: \.offset) { item in
                menuRow(item.element)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(width: 214, alignment: .leading)
        .background(shape.fill(Color(nsColor: .textBackgroundColor)))
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 2)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func menuRow(_ row: MenuRow) -> some View {
        switch row {
        case .status(let title):
            menuText(title, color: .secondary)
        case .item(let title):
            menuText(title, color: .primary)
        case .submenu(let title):
            HStack(spacing: 4) {
                menuText(title, color: .primary)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
        case .separator:
            Rectangle()
                .fill(origamiSeparator(contrast))
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func menuText(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 12))
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 19)
    }
}

/// "One finger — move" and "Two fingers — resize", each with a small
/// trackpad showing the fingers as the practice sheet's touch dots.
private struct GestureRecap: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row(fingers: 1, text: String(localized: "One finger — move"))
            row(fingers: 2, text: String(localized: "Two fingers — resize"))
        }
    }

    private func row(fingers: Int, text: String) -> some View {
        HStack(spacing: 10) {
            TrackpadGlyph(fingers: fingers)
            Text(text)
                .font(.callout)
                .foregroundColor(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A trackpad outline with one or two finger contacts on it.
struct TrackpadGlyph: View {
    let fingers: Int
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 7) {
            ForEach(0..<max(1, fingers), id: \.self) { _ in
                Circle()
                    .fill(Color.accentColor.opacity(0.55))
                    .frame(width: 9, height: 9)
            }
        }
        .frame(width: 44, height: 30)
        .background(shape.fill(Color(nsColor: .textBackgroundColor)))
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
        // Fingers keep their left-to-right order in every language.
        .environment(\.layoutDirection, .leftToRight)
    }
}
