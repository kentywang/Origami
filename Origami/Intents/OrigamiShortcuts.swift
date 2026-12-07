// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents

/// Makes the actions available without any setup: they appear in the
/// Shortcuts app and in Spotlight as soon as Origami is installed.
@available(macOS 13.0, *)
struct OrigamiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PauseOrigamiIntent(),
                    phrases: ["Pause \(.applicationName)"])
        AppShortcut(intent: ResumeOrigamiIntent(),
                    phrases: ["Resume \(.applicationName)"])
        AppShortcut(intent: ToggleOrigamiIntent(),
                    phrases: ["Toggle \(.applicationName)"])
        AppShortcut(intent: GetOrigamiStatusIntent(),
                    phrases: ["Get \(.applicationName) status",
                              "Is \(.applicationName) on"])
    }
}
