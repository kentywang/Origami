// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import CoreGraphics
import Foundation

/// Live, non-persistent state the UI observes. Mutate on the main thread only.
final class AppState: ObservableObject {
    /// Whether macOS currently lets Origami move other apps' windows.
    @Published var hasAccessibilityAccess = false
    /// `false` on Macs with no trackpad attached.
    @Published var hasTrackpad = true
    /// The modifier combo is held and Origami is listening for fingers.
    @Published var isArmed = false
    /// The gesture in progress, if any. Drives the HUD.
    @Published var activeGesture: GestureKind?
    /// Normalized finger positions for the HUD, bottom-left origin.
    @Published var hudTouches: [CGPoint] = []
    /// Frame of the window being manipulated, AX coordinates (top-left origin).
    @Published var targetFrame: CGRect?
    /// Snap zone the window would land in if released now.
    @Published var pendingSnap: SnapTarget?
    /// The version Origami was just updated to, until the user has
    /// closed the What's New window for it.
    @Published var justUpdatedToVersion: String?
    /// While `true` (the onboarding practice step is on screen) gestures are
    /// routed to `practiceUpdates` instead of to real windows, so the
    /// tutorial works before Accessibility access has been granted.
    @Published var isPracticing = false
    /// Gesture deltas for the onboarding practice sheet. Sent on the main thread.
    let practiceUpdates = PassthroughSubject<GestureUpdate, Never>()
    /// Settings is recording a keyboard shortcut: the one already set is
    /// switched off meanwhile, so pressing it again records it instead of
    /// running it.
    @Published var isRecordingShortcut = false
    /// macOS refused the shortcut for "Set exact size" (another app has
    /// those keys), so pressing it does nothing.
    @Published var sizeShortcutIsUnavailable = false
    /// The app that was frontmost before the menu opened, for the menu row
    /// that switches Origami off in it (see `IgnoreSuggestion`). `isRegular`
    /// is false for background and menu-bar-only apps.
    @Published var frontmostApp: (bundleID: String, name: String, isRegular: Bool, pid: pid_t)?
}

/// The window a typed size would be applied to.
struct ExactSizeTarget: Equatable {
    /// Its frame, in Accessibility coordinates (origin top-left).
    let frame: CGRect
    /// The usable area of its screen, in the same coordinates.
    let visibleFrame: CGRect?
}

/// Services the UI needs from the rest of the app. The app delegate owns the
/// real implementation; previews and tests can pass a stub.
protocol AppActions: AnyObject {
    func showOnboarding()
    func showSettings()
    func showAbout()
    /// The window "Set exact size" would act on, or `nil` when there is
    /// none. Answers on the main thread.
    func exactSizeTarget(completion: @escaping (ExactSizeTarget?) -> Void)
    /// Gives that window `size` and answers, on the main thread, with the
    /// frame it really has afterwards (Accessibility coordinates).
    func applyExactSize(_ size: CGSize, completion: @escaping (CGRect?) -> Void)
    /// Opens the panel for typing a size. `anchor` is what it should appear
    /// under, in screen coordinates; without one it opens over the window.
    func showExactSizePanel(near anchor: CGRect?)
    /// What the keyboard shortcut does: opens that panel for the window
    /// under the pointer, or closes it when it is open.
    func toggleExactSizePanelForShortcut()
    func checkForUpdates()
    /// `false` in builds with no update feed configured (local and CI builds).
    var canCheckForUpdates: Bool { get }
    /// "Update automatically": install new versions without asking.
    var updatesAutomatically: Bool { get set }
    /// Brings the update banner back (from its row in the menu), or after
    /// an update the What's New window.
    func showUpdateBanner()
    /// Opens What's New for the version that is running.
    func showWhatsNew()
    /// Opens What's New for the update on offer, or else for the version
    /// that is running.
    func showReleaseNotes()
    func quit()
}

/// Launch-at-login, abstracted so it can be stubbed.
protocol LoginItemControlling: AnyObject {
    var isEnabled: Bool { get }
    /// Returns the state after the change; throws if macOS refused it.
    @discardableResult func setEnabled(_ enabled: Bool) throws -> Bool
}
