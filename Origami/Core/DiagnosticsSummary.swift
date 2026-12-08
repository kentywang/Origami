// SPDX-License-Identifier: GPL-3.0-or-later
//
// The text behind "Copy Diagnostics" and the link behind "Report a
// Problem…". Both are made from a fixed set of fields. The summary has no
// field for the ignored apps or the names of size presets, only for how
// many there are, so neither can end up in a bug report.

import Foundation

/// What a maintainer needs to know about the Mac and the settings.
struct DiagnosticsSummary: Equatable {
    /// The settings that change how Origami behaves.
    struct Settings: Equatable {
        var keys: String
        var moveSpeed: Double
        var resizeSpeed: Double
        var bringToFront: Bool
        var indicator: String
        var haptics: Bool
        var snapToEdges: Bool
        var singleAxisResize: Bool
        var swipes: Bool
        var mouse: Bool
        var paused: Bool
        var openAtLogin: Bool
        /// `nil` in a build with no update feed.
        var updatesAutomatically: Bool?
        /// How many apps are ignored. Which ones is nobody's business.
        var ignoredApps: Int
        /// How many size presets there are. Their names are the user's.
        var sizePresets: Int
    }

    var version: String
    var build: String
    /// Such as "15.2 (24C101)".
    var system: String
    /// The model identifier, such as "Mac15,6".
    var model: String
    /// "arm64" or "x86_64".
    var architecture: String
    var accessibilityAccess: Bool
    var trackpad: Bool
    var displays: Int
    var crashReports: Int
    var settings: Settings

    /// The short form: no breadcrumbs. This is what is put in a new issue.
    var lines: [String] {
        func flag(_ value: Bool) -> String { value ? "on" : "off" }
        func speed(_ value: Double) -> String {
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var lines = [
            "Origami \(version) (\(build))",
            "macOS \(system)",
            "Mac \(model), \(architecture)",
            "Accessibility access: \(flag(accessibilityAccess))",
            "Trackpad: \(trackpad ? "yes" : "no"), displays: \(displays)",
            "Crash reports kept: \(crashReports)",
            "Keys: \(settings.keys)",
            "Speed: move \(speed(settings.moveSpeed)), resize \(speed(settings.resizeSpeed))",
            "Bring to front: \(flag(settings.bringToFront)), indicator: \(settings.indicator), haptics: \(flag(settings.haptics))",
            "Snap to edges: \(flag(settings.snapToEdges)), one direction: \(flag(settings.singleAxisResize)), swipes: \(flag(settings.swipes)), mouse: \(flag(settings.mouse))",
            "Paused: \(flag(settings.paused)), open at login: \(flag(settings.openAtLogin))",
        ]
        if let automatic = settings.updatesAutomatically {
            lines.append("Update automatically: \(flag(automatic))")
        }
        lines.append("Ignored apps: \(settings.ignoredApps), size presets: \(settings.sizePresets)")
        return lines
    }

    var shortText: String {
        lines.joined(separator: "\n")
    }

    /// The long form, for the clipboard: the summary and the breadcrumbs.
    func fullText(breadcrumbs: [String]) -> String {
        var text = shortText + "\n\nRecent events (newest last):\n"
        text += breadcrumbs.isEmpty ? "(none)" : breadcrumbs.joined(separator: "\n")
        return text + "\n"
    }
}

extension ModifierCombo {
    /// The keys by name, for a report: "option+command".
    var diagnosticName: String {
        var parts: [String] = []
        if contains(.function) { parts.append("fn") }
        if contains(.control) { parts.append("control") }
        if contains(.option) { parts.append("option") }
        if contains(.shift) { parts.append("shift") }
        if contains(.command) { parts.append("command") }
        return parts.isEmpty ? "none" : parts.joined(separator: "+")
    }
}

extension DiagnosticsSummary.Settings {
    init(_ settings: AppSettings, openAtLogin: Bool, updatesAutomatically: Bool?) {
        self.init(keys: settings.modifiers.diagnosticName,
                  moveSpeed: settings.moveSensitivity,
                  resizeSpeed: settings.resizeSensitivity,
                  bringToFront: settings.bringToFront,
                  indicator: settings.hudStyle.rawValue,
                  haptics: settings.hapticFeedback,
                  snapToEdges: settings.snapToEdges,
                  singleAxisResize: settings.singleAxisResize,
                  swipes: settings.threeFingerSwipes,
                  mouse: settings.mouseFallback,
                  paused: settings.isPaused,
                  openAtLogin: openAtLogin,
                  updatesAutomatically: updatesAutomatically,
                  ignoredApps: settings.excludedBundleIDs.count,
                  sizePresets: settings.sizePresets.count)
    }
}

/// The link that opens a new bug report on GitHub with the summary filled
/// in. Opening it sends nothing: GitHub shows the form, the user reads and
/// edits it, and only their own "Submit" creates the issue.
enum ProblemReportLink {
    static let newIssue = "https://github.com/kentywang/Origami/issues/new"
    static let template = "bug_report.yml"
    /// Browsers and GitHub accept longer, but not by much.
    static let maximumLength = 6000
    /// The `id` of the field of the issue form that takes the summary.
    static let diagnosticsField = "diagnostics"

    /// - Parameters:
    ///   - crashed: the report is about a crash, which the title then says.
    ///   - hasReportFile: a report file is being shown in Finder; the form
    ///     then asks for it.
    static func url(summary: DiagnosticsSummary,
                    crashed: Bool,
                    hasReportFile: Bool = false,
                    maximumLength: Int = ProblemReportLink.maximumLength) -> URL? {
        var fixed: [(String, String)] = [
            ("template", template),
            ("title", crashed ? "Bug: Origami quit unexpectedly" : "Bug: "),
            ("origami-version", summary.build.isEmpty ? summary.version : "\(summary.version) (\(summary.build))"),
            ("macos-version", summary.system),
        ]
        switch summary.architecture {
        case "arm64": fixed.append(("architecture", "Apple silicon"))
        case "x86_64": fixed.append(("architecture", "Intel"))
        default: break
        }

        var lines = summary.lines
        if hasReportFile {
            lines.append("")
            lines.append("A crash report file was shown in Finder. Drag it into this box if you are happy to share it.")
        }
        var truncated = false
        while true {
            var items = fixed
            if !lines.isEmpty {
                items.append((diagnosticsField, (lines + (truncated ? ["…"] : [])).joined(separator: "\n")))
            }
            let text = newIssue + "?" + query(items)
            if text.count <= maximumLength || lines.isEmpty {
                // Even the fixed part can be too long for a tiny limit;
                // then there is no link rather than a broken one.
                return text.count <= maximumLength ? URL(string: text) : nil
            }
            lines.removeLast()
            truncated = true
        }
    }

    /// Everything but letters, digits and `-._~` is escaped. `URLComponents`
    /// would leave "+" alone, and GitHub reads that as a space.
    static func query(_ items: [(String, String)]) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return items.map { name, value in
            let escapedName = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            let escapedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(escapedName)=\(escapedValue)"
        }
        .joined(separator: "&")
    }
}

/// The text written to disk when an Objective-C exception is not caught.
enum ExceptionReport {
    static func text(name: String,
                     reason: String?,
                     callStack: [String],
                     version: String,
                     build: String,
                     system: String,
                     date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        var lines = [
            "Origami \(version) (\(build)), macOS \(system)",
            "Date: \(formatter.string(from: date))",
            "Uncaught exception: \(name)",
            "Reason: \(reason ?? "(none)")",
            "",
            "Call stack:",
        ]
        lines.append(contentsOf: callStack)
        return lines.joined(separator: "\n") + "\n"
    }
}
