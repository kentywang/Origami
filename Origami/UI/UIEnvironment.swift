// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Everything the UI layer needs from the rest of the app, handed to each
/// window and menu controller at creation.
struct UIEnvironment {
    let settings: AppSettings
    let state: AppState
    let permissions: PermissionManager
    let loginItem: LoginItemControlling
    let updates: UpdateCenter
    let crashReports: CrashReportCenter
    unowned let actions: AppActions

    init(settings: AppSettings,
         state: AppState,
         permissions: PermissionManager,
         loginItem: LoginItemControlling,
         updates: UpdateCenter,
         crashReports: CrashReportCenter,
         actions: AppActions) {
        self.settings = settings
        self.state = state
        self.permissions = permissions
        self.loginItem = loginItem
        self.updates = updates
        self.crashReports = crashReports
        self.actions = actions
    }
}

extension Notification.Name {
    /// Posted once when first-run onboarding is finished, so the status item
    /// can draw the eye with a single pulse.
    static let origamiOnboardingFinished = Notification.Name("OrigamiOnboardingFinished")
}
