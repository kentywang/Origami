// SPDX-License-Identifier: GPL-3.0-or-later
//
// What the user sees of crash reports: a calm banner after a crash, drawn
// and presented like the update banner, and the actions behind it and
// behind Settings › General › Diagnostics. Every action here starts with a
// click, and none of them sends anything: "Report" opens a GitHub form in
// the browser, where the user reads, edits and submits it themselves.

import AppKit
import Combine
import SwiftUI

/// What the crash banner says and offers. Separate from the view so the
/// wording can be tested.
struct CrashBannerContent: Equatable {
    enum Action: Equatable {
        /// Close the banner and the menu row.
        case dismiss
        /// Open the report file.
        case viewReport
        /// Start a bug report on GitHub.
        case report
    }

    let title: String
    let detail: String
    /// In reading order; the last is the default button.
    let actions: [Action]

    static let title = String(localized: "Origami quit unexpectedly last time")

    init() {
        title = CrashBannerContent.title
        detail = String(localized: "A crash report was saved on this Mac. Nothing is sent unless you report it yourself.")
        actions = [.dismiss, .viewReport, .report]
    }

    static func label(_ action: Action) -> String {
        switch action {
        case .dismiss: return String(localized: "Dismiss")
        case .viewReport: return String(localized: "View Report")
        case .report: return String(localized: "Report on GitHub…")
        }
    }
}

final class CrashBannerController {
    private let env: UIEnvironment
    private let presenter = BannerPresenter()
    /// The frame to sit under: the update banner when it is showing,
    /// otherwise the menu bar icon.
    var anchor: () -> NSRect? {
        get { presenter.anchor }
        set { presenter.anchor = newValue }
    }

    private var cancellables = Set<AnyCancellable>()

    init(env: UIEnvironment) {
        self.env = env
        env.crashReports.$bannerRequests
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.show() }
            .store(in: &cancellables)
        env.crashReports.$notice
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notice in
                if notice.pending == nil { self?.presenter.hide() }
            }
            .store(in: &cancellables)
    }

    private func show() {
        guard env.crashReports.notice.pending != nil else { return }
        let content = CrashBannerContent()
        let card = BannerCard(title: content.title,
                              detail: content.detail,
                              buttons: content.actions.map { action in
                                  BannerCard.Choice(title: CrashBannerContent.label(action)) { [weak self] in
                                      self?.perform(action)
                                  }
                              })
        presenter.show(card, title: content.title)
    }

    private func perform(_ action: CrashBannerContent.Action) {
        switch action {
        case .dismiss:
            env.crashReports.dismiss()
        case .viewReport:
            // The row in the menu stays: the user may want to report it
            // after reading it.
            presenter.hide()
            if let url = env.crashReports.pendingReport {
                NSWorkspace.shared.open(url)
            }
        case .report:
            presenter.hide()
            let report = env.crashReports.pendingReport
            if DiagnosticsActions.reportProblem(env: env, report: report, crashed: true) {
                env.crashReports.dismiss()
            }
        }
    }
}

/// The actions of Settings › General › Diagnostics and of the banner.
enum DiagnosticsActions {
    static func summary(env: UIEnvironment) -> DiagnosticsSummary {
        DiagnosticsSummary(
            version: AppInfo.version,
            build: AppInfo.build,
            system: SystemFacts.system,
            model: SystemFacts.model,
            architecture: SystemFacts.architecture,
            accessibilityAccess: env.permissions.isTrusted,
            trackpad: env.state.hasTrackpad,
            displays: NSScreen.screens.count,
            crashReports: env.crashReports.reportCount,
            settings: DiagnosticsSummary.Settings(
                env.settings,
                openAtLogin: env.loginItem.isEnabled,
                updatesAutomatically: env.actions.canCheckForUpdates ? env.actions.updatesAutomatically : nil))
    }

    /// Puts the summary and the breadcrumbs on the clipboard.
    static func copyDiagnostics(env: UIEnvironment) {
        Diagnostics.breadcrumbs.flush()
        let text = summary(env: env).fullText(breadcrumbs: Diagnostics.breadcrumbs.lines)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Selects the newest report in Finder, or opens the folder when there
    /// is none yet.
    static func showInFinder(env: UIEnvironment) {
        if let newest = env.crashReports.newestReport {
            NSWorkspace.shared.activateFileViewerSelecting([newest])
            return
        }
        let folder = env.crashReports.store.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// Explains what is about to happen and, if the user goes on, opens a
    /// new issue on GitHub with the short summary filled in and shows
    /// `report` in Finder so it can be dragged in. Answers whether the user
    /// went on. Nothing is sent from here: the issue exists only once the
    /// user submits the form in their browser.
    @discardableResult
    static func reportProblem(env: UIEnvironment, report: URL?, crashed: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Report a problem on GitHub?")
        var text = String(localized: "Your browser will open a new issue with a short summary of your setup already filled in. You can read and change it there, and nothing is sent until you submit it.")
        if report != nil {
            text += "\n\n" + String(localized: "Origami will also show the crash report in Finder. Drag it into the issue if you are happy to share it.")
        }
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        if let report {
            NSWorkspace.shared.activateFileViewerSelecting([report])
        }
        if let url = ProblemReportLink.url(summary: summary(env: env), crashed: crashed, hasReportFile: report != nil) {
            NSWorkspace.shared.open(url)
        }
        return true
    }
}

/// Settings › General › Diagnostics.
struct DiagnosticsSection: View {
    let env: UIEnvironment
    @ObservedObject var crashReports: CrashReportCenter
    let help: SettingHelp
    let modifiers: ModifierCombo

    @State private var copied = false

    /// What the section adds to the height of the General pane.
    static let height: CGFloat = 152

    var body: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("Crash reports: \(crashReports.reportCount)")
                        SettingHelpButton(help: help, modifiers: modifiers)
                    }
                    Text("Kept on this Mac only. Nothing is sent unless you report a problem yourself.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(action: { DiagnosticsActions.showInFinder(env: env) }) {
                    Text("Show in Finder")
                }
            }
            HStack {
                Button(action: { copy() }) {
                    if copied {
                        Text("Copied")
                    } else {
                        Text("Copy Diagnostics")
                    }
                }
                Button(action: { report() }) {
                    Text("Report a Problem…")
                }
                Spacer()
                Button(action: { crashReports.deleteAll() }) {
                    Text("Delete All")
                }
            }
            .lineLimit(1)
        } header: {
            Text("Diagnostics")
        }
    }

    private func copy() {
        DiagnosticsActions.copyDiagnostics(env: env)
        copied = true
        Announcer.say(String(localized: "Copied"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    private func report() {
        let report = crashReports.pendingReport ?? crashReports.newestReport
        if DiagnosticsActions.reportProblem(env: env, report: report, crashed: crashReports.notice.pending != nil),
           crashReports.notice.pending != nil {
            crashReports.dismiss()
        }
    }
}
