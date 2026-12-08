// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import Foundation

/// Builds the app and holds its long-lived objects.
///
/// Launch arguments, for screenshots and UI tests:
///
///     -OrigamiShowOnboarding YES   open the onboarding window
///     -OrigamiShowSettings YES     open Settings
///     -OrigamiDemo YES             after two seconds, play a scripted
///                                  gesture on the window under the pointer
///     -OrigamiPreviewUpdate available|ready|installed
///                                  show the update banner (or, for
///                                  installed, What's New) with sample text
///     -OrigamiPreviewWhatsNew YES  open What's New with the release notes
///                                  bundled with the app
///     -OrigamiPreviewCrashReport YES
///                                  show the crash report banner for a
///                                  sample report
///     -OrigamiCrashNow YES|exception
///                                  (Debug builds only) crash two seconds
///                                  after launch, to test crash reports
@main
final class AppDelegate: NSObject, NSApplicationDelegate, AppActions {
    private enum LaunchArgument {
        static let showOnboarding = "OrigamiShowOnboarding"
        static let showSettings = "OrigamiShowSettings"
        static let demo = "OrigamiDemo"
        /// Set by "Restart Origami"; see `RelaunchPoint`.
        static let resume = RelaunchPoint.argumentName
        static let previewUpdate = "OrigamiPreviewUpdate"
        static let previewWhatsNew = "OrigamiPreviewWhatsNew"
        static let previewCrashReport = "OrigamiPreviewCrashReport"
        #if DEBUG
        static let crashNow = "OrigamiCrashNow"
        #endif
    }

    /// There is no storyboard or nib, so nothing else would create the
    /// delegate. This replaces the default entry point.
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private let settings = AppSettings()
    private let state = AppState()
    private let permissions = PermissionManager()
    private let loginItem: LoginItemControlling = LoginItem.make()

    private let updates = UpdateCenter()
    private var updater: UpdaterController?
    private var updateBanner: UpdateBannerController?
    private var whatsNew: WhatsNewWindowController?
    private let crashReports = CrashReportCenter(store: CrashReportStore.standard(),
                                                 breadcrumbs: Diagnostics.breadcrumbs)
    private var crashBanner: CrashBannerController?
    private var metricSubscriber: MetricDiagnosticsSubscriber?
    private var touchSource: MultitouchSource?
    private var modifierMonitor: ModifierMonitor?
    private var windowMover: WindowMover?
    private var coordinator: GestureCoordinator?
    private var mouseFallback: MouseFallbackController?
    private var demoSource: SyntheticTouchSource?

    private var statusMenu: StatusMenuController?
    private var hud: HUDController?
    private var onboarding: OnboardingWindowController?
    private var settingsWindow: SettingsWindowController?
    private var exactSizePanel: ExactSizePanelController?
    private var sizeShortcut: SizeShortcutController?

    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObserver: NSObjectProtocol?

    private lazy var environment: UIEnvironment = UIEnvironment(settings: settings,
                                                                state: state,
                                                                permissions: permissions,
                                                                loginItem: loginItem,
                                                                updates: updates,
                                                                crashReports: crashReports,
                                                                actions: self)

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        startDiagnostics()
        updater = UpdaterController(center: updates)
        // Lets Shortcuts actions reach this instance's settings.
        OrigamiControl.shared.attach(settings: settings, isTrusted: { [permissions] in permissions.isTrusted })
        OrigamiControl.shared.attach(resize: { [weak self] size, completion in
            guard let self else { return completion(nil) }
            self.applyExactSize(size, completion: completion)
        })

        permissions.$isTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                self?.state.hasAccessibilityAccess = trusted
            }
            .store(in: &cancellables)
        permissions.startMonitoring()

        noteVersion()
        trackFrontmostApp()
        startGestures()

        statusMenu = StatusMenuController(env: environment)
        let hud = HUDController(env: environment)
        hud.onSizeClicked = { [weak self] anchor in
            self?.showExactSizePanel(near: anchor)
        }
        self.hud = hud
        sizeShortcut = SizeShortcutController(settings: settings, state: state) { [weak self] in
            self?.toggleExactSizePanelForShortcut()
        }
        let banner = UpdateBannerController(env: environment)
        banner.anchor = { [weak self] in self?.statusMenu?.statusItemFrame }
        updateBanner = banner
        announceUpdate(preview: UserDefaults.standard.string(forKey: LaunchArgument.previewUpdate))
        let crashBanner = CrashBannerController(env: environment)
        // Under the update banner when both are up, otherwise under the icon.
        crashBanner.anchor = { [weak self] in self?.updateBanner?.frame ?? self?.statusMenu?.statusItemFrame }
        self.crashBanner = crashBanner
        // The unit tests run inside the app: leave the user's crash reports
        // and what they have been told about them alone.
        if !Diagnostics.isTestHost {
            lookForCrashReports(preview: UserDefaults.standard.bool(forKey: LaunchArgument.previewCrashReport))
        }

        let arguments = UserDefaults.standard
        if let point = RelaunchPoint(argument: arguments.string(forKey: LaunchArgument.resume)) {
            resume(at: point)
        } else if !settings.hasCompletedOnboarding || arguments.bool(forKey: LaunchArgument.showOnboarding) {
            showOnboarding()
        }
        if arguments.bool(forKey: LaunchArgument.showSettings) {
            showSettings()
        }
        if arguments.bool(forKey: LaunchArgument.demo) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.playDemo()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Ends any gesture in progress, which also restores anything changed
        // on the target app for its duration.
        mouseFallback?.stop()
        coordinator?.stop()
        permissions.stopMonitoring()
        Diagnostics.log(.terminating)
        Diagnostics.breadcrumbs.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again from Finder is how a user with a hidden menu
        // bar icon finds their way back in.
        if !flag { showSettings() }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Setup

    private func startGestures() {
        let source = MultitouchSource()
        let modifiers = ModifierMonitor(combo: settings.modifiers)
        let mover = WindowMover()
        let coordinator = GestureCoordinator(source: source,
                                             settings: settings,
                                             state: state,
                                             permissions: permissions,
                                             modifiers: modifiers,
                                             mover: mover)
        coordinator.onScreenLayoutChange = { [weak mover] layout in
            mover?.screens = layout
        }
        source.onAvailabilityChange = { [weak self] available in
            self?.state.hasTrackpad = available
        }
        coordinator.start()
        state.hasTrackpad = source.isAvailable

        touchSource = source
        modifierMonitor = modifiers
        windowMover = mover
        self.coordinator = coordinator

        // Does nothing, and installs nothing, until the setting is on.
        let mouse = MouseFallbackController(settings: settings,
                                            state: state,
                                            permissions: permissions,
                                            sink: coordinator)
        mouse.start()
        mouseFallback = mouse
    }

    // MARK: - Diagnostics

    /// Starts Origami's own log and the capture of crashes. Everything
    /// stays on this Mac; see `Diagnostics` and `CrashReportStore`.
    private func startDiagnostics() {
        Diagnostics.log(.launched(version: DiagnosticVersion(AppInfo.version),
                                  build: DiagnosticVersion(AppInfo.build)))
        if !Diagnostics.isTestHost {
            installCrashCapture()
        }

        // The log follows what the rest of the app already publishes: the
        // state of things, never what they were about.
        permissions.$isTrusted
            .removeDuplicates()
            .sink { Diagnostics.log(.accessibilityTrusted($0)) }
            .store(in: &cancellables)
        settings.$isPaused
            .removeDuplicates()
            .sink { Diagnostics.log(.paused($0)) }
            .store(in: &cancellables)
        state.$hasTrackpad
            .removeDuplicates()
            .dropFirst()
            .sink { Diagnostics.log(.trackpadAvailable($0)) }
            .store(in: &cancellables)
        state.$isArmed
            .removeDuplicates()
            .dropFirst()
            .sink { Diagnostics.log(.armed($0)) }
            .store(in: &cancellables)
        state.$activeGesture
            .removeDuplicates()
            .dropFirst()
            .sink { kind in
                if let kind {
                    Diagnostics.log(.gestureBegan(kind))
                } else {
                    Diagnostics.log(.gestureEnded)
                }
            }
            .store(in: &cancellables)

        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: LaunchArgument.crashNow), mode != "NO" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Diagnostics.breadcrumbs.flush()
                if mode == "exception" {
                    // On a thread of its own: AppKit catches what is
                    // raised on the main thread and carries on.
                    Thread.detachNewThread {
                        NSException(name: .genericException, reason: "OrigamiCrashNow", userInfo: nil).raise()
                    }
                } else {
                    fatalError("OrigamiCrashNow")
                }
            }
        }
        #endif
    }

    /// Writes down uncaught exceptions, and takes in what MetricKit reports.
    private func installCrashCapture() {
        UncaughtExceptionRecorder.install(store: crashReports.store)
        metricSubscriber = MetricDiagnosticsSubscriber(store: crashReports.store) { [weak self] in
            self?.crashReports.check()
        }
    }

    /// Looks for crash reports written since the last launch, off the main
    /// thread, and once more a little later: macOS can take a few seconds
    /// to finish writing a report, and Origami may be reopened sooner than
    /// that. `preview` shows the banner for a sample report instead.
    private func lookForCrashReports(preview: Bool) {
        if preview {
            crashReports.check()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let sample = AppDelegate.sampleCrashReport() else { return }
                self?.crashReports.showPreview(sample: sample)
            }
            return
        }
        // After the menu bar icon and the update banner are in place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.crashReports.check()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.crashReports.check()
        }
    }

    /// A stand-in report for `-OrigamiPreviewCrashReport`, written to the
    /// temporary folder so it is not counted as a real one.
    private static func sampleCrashReport() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Origami-sample-crash-report.txt")
        let text = ExceptionReport.text(name: "SampleException",
                                        reason: "This is a sample report, shown by -OrigamiPreviewCrashReport. Origami did not crash.",
                                        callStack: ["0   Origami   sample frame"],
                                        version: AppInfo.version,
                                        build: AppInfo.build,
                                        system: SystemFacts.system,
                                        date: Date())
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Flags the first launch of a new version so the menu can mention it
    /// once. A fresh install is not an update. The UI records the version as
    /// seen when it shows the note.
    private func noteVersion() {
        let current = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        guard !current.isEmpty else { return }
        if settings.lastSeenVersion.isEmpty {
            settings.lastSeenVersion = current
        } else if settings.lastSeenVersion != current {
            state.justUpdatedToVersion = current
        }
    }

    /// Opens What's New on the first launch of a new version, with the
    /// release notes bundled with the app. `preview` shows sample text
    /// instead, for screenshots and for checking the layout without an
    /// update feed.
    ///
    /// Until 2.2.0 this was a banner that went away by itself after twenty
    /// seconds. Shown a second after launch, which after an update is often
    /// while the Mac is still logging in or the user is looking elsewhere
    /// after the relaunch, it was easy never to see. The window stays until
    /// it is closed, and the menu row stays until then too.
    private func announceUpdate(preview: String?) {
        // The menu row goes when the version is marked as seen.
        state.$justUpdatedToVersion
            .dropFirst()
            .filter { $0 == nil }
            .sink { [weak self] _ in self?.updates.handle(.acknowledged) }
            .store(in: &cancellables)

        let event: UpdateEvent?
        switch preview {
        case "available":
            event = .offered(UpdateInfo.sample)
        case "ready":
            event = .readyToInstall(UpdateInfo.sample)
        case "installed":
            event = .launchedUpdated(UpdateInfo.sample)
        default:
            event = state.justUpdatedToVersion.map {
                .launchedUpdated(UpdateInfo.installed(version: $0, saved: updates.saved,
                                                      bundledNotes: UpdateInfo.bundledReleaseNotes()))
            }
        }
        let previewWhatsNew = UserDefaults.standard.bool(forKey: LaunchArgument.previewWhatsNew)
        guard event != nil || previewWhatsNew else { return }
        // After the menu bar icon is in place, so the banner can sit under it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            if let event {
                self.updates.handle(event)
                if case .launchedUpdated(let info) = event {
                    // In front once, without taking the keyboard from the
                    // app the user is in.
                    self.whatsNewController().show(WhatsNewContent(info: info, mode: .installed), activate: false)
                }
            }
            if previewWhatsNew {
                self.showWhatsNew()
            }
        }
    }

    /// Remembers the app the user was last in, other than Origami, so the
    /// menu can offer to ignore it.
    private func trackFrontmostApp() {
        note(NSWorkspace.shared.frontmostApplication)
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.note(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    private func note(_ app: NSRunningApplication?) {
        guard let app, let bundleID = app.bundleIdentifier else { return }
        guard bundleID != Bundle.main.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        state.frontmostApp = (bundleID: bundleID,
                              name: app.localizedName ?? bundleID,
                              isRegular: app.activationPolicy == .regular,
                              pid: app.processIdentifier)
    }

    private func playDemo() {
        guard let coordinator, demoSource == nil else { return }
        let source = SyntheticTouchSource()
        source.onFrame = { [weak coordinator] frame in
            coordinator?.ingest(frame)
        }
        source.onArmedChange = { [weak self, weak coordinator] armed in
            coordinator?.setForcedArmed(armed)
            if !armed {
                DispatchQueue.main.async { self?.demoSource = nil }
            }
        }
        demoSource = source
        source.start()
    }

    // MARK: - AppActions

    func exactSizeTarget(completion: @escaping (ExactSizeTarget?) -> Void) {
        guard permissions.isTrusted, let mover = windowMover else {
            completion(nil)
            return
        }
        mover.exactSizeTarget(frontmostPID: state.frontmostApp?.pid,
                              excluding: Set(settings.excludedBundleIDs)) { frame, visible in
            DispatchQueue.main.async {
                completion(frame.map { ExactSizeTarget(frame: $0, visibleFrame: visible) })
            }
        }
    }

    func applyExactSize(_ size: CGSize, completion: @escaping (CGRect?) -> Void) {
        guard permissions.isTrusted, let mover = windowMover else {
            completion(nil)
            return
        }
        mover.setExactSize(size,
                           frontmostPID: state.frontmostApp?.pid,
                           excluding: Set(settings.excludedBundleIDs)) { [weak self] frame in
            DispatchQueue.main.async {
                // The indicator shows the size the app really accepted.
                if let frame { self?.hud?.confirmSize(of: frame) }
                completion(frame)
            }
        }
    }

    func showExactSizePanel(near anchor: CGRect?) {
        if exactSizePanel == nil {
            exactSizePanel = ExactSizePanelController(env: environment)
        }
        exactSizePanel?.show(near: anchor)
    }

    func toggleExactSizePanelForShortcut() {
        if exactSizePanel == nil {
            exactSizePanel = ExactSizePanelController(env: environment)
        }
        guard let panel = exactSizePanel else { return }
        switch SizeShortcut.response(panelIsOpen: panel.isOpen,
                                     isTrusted: permissions.isTrusted,
                                     isPaused: settings.isPaused) {
        case .closePanel:
            panel.close()
        case .explain(let obstacle):
            panel.show(explaining: obstacle)
        case .openPanel:
            guard let mover = windowMover else { return }
            // The window under the pointer, as for a gesture, or else the
            // front window of the app in front.
            mover.retargetSizing(at: CGEvent(source: nil)?.location,
                                 frontmostPID: state.frontmostApp?.pid,
                                 excluding: Set(settings.excludedBundleIDs)) { [weak self] in
                DispatchQueue.main.async {
                    self?.showExactSizePanel(near: nil)
                }
            }
        }
    }

    func showOnboarding() {
        if onboarding == nil { onboarding = OnboardingWindowController(env: environment) }
        onboarding?.show()
    }

    /// Opened by "Restart Origami": go back to where the user pressed it.
    private func resume(at point: RelaunchPoint) {
        switch point {
        case .settings:
            showSettings()
        case .onboarding, .onboardingFirstRun:
            let steps = OnboardingModel.steps(trusted: permissions.isTrusted,
                                              firstRun: point == .onboardingFirstRun,
                                              resuming: true)
            // Access is on and the walkthrough was already seen: nothing
            // to show, the menu bar icon says Origami is on.
            guard !steps.isEmpty else { return }
            if onboarding == nil { onboarding = OnboardingWindowController(env: environment) }
            onboarding?.show(resume: point)
        }
    }

    func showSettings() {
        settingsController().show()
    }

    func showAbout() {
        settingsController().showAbout()
    }

    func checkForUpdates() {
        updater?.checkForUpdates()
    }

    var canCheckForUpdates: Bool {
        updater?.canCheckForUpdates ?? false
    }

    var updatesAutomatically: Bool {
        get { updater?.updatesAutomatically ?? false }
        set { updater?.updatesAutomatically = newValue }
    }

    func showUpdateBanner() {
        if case .installed = updates.phase {
            showWhatsNew()
        } else {
            updates.requestBanner()
        }
    }

    func showWhatsNew() {
        let info: UpdateInfo
        if case .installed(let installed) = updates.phase {
            info = installed
        } else {
            info = UpdateInfo.installed(version: AppInfo.version, saved: nil,
                                        bundledNotes: UpdateInfo.bundledReleaseNotes())
        }
        whatsNewController().show(WhatsNewContent(info: info, mode: .installed), activate: true)
    }

    func showReleaseNotes() {
        switch updates.phase {
        case .available(let info):
            whatsNewController().show(WhatsNewContent(info: info, mode: .available), activate: true)
        case .ready(let info):
            whatsNewController().show(WhatsNewContent(info: info, mode: .ready), activate: true)
        case .none, .downloading, .installed:
            showWhatsNew()
        }
    }

    private func whatsNewController() -> WhatsNewWindowController {
        if let whatsNew { return whatsNew }
        let controller = WhatsNewWindowController()
        controller.onClose = { [weak self] content in
            guard let self, content.mode == .installed else { return }
            // Seen: the menu row goes and the version is not announced again.
            self.settings.lastSeenVersion = AppInfo.version
            if self.state.justUpdatedToVersion != nil {
                self.state.justUpdatedToVersion = nil
            } else if case .installed = self.updates.phase {
                self.updates.handle(.acknowledged)
            }
        }
        controller.onInstall = { [weak self] mode in
            switch mode {
            case .available: self?.updates.showInstaller?()
            case .ready: self?.updates.installNow?()
            case .installed: break
            }
        }
        whatsNew = controller
        return controller
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func settingsController() -> SettingsWindowController {
        if let settingsWindow { return settingsWindow }
        let controller = SettingsWindowController(env: environment)
        settingsWindow = controller
        return controller
    }
}
