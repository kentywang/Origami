// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import Foundation
import Sparkle

/// What the UI observes about updates: the phase (see `UpdateFlow`) and a
/// counter that goes up each time the banner should come forward.
final class UpdateCenter: ObservableObject {
    @Published private(set) var phase: UpdatePhase = .none
    /// Incremented when the banner should be shown (again).
    @Published private(set) var bannerRequests = 0

    /// Installs the update that is `ready` and relaunches. Set by the
    /// updater while one is waiting.
    var installNow: (() -> Void)?
    /// Brings the updater's own window for the `available` update forward.
    var showInstaller: (() -> Void)?

    private let defaults: UserDefaults
    private static let savedKey = "pendingUpdate"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The update whose summary was saved before the last quit.
    var saved: UpdateInfo? {
        UpdateInfo(stored: defaults.dictionary(forKey: UpdateCenter.savedKey))
    }

    func handle(_ event: UpdateEvent) {
        let result = UpdateFlow.reduce(phase, event)
        if result.phase != phase { phase = result.phase }
        Diagnostics.log(UpdateCenter.diagnostic(for: event))
        switch event {
        case .found(let info, _), .offered(let info), .readyToInstall(let info):
            // Kept so What's New can say what changed after the relaunch.
            defaults.set(info.stored, forKey: UpdateCenter.savedKey)
        case .acknowledged:
            defaults.removeObject(forKey: UpdateCenter.savedKey)
        case .launchedUpdated, .sessionEnded, .cycleFinished:
            break
        }
        if case .ready = phase {} else { installNow = nil }
        if result.showsBanner { bannerRequests += 1 }
    }

    /// The menu row was chosen: bring the banner back.
    func requestBanner() {
        guard phase.hasBanner else { return }
        bannerRequests += 1
    }

    /// What is logged for an update event: the stage and the version.
    static func diagnostic(for event: UpdateEvent) -> DiagnosticEvent {
        switch event {
        case .found(let info, _): return .update(.found, version: DiagnosticVersion(info.version))
        case .offered(let info): return .update(.offered, version: DiagnosticVersion(info.version))
        case .readyToInstall(let info): return .update(.ready, version: DiagnosticVersion(info.version))
        case .launchedUpdated(let info): return .update(.launchedUpdated, version: DiagnosticVersion(info.version))
        case .cycleFinished: return .update(.cycleFinished, version: nil)
        case .sessionEnded: return .update(.sessionEnded, version: nil)
        case .acknowledged: return .update(.acknowledged, version: nil)
        }
    }
}

/// Updates through Sparkle 2.
///
/// Sparkle is only started when the build carries a feed URL and a public
/// signing key. Local and CI builds leave those two Info.plist values empty,
/// and in that case this object does nothing and reports that updates are
/// unavailable, rather than letting Sparkle put up a configuration error.
///
/// Origami checks once a day. With "Update automatically" on
/// (`SUAutomaticallyUpdate`), a new version is downloaded in the background
/// and installed when Origami quits; once it is ready, and again after the
/// relaunch into it, a banner says so. With the setting off, the banner
/// says a new version is available and waits. The banner is Origami's own
/// (`UpdateBannerController`); it is fed from here through `UpdateCenter`,
/// using the hooks Sparkle provides for "gentle reminders" in apps that run
/// in the background.
final class UpdaterController {
    let center: UpdateCenter
    private let controller: SPUStandardUpdaterController?
    private let events: UpdaterEvents?

    init(bundle: Bundle = .main, center: UpdateCenter = UpdateCenter(), defaults: UserDefaults = .standard) {
        self.center = center
        if UpdaterController.isConfigured(bundle.infoDictionary) {
            let events = UpdaterEvents(center: center)
            let controller = SPUStandardUpdaterController(startingUpdater: true,
                                                          updaterDelegate: events,
                                                          userDriverDelegate: events)
            self.events = events
            self.controller = controller
            UpdaterController.migrate(controller.updater, defaults: defaults)
            center.showInstaller = { [weak controller] in
                // A menu-bar app is not frontmost; bring Sparkle's window forward.
                NSApp.activate(ignoringOtherApps: true)
                controller?.checkForUpdates(nil)
            }
        } else {
            controller = nil
            events = nil
        }
    }

    /// Until 2.1.1 the "Update automatically" switch turned the daily check
    /// itself off. It now only decides whether a new version is installed
    /// without asking, so the check is switched back on, once, for whoever
    /// had it off, and their choice is kept as "ask first".
    private static func migrate(_ updater: SPUUpdater, defaults: UserDefaults) {
        let key = "updateSettingMigrated"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        if !updater.automaticallyChecksForUpdates {
            updater.automaticallyChecksForUpdates = true
            updater.automaticallyDownloadsUpdates = false
        }
    }

    /// Whether an Info.plist has what Sparkle needs: a non-empty `SUFeedURL`
    /// that is an https URL and a non-empty `SUPublicEDKey`. A build setting
    /// that was never filled in shows up as an empty string or as a literal
    /// `$(NAME)`; both count as missing.
    static func isConfigured(_ info: [String: Any]?) -> Bool {
        func value(_ key: String) -> String? {
            guard let raw = info?[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
            return trimmed
        }
        guard let feed = value("SUFeedURL"),
              let url = URL(string: feed),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false,
              value("SUPublicEDKey") != nil else { return false }
        return true
    }

    /// `false` when this build has no update feed.
    var canCheckForUpdates: Bool {
        controller != nil
    }

    /// "Update automatically": download and install new versions without
    /// asking. Off means a new version is announced and waits.
    var updatesAutomatically: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    /// The user-initiated check behind "Check Now".
    func checkForUpdates() {
        guard let controller else { return }
        // A menu-bar app is not frontmost; bring Sparkle's window forward.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}

extension UpdateInfo {
    /// What the banner and the What's New window need from an item of the
    /// update feed. The release workflow embeds the notes in the feed as HTML.
    init(item: SUAppcastItem) {
        let version = item.displayVersionString
        self.init(version: version,
                  summary: ReleaseNotesSummary.lines(from: item.itemDescription),
                  notesURL: item.fullReleaseNotesURL
                      ?? item.releaseNotesURL
                      ?? UpdateInfo.releasePage(forVersion: version),
                  releaseNotes: item.itemDescription,
                  date: ReleaseNotes.feedDate(item.dateString))
    }
}

/// Sparkle's two delegates, turned into `UpdateEvent`s. Sparkle calls both
/// on the main thread.
private final class UpdaterEvents: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let center: UpdateCenter

    init(center: UpdateCenter) {
        self.center = center
    }

    // MARK: SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        center.handle(.found(UpdateInfo(item: item), automatic: updater.automaticallyDownloadsUpdates))
    }

    /// The update was downloaded in the background and will be installed
    /// when Origami quits. Keeping the block lets the banner offer
    /// "Install and Relaunch"; either way it is still installed on quit.
    /// Taking the block also stops Sparkle's further checks until then,
    /// which is what is wanted: there is nothing newer to find than a
    /// version that is already waiting.
    func updater(_ updater: SPUUpdater,
                 willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        center.handle(.readyToInstall(UpdateInfo(item: item)))
        center.installNow = immediateInstallHandler
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // A download that was not made ready by now did not succeed. An
        // offer the user has not answered yet stays (see
        // `standardUserDriverWillFinishUpdateSession`).
        center.handle(.cycleFinished)
    }

    // MARK: SPUStandardUserDriverDelegate

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A version found by the daily check is announced by Origami's banner,
    /// not by a window that Sparkle opens behind whatever the user is doing.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        // When Sparkle shows it itself ("Check Now"), its window is enough.
        guard !handleShowingUpdate else { return }
        center.handle(.offered(UpdateInfo(item: update)))
    }

    func standardUserDriverWillFinishUpdateSession() {
        center.handle(.sessionEnded)
    }
}
