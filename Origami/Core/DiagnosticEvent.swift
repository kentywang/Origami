// SPDX-License-Identifier: GPL-3.0-or-later
//
// What Origami may write down about itself: a closed list of events, and
// the rolling list of the last few of them ("breadcrumbs") that helps to
// explain a crash.
//
// Privacy is enforced by the types, not by care at the call sites. An event
// carries only switches, numbers and values from short fixed lists; there
// is no case that takes free text, a point or a rectangle. So a window
// title, an app's name, typed text or a finger position cannot be logged
// through `Diagnostics.log`: there is nowhere to put one. The single kind
// of text an event accepts is a version number (`DiagnosticVersion`), which
// refuses anything that is not shaped like one.

import Foundation

/// The `os.Logger` categories, and the tag of each breadcrumb line.
enum DiagnosticCategory: String, CaseIterable {
    case app, input, windows, permissions, updates
}

/// A version or build number, such as "2.1.2" or "2.2.0-rc.1". Anything
/// else (spaces, slashes, a sentence, more than 24 characters) becomes
/// "redacted".
struct DiagnosticVersion: Equatable {
    static let redacted = "redacted"
    static let maximumLength = 24

    let text: String

    init(_ raw: String) {
        let pattern = "^[0-9][A-Za-z0-9.+-]{0,\(DiagnosticVersion.maximumLength - 1)}\\z"
        text = raw.range(of: pattern, options: .regularExpression) != nil ? raw : DiagnosticVersion.redacted
    }
}

/// Everything that can be logged.
enum DiagnosticEvent: Equatable {
    /// What Origami was doing with a window when the Accessibility API let
    /// it down.
    enum WindowOperation: String, CaseIterable {
        case find, move, resize, snap, exactSize
    }

    enum PermissionAction: String, CaseIterable {
        case requested, reset, resetFailed, relaunch
    }

    enum UpdateStage: String, CaseIterable {
        case found, offered, ready, launchedUpdated, cycleFinished, sessionEnded, acknowledged
    }

    case launched(version: DiagnosticVersion, build: DiagnosticVersion)
    case terminating
    case paused(Bool)
    case trackpadAvailable(Bool)
    /// The modifier keys are held (or no longer).
    case armed(Bool)
    /// A gesture took hold of a window. The kind only: not where, not which.
    case gestureBegan(GestureKind)
    case gestureEnded
    case swipe(SwipeDirection)
    /// No usable window, or the window stopped answering.
    case windowUnavailable(WindowOperation)
    /// An Accessibility call failed. `code` is the `AXError` number.
    case accessibilityError(WindowOperation, code: Int32)
    case accessibilityTrusted(Bool)
    case permission(PermissionAction)
    case update(UpdateStage, version: DiagnosticVersion?)
    /// New crash reports were found at launch.
    case crashReportsFound(Int)
    /// MetricKit delivered a payload, which was stored.
    case diagnosticPayloadStored(crashes: Int, hangs: Int)
    case uncaughtException

    var category: DiagnosticCategory {
        switch self {
        case .launched, .terminating, .paused, .crashReportsFound, .diagnosticPayloadStored, .uncaughtException:
            return .app
        case .trackpadAvailable, .armed, .gestureBegan, .gestureEnded, .swipe:
            return .input
        case .windowUnavailable, .accessibilityError:
            return .windows
        case .accessibilityTrusted, .permission:
            return .permissions
        case .update:
            return .updates
        }
    }

    /// The text of the event. Built here from fixed words, so it never
    /// holds anything but letters, digits, spaces and `=._+-`.
    var message: String {
        func flag(_ value: Bool) -> String { value ? "1" : "0" }
        switch self {
        case .launched(let version, let build):
            return "launched version=\(version.text) build=\(build.text)"
        case .terminating:
            return "terminating"
        case .paused(let paused):
            return "paused=\(flag(paused))"
        case .trackpadAvailable(let available):
            return "trackpad=\(flag(available))"
        case .armed(let armed):
            return "armed=\(flag(armed))"
        case .gestureBegan(let kind):
            return "gesture began kind=\(kind.rawValue)"
        case .gestureEnded:
            return "gesture ended"
        case .swipe(let direction):
            return "swipe direction=\(direction.rawValue)"
        case .windowUnavailable(let operation):
            return "window unavailable op=\(operation.rawValue)"
        case .accessibilityError(let operation, let code):
            return "ax error op=\(operation.rawValue) code=\(code)"
        case .accessibilityTrusted(let trusted):
            return "trusted=\(flag(trusted))"
        case .permission(let action):
            return "permission \(action.rawValue)"
        case .update(let stage, let version):
            return "update \(stage.rawValue)" + (version.map { " version=\($0.text)" } ?? "")
        case .crashReportsFound(let count):
            return "crash reports found count=\(count)"
        case .diagnosticPayloadStored(let crashes, let hangs):
            return "diagnostic payload stored crashes=\(crashes) hangs=\(hangs)"
        case .uncaughtException:
            return "uncaught exception"
        }
    }
}

/// One line of the breadcrumb list. Made from an event, or read back from
/// a line this type wrote; never from arbitrary text.
struct Breadcrumb: Equatable {
    let date: Date
    let category: DiagnosticCategory
    let message: String
    /// How many times in a row the event happened.
    var count: Int

    init(date: Date, event: DiagnosticEvent) {
        // Whole seconds, which is all a line records.
        self.date = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        category = event.category
        message = event.message
        count = 1
    }

    /// "2026-12-07T10:11:12Z [input] gesture began kind=move", with " x3"
    /// at the end when it repeated.
    var line: String {
        let stamp = Breadcrumb.formatter.string(from: date)
        return "\(stamp) [\(category.rawValue)] \(message)" + (count > 1 ? " x\(count)" : "")
    }

    /// Reads a line written by `line`. A line with anything else in it (the
    /// file was edited, or damaged) is refused, so nothing that this type
    /// could not have written is ever passed on.
    init?(line: String) {
        let pattern = "^(\\S{20}) \\[([a-z]+)\\] ([A-Za-z0-9=._+-]+(?: [A-Za-z0-9=._+-]+)*?)(?: x([0-9]{1,9}))?$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let text = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: text.length)),
              let date = Breadcrumb.formatter.date(from: text.substring(with: match.range(at: 1))),
              let category = DiagnosticCategory(rawValue: text.substring(with: match.range(at: 2))) else { return nil }
        self.date = date
        self.category = category
        self.message = text.substring(with: match.range(at: 3))
        if match.range(at: 4).location != NSNotFound {
            self.count = max(1, Int(text.substring(with: match.range(at: 4))) ?? 1)
        } else {
            self.count = 1
        }
    }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

/// The last `capacity` breadcrumbs. Older ones fall off the front.
struct BreadcrumbBuffer: Equatable {
    static let defaultCapacity = 200

    let capacity: Int
    private(set) var entries: [Breadcrumb] = []

    init(capacity: Int = BreadcrumbBuffer.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    /// Reads a saved list, keeping its last `capacity` valid lines.
    init(capacity: Int = BreadcrumbBuffer.defaultCapacity, text: String) {
        self.init(capacity: capacity)
        let read = text.split(whereSeparator: \.isNewline).compactMap { Breadcrumb(line: String($0)) }
        entries = Array(read.suffix(self.capacity))
    }

    /// Adds an event. The same event straight after itself is counted on
    /// the line already there, so a failure that repeats sixty times a
    /// second does not push everything else out. Answers whether a line
    /// was added.
    @discardableResult
    mutating func record(_ event: DiagnosticEvent, at date: Date) -> Bool {
        let crumb = Breadcrumb(date: date, event: event)
        if let last = entries.last, last.category == crumb.category, last.message == crumb.message {
            entries[entries.count - 1].count += 1
            return false
        }
        entries.append(crumb)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        return true
    }

    mutating func removeAll() {
        entries.removeAll()
    }

    var lines: [String] {
        entries.map(\.line)
    }

    /// The form kept on disk.
    var text: String {
        lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }
}
