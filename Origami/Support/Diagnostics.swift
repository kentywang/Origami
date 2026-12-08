// SPDX-License-Identifier: GPL-3.0-or-later
//
// Origami's own log. `Diagnostics.log(.gestureBegan(.move))` writes the
// event to the unified log (Console, subsystem = the bundle identifier)
// and adds it to a short rolling list on disk, which "Copy Diagnostics"
// reads. Nothing here is ever sent anywhere.
//
// What can be logged is the closed list in `DiagnosticEvent`. To log
// something new, add a case there; do not add a way to pass text.

import Foundation
import os

/// Where events go. The app uses `BreadcrumbStore`; tests can pass their own.
protocol DiagnosticsRecording: AnyObject {
    func record(_ event: DiagnosticEvent)
}

enum Diagnostics {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.kentywang.Origami"

    /// `~/Library/Application Support/Origami/Diagnostics`: the breadcrumbs
    /// and, in `Reports`, the crash reports.
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Origami/Diagnostics", isDirectory: true)
    }()

    /// Whether this process is the host of the unit tests. The tests run
    /// inside the app, and what they make the app do (swipes, permission
    /// resets, update events) must not end up in the user's own list.
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// The breadcrumbs of this run and of the end of the one before. Kept in
    /// memory only while the unit tests run.
    static let breadcrumbs = BreadcrumbStore(fileURL: isTestHost ? nil : folder.appendingPathComponent("breadcrumbs.log"))

    private static let loggers: [DiagnosticCategory: Logger] = {
        var loggers: [DiagnosticCategory: Logger] = [:]
        for category in DiagnosticCategory.allCases {
            loggers[category] = Logger(subsystem: subsystem, category: category.rawValue)
        }
        return loggers
    }()

    /// Logs an event. Safe from any thread.
    static func log(_ event: DiagnosticEvent) {
        // Public, because an event's text is made of fixed words and
        // numbers only (see `DiagnosticEvent`).
        let message = event.message
        loggers[event.category]?.log("\(message, privacy: .public)")
        breadcrumbs.record(event)
    }
}

/// The rolling list of breadcrumbs, in memory and in a small file. A new
/// line is written out at once, on a background queue, so that the list on
/// disk is as current as it can be if the app dies; `flush()` writes it
/// before returning, for the moments when the app knows it is going.
final class BreadcrumbStore: DiagnosticsRecording {
    private let fileURL: URL?
    private let now: () -> Date
    private let lock = NSLock()
    private let writeLock = NSLock()
    private let queue = DispatchQueue(label: "com.kentywang.Origami.breadcrumbs", qos: .utility)
    private var buffer: BreadcrumbBuffer
    private var writeScheduled = false

    /// - Parameter fileURL: where the list is kept; `nil` keeps it in
    ///   memory only.
    init(fileURL: URL?,
         capacity: Int = BreadcrumbBuffer.defaultCapacity,
         now: @escaping () -> Date = { Date() }) {
        self.fileURL = fileURL
        self.now = now
        if let fileURL, let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            buffer = BreadcrumbBuffer(capacity: capacity, text: text)
        } else {
            buffer = BreadcrumbBuffer(capacity: capacity)
        }
    }

    func record(_ event: DiagnosticEvent) {
        lock.lock()
        let added = buffer.record(event, at: now())
        let schedule = !writeScheduled
        writeScheduled = true
        lock.unlock()
        guard schedule, fileURL != nil else { return }
        if added {
            queue.async { [weak self] in self?.write() }
        } else {
            // A repeat of the last line only changes its count; that can wait.
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.write() }
        }
    }

    /// Returns once the writes already queued have been made. For tests.
    func waitForWrites() {
        queue.sync {}
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return buffer.lines
    }

    /// Writes the list to disk before returning.
    func flush() {
        write()
    }

    /// Forgets every breadcrumb, in memory and on disk.
    func removeAll() {
        lock.lock()
        buffer.removeAll()
        lock.unlock()
        guard let fileURL else { return }
        writeLock.lock()
        try? FileManager.default.removeItem(at: fileURL)
        writeLock.unlock()
    }

    private func write() {
        guard let fileURL else { return }
        lock.lock()
        let text = buffer.text
        writeScheduled = false
        lock.unlock()
        writeLock.lock()
        defer { writeLock.unlock() }
        // Nothing to keep and nothing kept: do not create the folder.
        if text.isEmpty, !FileManager.default.fileExists(atPath: fileURL.path) { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: fileURL, options: .atomic)
    }
}
