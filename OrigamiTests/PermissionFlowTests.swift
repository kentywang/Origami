// SPDX-License-Identifier: GPL-3.0-or-later

import ApplicationServices
import XCTest
@testable import Origami

final class PermissionFlowTests: XCTestCase {
    private func version(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    func testEveryReleaseBefore27Point3KeepsTheSystemPrompt() {
        for candidate in [version(13), version(13, 6, 9), version(14, 5), version(15, 7, 2),
                          version(26), version(26, 5), version(27), version(27, 0, 1), version(27, 2, 9)] {
            XCTAssertEqual(PermissionFlow.flow(for: candidate), .systemPrompt,
                           "\(candidate.majorVersion).\(candidate.minorVersion).\(candidate.patchVersion)")
        }
    }

    func testFrom27Point3TheStepsAreManual() {
        for candidate in [version(27, 3), version(27, 3, 1), version(27, 4), version(27, 10),
                          version(28), version(28, 0, 1), version(30, 1)] {
            XCTAssertEqual(PermissionFlow.flow(for: candidate), .manualSteps,
                           "\(candidate.majorVersion).\(candidate.minorVersion).\(candidate.patchVersion)")
        }
    }

    func testOverrideForcesEitherFlow() {
        XCTAssertEqual(PermissionFlow.flow(for: version(14), override: "manualSteps"), .manualSteps)
        XCTAssertEqual(PermissionFlow.flow(for: version(28), override: "systemPrompt"), .systemPrompt)
    }

    func testUnknownOverrideIsIgnored() {
        XCTAssertEqual(PermissionFlow.flow(for: version(14), override: "nonsense"), .systemPrompt)
        XCTAssertEqual(PermissionFlow.flow(for: version(27, 3), override: ""), .manualSteps)
        XCTAssertEqual(PermissionFlow.flow(for: version(27, 3), override: nil), .manualSteps)
    }
}

final class PermissionManagerRequestTests: XCTestCase {
    private var prompts = 0
    private var opened: [URL] = []
    private var revealed: [URL] = []
    private var trusted = false
    private var acceptsLinks = true
    private var runs: [[String]] = []
    private var tools: [URL] = []
    private var failingRuns: Set<Int> = []
    private var relaunches: [[String]] = []
    private var bundleIdentifier: String? = "com.example.Origami"
    private var clock = Date(timeIntervalSinceReferenceDate: 1_000)

    override func setUp() {
        super.setUp()
        prompts = 0
        opened = []
        revealed = []
        trusted = false
        acceptsLinks = true
        runs = []
        tools = []
        failingRuns = []
        relaunches = []
        bundleIdentifier = "com.example.Origami"
        clock = Date(timeIntervalSinceReferenceDate: 1_000)
    }

    private func manager(_ flow: PermissionFlow) -> PermissionManager {
        let actions = PermissionManager.SystemActions(
            promptForTrust: { [unowned self] in self.prompts += 1 },
            open: { [unowned self] url in
                self.opened.append(url)
                return self.acceptsLinks
            },
            reveal: { [unowned self] url in self.revealed.append(url) },
            run: { [unowned self] tool, arguments in
                self.tools.append(tool)
                self.runs.append(arguments)
                return !self.failingRuns.contains(self.runs.count - 1)
            },
            relaunch: { [unowned self] arguments in self.relaunches.append(arguments) },
            bundleIdentifier: { [unowned self] in self.bundleIdentifier })
        return PermissionManager(trustCheck: { [unowned self] in self.trusted },
                                 flow: flow,
                                 actions: actions,
                                 now: { [unowned self] in self.clock })
    }

    // MARK: Help after a long wait

    func testHelpAppearsOnlyAfterTenSecondsOfWaiting() {
        let manager = manager(.systemPrompt)
        manager.refresh()
        XCTAssertFalse(manager.showsStaleEntryHelp, "Nobody asked yet")

        clock += 60
        manager.refresh()
        XCTAssertFalse(manager.showsStaleEntryHelp, "Time alone is not waiting")

        manager.request()
        clock += 9
        manager.refresh()
        XCTAssertFalse(manager.showsStaleEntryHelp)

        clock += 1
        manager.refresh()
        XCTAssertTrue(manager.showsStaleEntryHelp)
    }

    func testHelpGoesAwayWhenAccessArrives() {
        let manager = manager(.systemPrompt)
        manager.request()
        clock += 30
        manager.refresh()
        XCTAssertTrue(manager.showsStaleEntryHelp)

        trusted = true
        manager.refresh()
        XCTAssertFalse(manager.showsStaleEntryHelp)

        // Losing access later starts a new wait, not the old one.
        trusted = false
        clock += 30
        manager.refresh()
        XCTAssertFalse(manager.showsStaleEntryHelp)
    }

    // MARK: Reset and ask again

    func testResetClearsBothEntriesWithoutAShellAndAsksAgain() {
        let manager = manager(.systemPrompt)
        manager.request()
        XCTAssertEqual(prompts, 1)

        XCTAssertTrue(manager.resetAndRequest())
        XCTAssertEqual(tools, [URL(fileURLWithPath: "/usr/bin/tccutil"), URL(fileURLWithPath: "/usr/bin/tccutil")])
        XCTAssertEqual(runs, [["reset", "Accessibility", "com.example.Origami"],
                              ["reset", "Accessibility", "com.kentywang.Origami"]])
        XCTAssertEqual(prompts, 2, "The system is asked again, so this copy is registered and its sheet shown")
        XCTAssertTrue(opened.isEmpty, "Asked afresh; the list is not merely reopened")
        XCTAssertFalse(manager.resetFailed)
    }

    func testResetInTheManualFlowAlsoOpensSettings() {
        let manager = manager(.manualSteps)
        manager.resetAndRequest()
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(opened.count, 1)
    }

    func testAFailedResetIsReportedAndStillAsksAgain() {
        failingRuns = [0]
        let manager = manager(.systemPrompt)
        manager.request()
        XCTAssertFalse(manager.resetAndRequest())
        XCTAssertTrue(manager.resetFailed)
        XCTAssertEqual(prompts, 2)

        // A later reset that works clears the message.
        failingRuns = []
        XCTAssertTrue(manager.resetAndRequest())
        XCTAssertFalse(manager.resetFailed)
    }

    func testAMissingLegacyEntryIsNotAFailure() {
        failingRuns = [1]
        let manager = manager(.systemPrompt)
        XCTAssertTrue(manager.resetAndRequest())
        XCTAssertFalse(manager.resetFailed)
    }

    func testWithoutABundleIdentifierNothingIsReset() {
        bundleIdentifier = nil
        let manager = manager(.systemPrompt)
        XCTAssertFalse(manager.resetAndRequest())
        XCTAssertTrue(runs.isEmpty, "A reset without an identifier would reset every app")
        XCTAssertTrue(manager.resetFailed)
        XCTAssertEqual(prompts, 1)
    }

    func testResetDoesNothingToTheSystemOnceTrustedExceptTheReset() {
        let manager = manager(.systemPrompt)
        trusted = true
        manager.resetAndRequest()
        XCTAssertEqual(prompts, 0)
    }

    func testRelaunchIsHandedToTheSystem() {
        let manager = manager(.systemPrompt)
        manager.relaunch(resumingAt: .onboardingFirstRun)
        manager.relaunch(resumingAt: .settings)
        XCTAssertEqual(relaunches, [["-OrigamiResume", "onboarding-first"], ["-OrigamiResume", "settings"]])
    }

    func testSystemPromptFlowIsUnchanged() {
        let manager = manager(.systemPrompt)
        XCTAssertEqual(manager.flow, .systemPrompt)

        // First click: the system's own sheet, which leads to the pane.
        manager.request()
        XCTAssertEqual(prompts, 1)
        XCTAssertTrue(opened.isEmpty)

        // Second click: the sheet only shows once, so open the pane.
        manager.request()
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.absoluteString,
                       "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func testManualFlowRegistersOnceAndOpensSettingsEveryTime() {
        let manager = manager(.manualSteps)

        manager.request()
        XCTAssertEqual(prompts, 1, "Still asked once, so Origami is listed as recently requested")
        XCTAssertEqual(opened.count, 1, "No system sheet to lead the way, so Settings opens at once")

        manager.request()
        manager.request()
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(opened.count, 3)
    }

    func testNothingHappensOnceAccessIsGranted() {
        for flow in [PermissionFlow.systemPrompt, .manualSteps] {
            let manager = manager(flow)
            trusted = true
            manager.request()
            XCTAssertTrue(manager.isTrusted)
            XCTAssertEqual(prompts, 0)
            XCTAssertTrue(opened.isEmpty)
        }
    }

    func testSecondLinkIsTriedWhenTheFirstIsRefused() {
        acceptsLinks = false
        let manager = manager(.manualSteps)
        manager.openSystemSettings()
        XCTAssertEqual(opened.count, 2)
        XCTAssertNotEqual(opened[0], opened[1])
    }

    func testRevealShowsTheAppItself() {
        let manager = manager(.manualSteps)
        manager.revealInFinder()
        XCTAssertEqual(revealed, [Bundle.main.bundleURL])
    }

    func testGrantIsNoticedInBothFlows() {
        for flow in [PermissionFlow.systemPrompt, .manualSteps] {
            trusted = false
            let manager = manager(flow)
            XCTAssertFalse(manager.isTrusted)
            trusted = true
            manager.refresh()
            XCTAssertTrue(manager.isTrusted, "\(flow)")
        }
    }
}

final class AccessibilityTrustTests: XCTestCase {
    func testOnlyAnAnsweredCallProvesTrust() {
        XCTAssertTrue(AccessibilityTrust.provesTrust(.success))
        XCTAssertTrue(AccessibilityTrust.provesTrust(.noValue))

        for refusal in [AXError.apiDisabled, .cannotComplete, .notImplemented, .failure,
                        .illegalArgument, .invalidUIElement, .attributeUnsupported,
                        .notificationUnsupported, .actionUnsupported] {
            XCTAssertFalse(AccessibilityTrust.provesTrust(refusal), "\(refusal.rawValue)")
        }
    }

    func testTheProbeIsSkippedWhenTheProcessIsAlreadyTrusted() {
        var probes = 0
        XCTAssertTrue(AccessibilityTrust.isTrusted(processTrusted: true) {
            probes += 1
            return .apiDisabled
        })
        XCTAssertEqual(probes, 0)
    }

    func testARelaunchPointSurvivesTheTripThroughLaunchArguments() {
        for point in [RelaunchPoint.onboardingFirstRun, .onboarding, .settings] {
            XCTAssertEqual(point.arguments.count, 2)
            XCTAssertEqual(point.arguments[0], "-" + RelaunchPoint.argumentName)
            XCTAssertEqual(RelaunchPoint(argument: point.arguments[1]), point)
        }
        XCTAssertNil(RelaunchPoint(argument: nil))
        XCTAssertNil(RelaunchPoint(argument: "YES"))
    }

    func testOnboardingResumesAtThePermissionStepAfterARestart() {
        // Still no access: straight back to the step the user was on.
        XCTAssertEqual(OnboardingModel.steps(trusted: false, firstRun: true, resuming: true),
                       [.permission, .ready])
        XCTAssertEqual(OnboardingModel.steps(trusted: false, firstRun: false, resuming: true),
                       [.permission])
        // The restart was all it took: finish the walkthrough.
        XCTAssertEqual(OnboardingModel.steps(trusted: true, firstRun: true, resuming: true), [.ready])
        XCTAssertEqual(OnboardingModel.steps(trusted: true, firstRun: false, resuming: true), [])
        // An ordinary showing is unchanged.
        XCTAssertEqual(OnboardingModel.steps(trusted: false, firstRun: true, resuming: false),
                       [.practice, .permission, .ready])
        XCTAssertEqual(OnboardingModel.steps(trusted: true, firstRun: true, resuming: false),
                       [.practice, .ready])
        XCTAssertEqual(OnboardingModel.steps(trusted: true, firstRun: false, resuming: false), [.practice])
    }

    func testTheProbeIsNeverSentToOrigamiItself() {
        // An app's calls about itself are answered without permission, so a
        // probe of the focused app while Origami is focused proves nothing.
        let dock = (bundleIdentifier: Optional("com.apple.dock"), pid: pid_t(11))
        let finder = (bundleIdentifier: Optional("com.apple.finder"), pid: pid_t(12))
        let own = (bundleIdentifier: Optional("com.kentywang.Origami"), pid: pid_t(13))
        XCTAssertEqual(AccessibilityTrust.probeTarget(running: [own, finder, dock], ownPID: 13), 11)
        XCTAssertEqual(AccessibilityTrust.probeTarget(running: [own, finder], ownPID: 13), 12)
        XCTAssertNil(AccessibilityTrust.probeTarget(running: [own], ownPID: 13))
        XCTAssertNil(AccessibilityTrust.probeTarget(running: [dock], ownPID: 11))
    }

    func testAWorkingCallCountsWhenTheProcessCheckSaysNo() {
        XCTAssertTrue(AccessibilityTrust.isTrusted(processTrusted: false) { .success })
        XCTAssertTrue(AccessibilityTrust.isTrusted(processTrusted: false) { .noValue })
        XCTAssertFalse(AccessibilityTrust.isTrusted(processTrusted: false) { .apiDisabled })
        XCTAssertFalse(AccessibilityTrust.isTrusted(processTrusted: false) { .cannotComplete })
    }
}

final class PermissionTroubleshootingTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 500)

    func testHelpNeedsAWaitOfTenSecondsWithoutAccess() {
        XCTAssertEqual(PermissionTroubleshooting.helpDelay, 10)
        XCTAssertFalse(PermissionTroubleshooting.showsHelp(isTrusted: false, waitingSince: nil,
                                                           now: start.addingTimeInterval(100)))
        XCTAssertFalse(PermissionTroubleshooting.showsHelp(isTrusted: false, waitingSince: start,
                                                           now: start.addingTimeInterval(9.9)))
        XCTAssertTrue(PermissionTroubleshooting.showsHelp(isTrusted: false, waitingSince: start,
                                                          now: start.addingTimeInterval(10)))
        XCTAssertFalse(PermissionTroubleshooting.showsHelp(isTrusted: true, waitingSince: start,
                                                           now: start.addingTimeInterval(100)))
    }

    func testResetCommandsCoverThisAppAndTheOriginalOne() {
        XCTAssertEqual(PermissionTroubleshooting.legacyBundleIdentifier, "com.kentywang.Origami")
        XCTAssertEqual(PermissionTroubleshooting.resetTool.path, "/usr/bin/tccutil")
        XCTAssertEqual(PermissionTroubleshooting.resetCommands(bundleIdentifier: "io.github.example.Origami"),
                       [["reset", "Accessibility", "io.github.example.Origami"],
                        ["reset", "Accessibility", "com.kentywang.Origami"]])
    }

    func testTheLegacyIdentifierIsNotResetTwice() {
        XCTAssertEqual(PermissionTroubleshooting.resetCommands(bundleIdentifier: "com.kentywang.Origami"),
                       [["reset", "Accessibility", "com.kentywang.Origami"]])
    }

    func testNoCommandWithoutAUsableIdentifier() {
        // "tccutil reset Accessibility" with no identifier resets every app.
        for bad in [nil, "", " ", "com.example.Origami; rm -rf", "com.example/Origami", "com example"] as [String?] {
            XCTAssertEqual(PermissionTroubleshooting.resetCommands(bundleIdentifier: bad), [],
                           String(describing: bad))
        }
    }

    func testEveryCommandNamesTheServiceAndOneIdentifier() {
        for command in PermissionTroubleshooting.resetCommands(bundleIdentifier: Bundle.main.bundleIdentifier) {
            XCTAssertEqual(command.count, 3)
            XCTAssertEqual(Array(command.prefix(2)), ["reset", "Accessibility"])
        }
    }
}

final class ModifierChoiceTests: XCTestCase {
    func testAPresetIsOfferedOnce() {
        for preset in ModifierCombo.presets {
            XCTAssertEqual(ModifierCombo.choices(including: preset), ModifierCombo.presets)
        }
    }

    func testACustomComboLeadsTheListSoItCanBeShownSelected() {
        let custom: ModifierCombo = [.shift, .command]
        XCTAssertFalse(ModifierCombo.presets.contains(custom))
        XCTAssertEqual(ModifierCombo.choices(including: custom), [custom] + ModifierCombo.presets)
    }

    func testEveryChoiceHasAtLeastTwoKeys() {
        for combo in ModifierCombo.choices(including: .default) {
            XCTAssertGreaterThanOrEqual(combo.rawValue.nonzeroBitCount, 2)
        }
    }
}
