// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The menu row that offers to switch Origami off in the app the user was
/// just in: whether to show it at all, and what it says.
///
/// The row used to read "Ignore “System Settings”" right after the user had
/// been sent to System Settings for the permission, which looked as if it
/// had something to do with that permission. So it now says what it does,
/// and is not offered for apps where it makes no sense.
struct IgnoreSuggestion: Equatable {
    enum Action: Equatable {
        /// Origami works in the app; the row switches it off there.
        case turnOff
        /// The app is already ignored; the row switches Origami back on.
        case turnBackOn
    }

    let action: Action
    let bundleID: String
    let title: String
    let toolTip: String

    /// System apps and agents that can be frontmost and whose windows nobody
    /// arranges with Origami. Offering to switch Origami off in them is only
    /// confusing.
    static let neverSuggested: Set<String> = [
        "com.apple.systempreferences",      // System Settings / System Preferences
        "com.apple.loginwindow",
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.Spotlight",
        "com.apple.systemuiserver",
        "com.apple.SecurityAgent",
        "com.apple.WindowManager",
        "com.apple.screencaptureui",
        "com.apple.ScreenSaver.Engine",
        "com.apple.UserNotificationCenter",
        "com.apple.coreservices.uiagent",
    ]

    /// The row for the app that was frontmost, or `nil` for no row.
    ///
    /// - Parameters:
    ///   - isRegularApp: the app has a Dock icon and a menu bar. Background
    ///     and menu-bar-only apps are not suggested.
    ///   - excluded: the bundle identifiers Origami already ignores. An app
    ///     in this list is always offered, whatever it is, so that it can be
    ///     switched back on from the same place.
    static func suggestion(bundleID: String,
                           name: String,
                           isRegularApp: Bool,
                           ownBundleID: String?,
                           excluded: [String]) -> IgnoreSuggestion? {
        guard !bundleID.isEmpty, bundleID != ownBundleID else { return nil }
        let shownName = name.isEmpty ? bundleID : name
        if excluded.contains(bundleID) {
            return IgnoreSuggestion(
                action: .turnBackOn,
                bundleID: bundleID,
                title: String(localized: "Turn Back On in “\(shownName)”"),
                toolTip: String(localized: "Origami is leaving this app's windows alone. Change it any time in Settings › Gestures › Ignored apps."))
        }
        guard isRegularApp, !neverSuggested.contains(bundleID) else { return nil }
        return IgnoreSuggestion(
            action: .turnOff,
            bundleID: bundleID,
            title: String(localized: "Turn Off in “\(shownName)”"),
            toolTip: String(localized: "Origami will leave this app's windows alone. Change it any time in Settings › Gestures › Ignored apps."))
    }

    /// The list of ignored apps after the row is chosen.
    func applied(to excluded: [String]) -> [String] {
        switch action {
        case .turnOff:
            return excluded.contains(bundleID) ? excluded : excluded + [bundleID]
        case .turnBackOn:
            return excluded.filter { $0 != bundleID }
        }
    }
}
