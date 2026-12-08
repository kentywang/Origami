// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import SwiftUI

enum OnboardingStep: Hashable {
    case practice
    case permission
    case ready
}

/// State machine behind the onboarding window. One instance per showing.
final class OnboardingModel: ObservableObject {
    @Published private(set) var steps: [OnboardingStep]
    @Published private(set) var index = 0
    @Published private(set) var isWaiting = false
    @Published private(set) var granted = false
    @Published private(set) var skippedPermission = false
    @Published private(set) var hasTrackpad: Bool
    @Published var openAtLogin: Bool

    let env: UIEnvironment
    let practice: PracticeModel
    /// `false` when reopened from the menu ("How It Works").
    let isFirstRun: Bool

    /// Called when the flow is complete. The argument asks for Settings to open.
    var onFinish: ((Bool) -> Void)?
    /// Called when the window should park itself beside System Settings (or come back).
    var onWaitingChanged: ((Bool) -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var isTornDown = false

    /// - Parameter resume: set when this copy of Origami was opened by
    ///   "Restart Origami" on the permission step. The walkthrough then
    ///   starts at that step, not at the practice sheet again.
    init(env: UIEnvironment, resume: RelaunchPoint? = nil) {
        self.env = env
        self.practice = PracticeModel(state: env.state)
        // The copy that was quit may already have recorded the walkthrough
        // as seen, so after a restart the answer comes from the restart.
        let firstRun = resume.map { $0 == .onboardingFirstRun } ?? !env.settings.hasCompletedOnboarding
        self.isFirstRun = firstRun
        self.hasTrackpad = env.state.hasTrackpad

        let list = OnboardingModel.steps(trusted: env.permissions.isTrusted,
                                         firstRun: firstRun,
                                         resuming: resume != nil)
        // Never empty: the caller does not open the window for no steps.
        self.steps = list.isEmpty ? [.practice] : list

        self.openAtLogin = firstRun ? true : env.loginItem.isEnabled
    }

    /// The steps of one showing. After a restart from the permission step
    /// the practice step is not repeated; an empty list means there is
    /// nothing left to show.
    static func steps(trusted: Bool, firstRun: Bool, resuming: Bool) -> [OnboardingStep] {
        var list: [OnboardingStep] = resuming ? [] : [.practice]
        if !trusted { list.append(.permission) }
        if firstRun { list.append(.ready) }
        return list
    }

    var step: OnboardingStep {
        steps[min(index, steps.count - 1)]
    }

    var isLastStep: Bool {
        index >= steps.count - 1
    }

    /// On this macOS the user adds Origami to the list by hand, so the
    /// permission step shows numbered instructions (see `PermissionFlow`).
    var usesManualSteps: Bool {
        env.permissions.flow == .manualSteps
    }

    // MARK: Lifecycle

    func start() {
        env.permissions.$isTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                if trusted { self?.accessGranted() }
            }
            .store(in: &cancellables)

        env.state.$hasTrackpad
            .removeDuplicates()
            .sink { [weak self] available in
                guard let self else { return }
                if self.hasTrackpad != available { self.hasTrackpad = available }
            }
            .store(in: &cancellables)

        syncPractice()
    }

    /// Called when the window goes away for any reason.
    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        cancellables.removeAll()
        practice.setPracticing(false)
        practice.stop()
        if isWaiting {
            isWaiting = false
        }
        // Closing early counts as "Not now": onboarding is never shown twice.
        if !env.settings.hasCompletedOnboarding {
            env.settings.hasCompletedOnboarding = true
        }
    }

    // MARK: Actions

    func primaryAction() {
        switch step {
        case .practice:
            advance()
        case .permission:
            requestAccess()
        case .ready:
            finish(openSettings: false)
        }
    }

    func notNow() {
        guard step == .permission, !granted else { return }
        skippedPermission = true
        setWaiting(false)
        advance()
    }

    func openSettings() {
        finish(openSettings: true)
    }

    /// Shows the app in Finder so it can be dragged into System Settings.
    func revealInFinder() {
        guard step == .permission, !granted else { return }
        env.permissions.startMonitoring()
        env.permissions.revealInFinder()
    }

    /// The pictured row in the permission step. It does what the primary
    /// button does, and stays live while waiting, so System Settings can be
    /// opened again after it was closed.
    func openAccessibilityList() {
        guard step == .permission else { return }
        requestAccess(evenWhileWaiting: true)
    }

    /// "Reset and Ask Again" in the help shown after a long wait.
    func resetAndAskAgain() {
        guard step == .permission, !granted else { return }
        env.permissions.startMonitoring()
        env.permissions.resetAndRequest()
        noteRequested()
    }

    /// "Restart Origami" in the same help. The copy that opens comes back
    /// to this step.
    func restart() {
        guard step == .permission, !granted else { return }
        env.permissions.relaunch(resumingAt: isFirstRun ? .onboardingFirstRun : .onboarding)
    }

    private func requestAccess(evenWhileWaiting: Bool = false) {
        guard !granted else { return }
        // With the manual steps the button stays live while waiting: System
        // Settings may need opening again, and nothing else will open it.
        guard !isWaiting || usesManualSteps || evenWhileWaiting else { return }
        env.permissions.startMonitoring()
        env.permissions.request()
        noteRequested()
    }

    private func noteRequested() {
        if env.permissions.isTrusted {
            accessGranted()
        } else if !isWaiting {
            setWaiting(true)
            Announcer.say(String(localized: "Waiting for Accessibility access"))
        }
    }

    private func accessGranted() {
        guard !isTornDown, !granted else { return }
        skippedPermission = false
        if step == .permission {
            let reduce = OrigamiMotion.systemReduceMotion
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: reduce)) {
                granted = true
            }
            setWaiting(false)
            Announcer.say(String(localized: "Access granted"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, !self.isTornDown, self.step == .permission else { return }
                self.advance()
            }
        } else if let position = steps.firstIndex(of: .permission), position > index {
            // Granted before the step was reached: no need to ask.
            steps.remove(at: position)
        }
    }

    private func setWaiting(_ waiting: Bool) {
        guard isWaiting != waiting else { return }
        withAnimation(OrigamiMotion.fade) {
            isWaiting = waiting
        }
        onWaitingChanged?(waiting)
    }

    private func advance() {
        if isLastStep {
            finish(openSettings: false)
            return
        }
        let reduce = OrigamiMotion.systemReduceMotion
        withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: reduce)) {
            index += 1
        }
        syncPractice()
    }

    private func finish(openSettings: Bool) {
        if isFirstRun, step == .ready, env.loginItem.isEnabled != openAtLogin {
            // A refusal here is not worth interrupting for; Settings shows the real state.
            _ = try? env.loginItem.setEnabled(openAtLogin)
        }
        env.settings.hasCompletedOnboarding = true
        onFinish?(openSettings)
    }

    private func syncPractice() {
        if step == .practice, !isTornDown {
            practice.start()
            practice.setPracticing(true)
        } else {
            practice.setPracticing(false)
            practice.stop()
        }
    }
}
