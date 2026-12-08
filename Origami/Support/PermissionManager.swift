// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import Combine

/// Tracks the one permission Origami needs: Accessibility, which is what lets
/// it move and resize windows that belong to other apps.
///
/// macOS does not allow an app to grant itself this permission, and there is
/// no in-app switch that can stand in for the one in System Settings. What
/// this class does instead is make that single trip as short as possible:
///
///  * `request()` asks macOS to list Origami under Privacy & Security ›
///    Accessibility and takes the user straight to that pane, so the only
///    thing left to do is flip one switch.
///  * The grant is detected while the app keeps running. No relaunch, and no
///    second prompt: the UI simply moves on.
///  * Nothing here is ever called on a timer to nag. The system prompt is
///    shown at most once per launch and only in response to a click.
///
/// From macOS 27.3 the system no longer does its half of this (see
/// `PermissionFlow`). The calls made are the same, plus opening System
/// Settings straight away, and the UI shows the steps the user has to take.
///
/// A grant may also be narrower than it used to be: macOS 27.3 can allow
/// Origami to control some apps and not others. That needs nothing here.
/// `isTrusted` is the global answer; an app Origami may not control simply
/// yields no window under the pointer (`AXWindow.window(at:)` returns `nil`
/// when its calls are refused), so the gesture does nothing there and works
/// everywhere else. UNVERIFIED on 27.3 itself.
/// Decides whether this process may use the Accessibility API.
///
/// `AXIsProcessTrusted()` alone has been seen to keep answering "no" after
/// the switch was turned on, so a second opinion is taken from the API
/// itself: one real call, whose error says whether the caller is allowed.
enum AccessibilityTrust {
    /// Whether the result of a real Accessibility call proves the process is
    /// trusted.
    ///
    ///  * `.success`: the call was answered, so the process is trusted.
    ///  * `.noValue`: the call was let through and there was simply nothing
    ///    to report, so the process is trusted.
    ///  * `.apiDisabled`: what macOS answers to a process without access.
    ///  * Everything else (`.cannotComplete`, `.notImplemented`, `.failure`
    ///    and the rest) can come from a busy or missing target as well as
    ///    from a refusal, so it proves nothing and counts as "not trusted".
    ///    A wrong "yes" would move the user on with an app that cannot work;
    ///    a wrong "no" only keeps waiting until the next check.
    static func provesTrust(_ result: AXError) -> Bool {
        result == .success || result == .noValue
    }

    /// The answer from both sources. The probe is only made when the plain
    /// check says no, so a trusted app never pays for it.
    static func isTrusted(processTrusted: Bool, probe: () -> AXError) -> Bool {
        processTrusted || provesTrust(probe())
    }

    /// Apps that are always running and always answer, in the order they are
    /// tried as the target of the probe.
    static let probeTargets = ["com.apple.dock", "com.apple.finder", "com.apple.systemuiserver"]

    /// The process the probe is sent to: the first of `probeTargets` that is
    /// running, and never Origami itself.
    ///
    /// The target has to be another process. macOS answers an app's
    /// Accessibility calls about itself without any permission, and that
    /// includes asking the system-wide element for the focused app while
    /// Origami is the focused app, which is exactly when its onboarding
    /// window is open. Such a call succeeds and proves nothing.
    static func probeTarget(running: [(bundleIdentifier: String?, pid: pid_t)], ownPID: pid_t) -> pid_t? {
        for identifier in probeTargets {
            if let match = running.first(where: { $0.bundleIdentifier == identifier && $0.pid != ownPID }) {
                return match.pid
            }
        }
        return nil
    }

    /// Asks another app (the Dock, normally) for its role. A process without
    /// access is refused with `.apiDisabled` before the Dock is ever asked,
    /// so this is cheap exactly when it is made: while access is off. The
    /// short messaging timeout applies to this one element only.
    static func liveProbe() -> AXError {
        let running = NSWorkspace.shared.runningApplications.map {
            (bundleIdentifier: $0.bundleIdentifier, pid: $0.processIdentifier)
        }
        guard let pid = probeTarget(running: running, ownPID: ProcessInfo.processInfo.processIdentifier) else {
            return .cannotComplete
        }
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.5)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(target, kAXRoleAttribute as CFString, &value)
    }

    /// The check the app uses.
    static func current() -> Bool {
        isTrusted(processTrusted: AXIsProcessTrusted(), probe: liveProbe)
    }
}

/// What to do when the switch is on in System Settings and Origami still
/// has no access. The usual cause is an entry in the Accessibility list that
/// belongs to another Origami: the original app, or an earlier build with a
/// different signature. The list shows it as "Origami", it can stay there
/// after that app is deleted, and switching it on does nothing for this one.
enum PermissionTroubleshooting {
    /// How long to wait for the grant before offering help.
    static let helpDelay: TimeInterval = 10

    /// Bundle identifier of the original Origami (2017). Its row can outlive
    /// the app in the Accessibility list. It is only ever reset when the
    /// user clicks "Reset and Ask Again". This build uses the same
    /// identifier, so there the one reset of its own entry also clears the
    /// old app's row, and `resetCommands` does not repeat it.
    static let legacyBundleIdentifier = "com.kentywang.Origami"

    static let resetTool = URL(fileURLWithPath: "/usr/bin/tccutil")

    /// Whether the help is shown: access is still off and the user has been
    /// waiting for it for `helpDelay`.
    static func showsHelp(isTrusted: Bool, waitingSince: Date?, now: Date) -> Bool {
        guard !isTrusted, let waitingSince else { return false }
        return now.timeIntervalSince(waitingSince) >= helpDelay
    }

    /// The argument lists for `tccutil`, one per run: this app's own entry
    /// first, then the original Origami's. Empty when the app has no usable
    /// bundle identifier, because `tccutil reset Accessibility` without one
    /// would reset every app on the Mac.
    static func resetCommands(bundleIdentifier: String?) -> [[String]] {
        guard let own = bundleIdentifier, isBundleIdentifier(own) else { return [] }
        var identifiers = [own]
        if own != legacyBundleIdentifier { identifiers.append(legacyBundleIdentifier) }
        return identifiers.map { ["reset", "Accessibility", $0] }
    }

    static func isBundleIdentifier(_ text: String) -> Bool {
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return !text.isEmpty && text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

/// Where the user was when they chose "Restart Origami", so the copy that
/// opens can take them back there instead of starting with no window at all.
enum RelaunchPoint: String, Equatable {
    /// The permission step of the first-run walkthrough.
    case onboardingFirstRun = "onboarding-first"
    /// The permission step, reached from "How It Works".
    case onboarding
    /// Settings › General.
    case settings

    static let argumentName = "OrigamiResume"

    /// The launch arguments that carry this to the next copy.
    var arguments: [String] {
        ["-" + RelaunchPoint.argumentName, rawValue]
    }

    /// What a launch argument's value means; `nil` for none or nonsense.
    init?(argument: String?) {
        guard let argument, let point = RelaunchPoint(rawValue: argument) else { return nil }
        self = point
    }
}

final class PermissionManager: ObservableObject {
    /// The calls into the system, gathered so tests can replace them.
    struct SystemActions {
        /// Asks macOS to register Origami and, where it still does, to show
        /// its sheet.
        var promptForTrust: () -> Void
        /// Opens a System Settings link. Returns whether it was accepted.
        var open: (URL) -> Bool
        /// Shows a file in Finder, selected.
        var reveal: (URL) -> Void
        /// Runs a tool with arguments and waits for it. Returns whether it
        /// ran and exited with status 0. No shell is involved.
        var run: (URL, [String]) -> Bool = SystemActions.runTool
        /// Opens a second copy of Origami, with these launch arguments, and
        /// quits this one.
        var relaunch: ([String]) -> Void = SystemActions.relaunchApp
        /// This app's bundle identifier.
        var bundleIdentifier: () -> String? = { Bundle.main.bundleIdentifier }

        static func runTool(_ tool: URL, _ arguments: [String]) -> Bool {
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return false
            }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }

        static func relaunchApp(arguments: [String]) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.arguments = arguments
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                               configuration: configuration) { _, error in
                // Only quit once the new copy is on its way; if it could not
                // be opened, this one stays.
                guard error == nil else { return }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }

        static let live = SystemActions(
            promptForTrust: {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            },
            open: { NSWorkspace.shared.open($0) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) })
    }

    @Published private(set) var isTrusted: Bool
    /// True once the user has asked for access and waited
    /// `PermissionTroubleshooting.helpDelay` without getting it. The UI then
    /// offers `resetAndRequest()` and `relaunch()`.
    @Published private(set) var showsStaleEntryHelp = false
    /// The last reset could not be run.
    @Published private(set) var resetFailed = false
    /// Which set of instructions applies on this Mac.
    let flow: PermissionFlow

    private var pollTimer: Timer?
    private var observer: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var hasShownSystemPrompt = false
    /// When the user first asked for access that has not arrived yet.
    private var waitingSince: Date?

    /// Injected so tests can drive the state without touching TCC.
    private let trustCheck: () -> Bool
    private let actions: SystemActions
    private let now: () -> Date

    init(trustCheck: @escaping () -> Bool = { AccessibilityTrust.current() },
         flow: PermissionFlow = .current,
         actions: SystemActions = .live,
         now: @escaping () -> Date = { Date() }) {
        self.trustCheck = trustCheck
        self.flow = flow
        self.actions = actions
        self.now = now
        self.isTrusted = trustCheck()
    }

    deinit {
        stopMonitoring()
    }

    /// Keeps `isTrusted` current. Safe to call more than once.
    func startMonitoring() {
        guard observer == nil else { return }
        // Posted system-wide whenever any app's Accessibility trust changes.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // TCC updates a moment after the notification is posted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refresh() }
        }
        // The user comes back from System Settings at exactly this moment,
        // so look at once and again when TCC has had time to settle.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() }
        }
        // The notification is not documented, so also poll, cheaply. While
        // access is on the check is a local call; while it is off it adds
        // one short Accessibility call (see `AccessibilityTrust`).
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        refresh()
    }

    func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observer = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
        activeObserver = nil
    }

    func refresh() {
        let trusted = trustCheck()
        if trusted != isTrusted { isTrusted = trusted }
        if trusted {
            waitingSince = nil
            if resetFailed { resetFailed = false }
        }
        let help = PermissionTroubleshooting.showsHelp(isTrusted: trusted,
                                                       waitingSince: waitingSince,
                                                       now: now())
        if help != showsStaleEntryHelp { showsStaleEntryHelp = help }
    }

    /// The single "grant access" action behind the button in onboarding and
    /// in the menu. Call only in response to a user click.
    func request() {
        refresh()
        guard !isTrusted else { return }
        Diagnostics.log(.permission(.requested))
        if waitingSince == nil { waitingSince = now() }
        if !hasShownSystemPrompt {
            hasShownSystemPrompt = true
            // Registers Origami in the Accessibility list and shows the
            // system's own sheet, whose button opens the right pane.
            actions.promptForTrust()
            if flow == .manualSteps {
                // UNVERIFIED: on macOS 27.3 the call above is reported to
                // show nothing. It is still made, because it is what lists
                // Origami under "Recently Requested" in the new pane. With
                // no sheet to lead the way, open System Settings directly.
                openSystemSettings()
            }
        } else {
            // The system sheet only appears once per launch. A second click
            // means the user dismissed it, so take them there directly.
            openSystemSettings()
        }
    }

    /// Clears what macOS remembers about Origami's Accessibility access and
    /// asks again, for when a stale entry is in the way: this app's own
    /// entry, and the one the original Origami may have left behind (see
    /// `PermissionTroubleshooting`). With no entry left, macOS treats the
    /// request that follows as a first one, shows its sheet and lists this
    /// copy as a new row. Call only in response to a user click.
    ///
    /// UNVERIFIED on a real Mac: that the sheet appears again within the
    /// same launch. If it does not, the next click on the button opens the
    /// list, where this copy is by then registered.
    ///
    /// Returns whether this app's own entry was reset.
    @discardableResult
    func resetAndRequest() -> Bool {
        let commands = PermissionTroubleshooting.resetCommands(bundleIdentifier: actions.bundleIdentifier())
        var ownEntryReset = false
        for (position, arguments) in commands.enumerated() {
            let succeeded = actions.run(PermissionTroubleshooting.resetTool, arguments)
            // Only the first command, for this app, decides the outcome: the
            // original Origami usually has no entry to reset.
            if position == 0 { ownEntryReset = succeeded }
        }
        if resetFailed == ownEntryReset { resetFailed = !ownEntryReset }
        Diagnostics.log(.permission(ownEntryReset ? .reset : .resetFailed))
        // Ask as if for the first time, so the system sheet is requested
        // again instead of only opening the list.
        hasShownSystemPrompt = false
        request()
        return ownEntryReset
    }

    /// Quits Origami and opens it again, for when macOS applies a grant only
    /// to a newly started process. The new copy reopens where the user was.
    /// Call only in response to a user click.
    func relaunch(resumingAt point: RelaunchPoint) {
        Diagnostics.log(.permission(.relaunch))
        Diagnostics.breadcrumbs.flush()
        actions.relaunch(point.arguments)
    }

    /// Shows Origami itself in Finder, so it can be dragged into the list in
    /// System Settings when it is not offered there.
    func revealInFinder() {
        actions.reveal(Bundle.main.bundleURL)
    }

    /// Opens System Settings › Privacy & Security › Accessibility.
    ///
    /// UNVERIFIED on macOS 27.3: reports disagree on whether either link
    /// still lands on the right pane, or opens anything. The manual steps in
    /// onboarding therefore name the pane instead of relying on this.
    func openSystemSettings() {
        let candidates = [
            // The long-standing link first: it is the one that still resolves
            // on every release from macOS 13 on.
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        ]
        for string in candidates {
            if let url = URL(string: string), actions.open(url) { return }
        }
    }
}
