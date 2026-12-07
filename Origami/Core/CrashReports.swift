// SPDX-License-Identifier: GPL-3.0-or-later
//
// Finding the crash reports macOS wrote for Origami, deciding which of the
// kept ones are too old, and remembering which the user has been told
// about. The folder and the clock are handed in, so all of it can be
// tested without a crash.

import Foundation

/// A report file: one macOS wrote, or one in Origami's own folder.
struct CrashReportFile: Equatable {
    let url: URL
    let modified: Date
    let size: Int

    var name: String { url.lastPathComponent }
}

/// A folder of report files.
protocol CrashReportDirectory {
    func files() -> [CrashReportFile]
    /// The beginning of a file as text, at most `bytes` long.
    func head(of file: CrashReportFile, bytes: Int) -> String?
}

enum CrashReportFinder {
    /// ".ips" since macOS 12; ".crash" from earlier systems.
    static let extensions = ["ips", "crash"]
    /// How much of a report is read to find whose it is. The identifier is
    /// in the first lines.
    static let headLength = 8192
    /// A report larger than this is not one of ours worth keeping.
    static let maximumSize = 5 * 1024 * 1024

    /// Whether a file is named like a report for `processName`:
    /// "Origami-2026-12-07-101112.ips" or "Origami_2026-…_Mac.crash", and
    /// not "OrigamiHelper-….ips".
    static func nameMatches(_ name: String, processName: String) -> Bool {
        guard !processName.isEmpty, name.hasPrefix(processName) else { return false }
        let rest = name.dropFirst(processName.count)
        guard let separator = rest.first, separator == "-" || separator == "_" || separator == "." else {
            return false
        }
        let lowered = name.lowercased()
        return extensions.contains { lowered.hasSuffix("." + $0) }
    }

    /// Whether the beginning of a report names `bundleID` as the app that
    /// crashed: `"bundleID":"…"` in the first line of an .ips file, or an
    /// `Identifier:` line in a .crash file. The match is exact, so the
    /// unit-test bundle and other apps called Origami are left out.
    static func belongs(head: String, bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let id = NSRegularExpression.escapedPattern(for: bundleID)
        let patterns = [
            "\"bundleID\"\\s*:\\s*\"\(id)\"",
            "(?m)^Identifier:\\s+\(id)\\s*$",
        ]
        return patterns.contains { head.range(of: $0, options: .regularExpression) != nil }
    }

    /// The reports in `directory` for this app, written after `since` and
    /// not already in `known`. Newest first.
    static func newReports(in directory: CrashReportDirectory,
                           processName: String,
                           bundleID: String,
                           since: Date,
                           known: Set<String> = []) -> [CrashReportFile] {
        directory.files()
            .filter { file in
                nameMatches(file.name, processName: processName)
                    && file.modified > since
                    && file.size <= maximumSize
                    && !known.contains(file.name)
            }
            .filter { file in
                directory.head(of: file, bytes: headLength).map { belongs(head: $0, bundleID: bundleID) } ?? false
            }
            .sorted(by: newestFirst)
    }

    static func newestFirst(_ a: CrashReportFile, _ b: CrashReportFile) -> Bool {
        a.modified != b.modified ? a.modified > b.modified : a.name > b.name
    }
}

/// How long reports are kept.
enum CrashReportRetention {
    static let maximumCount = 10
    static let maximumAge: TimeInterval = 30 * 24 * 60 * 60

    /// The files to delete: everything older than `maximumAge`, and
    /// whatever is left beyond the newest `maximumCount`.
    static func expired(_ files: [CrashReportFile],
                        now: Date,
                        maximumCount: Int = CrashReportRetention.maximumCount,
                        maximumAge: TimeInterval = CrashReportRetention.maximumAge) -> [CrashReportFile] {
        let sorted = files.sorted(by: CrashReportFinder.newestFirst)
        var kept = 0
        var expired: [CrashReportFile] = []
        for file in sorted {
            if now.timeIntervalSince(file.modified) > maximumAge || kept >= maximumCount {
                expired.append(file)
            } else {
                kept += 1
            }
        }
        return expired
    }
}

/// What the user has been told about crashes: the report the menu row
/// stands for, and the reports whose banner has already been shown.
struct CrashNotice: Equatable {
    /// The file name of the report waiting to be dismissed.
    var pending: String?
    /// File names of the reports already announced.
    var announced: [String] = []

    enum Event: Equatable {
        /// These reports are new in Origami's folder. Newest first.
        case found([String])
        /// The user closed the notice, or went on to report it.
        case dismissed
        /// These are the reports that still exist.
        case existing(Set<String>)
    }

    /// The state after `event`, and whether the banner should come up. A
    /// report is announced once: finding it again changes nothing. The
    /// menu row stays until the user dismisses it.
    static func reduce(_ state: CrashNotice, _ event: Event) -> (state: CrashNotice, showsBanner: Bool) {
        var next = state
        switch event {
        case .found(let names):
            let fresh = names.filter { !state.announced.contains($0) }
            guard let newest = fresh.first else { return (state, false) }
            next.pending = newest
            next.announced.append(contentsOf: fresh)
            return (next, true)
        case .dismissed:
            next.pending = nil
            return (next, false)
        case .existing(let names):
            if let pending = state.pending, !names.contains(pending) { next.pending = nil }
            next.announced = state.announced.filter { names.contains($0) }
            return (next, false)
        }
    }
}
