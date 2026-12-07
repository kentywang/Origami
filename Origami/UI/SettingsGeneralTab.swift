// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// A settings row label: a title with an optional one-line explanation and
/// an optional info button that opens the setting's guide.
struct SettingLabel: View {
    let title: LocalizedStringKey
    var caption: LocalizedStringKey?
    var help: SettingHelp?
    var modifiers: ModifierCombo

    init(_ title: LocalizedStringKey,
         caption: LocalizedStringKey? = nil,
         help: SettingHelp? = nil,
         modifiers: ModifierCombo = .default) {
        self.title = title
        self.caption = caption
        self.help = help
        self.modifiers = modifiers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(title)
                if let help {
                    SettingHelpButton(help: help, modifiers: modifiers)
                }
            }
            if let caption {
                Text(caption)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct GeneralSettingsTab: View {
    let env: UIEnvironment
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager

    @State private var openAtLogin: Bool
    @State private var loginError: String?
    @State private var updatesAutomatically: Bool
    /// A display with a camera housing is attached, so the indicator can
    /// live in the notch.
    @State private var hasNotch = DisplayGeometry.anyScreenHasNotch

    init(env: UIEnvironment) {
        self.env = env
        self.settings = env.settings
        self.permissions = env.permissions
        _openAtLogin = State(initialValue: env.loginItem.isEnabled)
        _updatesAutomatically = State(initialValue: env.actions.updatesAutomatically)
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { openAtLogin }, set: { setOpenAtLogin($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open at login")
                        if let loginError {
                            Text(loginError)
                                .font(.footnote)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if hasNotch {
                    // Only a Mac with a notch has a choice to make; every
                    // other Mac keeps the plain switch.
                    Picker(selection: $settings.hudStyle) {
                        Text("Automatic").tag(HUDStyle.automatic)
                        Text("Floating only").tag(HUDStyle.floating)
                        Text("Off").tag(HUDStyle.off)
                    } label: {
                        SettingLabel("Gesture indicator",
                                     caption: "Automatic uses the notch on this Mac's display and a floating label elsewhere.",
                                     help: help(.indicator),
                                     modifiers: settings.modifiers)
                    }
                } else {
                    Toggle(isOn: $settings.showHUD) {
                        SettingLabel("Show gesture indicator",
                                     caption: "A small label with the window's size while you move or resize.",
                                     help: help(.indicator),
                                     modifiers: settings.modifiers)
                    }
                }
                Toggle(isOn: $settings.bringToFront) {
                    SettingLabel("Bring window to front",
                                 caption: "Raise the window under the pointer when a gesture starts.",
                                 help: help(.bringToFront),
                                 modifiers: settings.modifiers)
                }
                Toggle(isOn: $settings.hapticFeedback) {
                    SettingLabel("Haptic feedback",
                                 caption: "A light tap on the trackpad when Origami takes hold of a window.",
                                 help: help(.haptics),
                                 modifiers: settings.modifiers)
                }
            }

            if env.actions.canCheckForUpdates {
                Section {
                    Toggle(isOn: Binding(get: { updatesAutomatically }, set: { setUpdatesAutomatically($0) })) {
                        SettingLabel("Update automatically",
                                     caption: updatesAutomatically
                                         ? "New versions download in the background and are installed when Origami quits."
                                         : "Origami tells you when a new version is available and waits for you to install it.",
                                     help: help(.updates),
                                     modifiers: settings.modifiers)
                    }
                    HStack {
                        Text("Version \(AppInfo.version)")
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(action: { env.actions.checkForUpdates() }) {
                            Text("Check Now")
                        }
                    }
                } header: {
                    Text("Updates")
                }
            }

            Section {
                permissionRow
            } header: {
                Text("Permission")
            }

            DiagnosticsSection(env: env,
                               crashReports: env.crashReports,
                               help: help(.diagnostics),
                               modifiers: settings.modifiers)
        }
        .origamiGroupedForm()
        // As tall as its rows, or as the window when the screen is shorter.
        .frame(width: SettingsTab.general.contentSize.width)
        .frame(maxHeight: SettingsTab.generalHeight(showsUpdates: env.actions.canCheckForUpdates,
                                                    accessIsOff: !permissions.isTrusted,
                                                    showsAccessHelp: permissions.showsStaleEntryHelp))
        .onAppear {
            openAtLogin = env.loginItem.isEnabled
            updatesAutomatically = env.actions.updatesAutomatically
            permissions.refresh()
            hasNotch = DisplayGeometry.anyScreenHasNotch
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            hasNotch = DisplayGeometry.anyScreenHasNotch
        }
    }

    private func help(_ topic: SettingHelp.Topic) -> SettingHelp {
        SettingHelp.content(for: topic, keys: settings.modifiers.symbols, hasNotch: hasNotch)
    }

    @ViewBuilder
    private var permissionRow: some View {
        if permissions.isTrusted {
            HStack {
                Text("Accessibility access")
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .accessibilityHidden(true)
                Text("On")
                    .foregroundColor(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Accessibility access")
                    Spacer()
                    Text("Off")
                        .foregroundColor(.orange)
                    Button(action: { requestAccess() }) {
                        Text(SystemSettingsName.openEllipsis)
                    }
                }
                Text("Origami can't move windows until it's turned on. If Origami is already switched on in the list, remove it with the minus button and add it again.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                StaleEntryHelp(permissions: permissions,
                               centered: false,
                               reset: { resetAccess() },
                               restart: { permissions.relaunch(resumingAt: .settings) })
            }
        }
    }

    private func resetAccess() {
        permissions.startMonitoring()
        permissions.resetAndRequest()
    }

    private func requestAccess() {
        permissions.startMonitoring()
        permissions.request()
    }

    private func setOpenAtLogin(_ enabled: Bool) {
        do {
            openAtLogin = try env.loginItem.setEnabled(enabled)
            loginError = nil
        } catch {
            // Show what macOS actually has, and say why it did not change.
            openAtLogin = env.loginItem.isEnabled
            loginError = String(localized: "Couldn't change this setting. \(error.localizedDescription)")
        }
    }

    private func setUpdatesAutomatically(_ enabled: Bool) {
        env.actions.updatesAutomatically = enabled
        updatesAutomatically = env.actions.updatesAutomatically
    }
}
