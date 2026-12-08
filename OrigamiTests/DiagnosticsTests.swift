// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import XCTest
@testable import Origami

/// The log, the breadcrumbs and the diagnostics summary: what they hold,
/// and above all what they cannot hold.
final class DiagnosticsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// One of every event. `touch` has no `default`, so a new case does not
    /// compile until it is listed here and therefore checked below.
    private static let samples: [DiagnosticEvent] = {
        let version = DiagnosticVersion("2.1.2")
        var events: [DiagnosticEvent] = [
            .launched(version: version, build: DiagnosticVersion("412")),
            .terminating,
            .paused(true), .paused(false),
            .trackpadAvailable(true), .trackpadAvailable(false),
            .armed(true), .armed(false),
            .gestureBegan(.move), .gestureBegan(.resize),
            .gestureEnded,
            .accessibilityTrusted(true), .accessibilityTrusted(false),
            .update(.found, version: nil),
            .crashReportsFound(3),
            .diagnosticPayloadStored(crashes: 1, hangs: 2),
            .uncaughtException,
            .accessibilityError(.move, code: -25204),
            .accessibilityError(.resize, code: Int32.min),
        ]
        events += SwipeDirection.allCases.map { .swipe($0) }
        events += DiagnosticEvent.WindowOperation.allCases.map { .windowUnavailable($0) }
        events += DiagnosticEvent.WindowOperation.allCases.map { .accessibilityError($0, code: -25200) }
        events += DiagnosticEvent.PermissionAction.allCases.map { .permission($0) }
        events += DiagnosticEvent.UpdateStage.allCases.map { .update($0, version: version) }
        events.forEach(touch)
        return events
    }()

    private static func touch(_ event: DiagnosticEvent) {
        switch event {
        case .launched, .terminating, .paused, .trackpadAvailable, .armed, .gestureBegan, .gestureEnded,
             .swipe, .windowUnavailable, .accessibilityError, .accessibilityTrusted, .permission, .update,
             .crashReportsFound, .diagnosticPayloadStored, .uncaughtException:
            break
        }
    }

    // MARK: Redaction

    /// The API takes a `DiagnosticEvent` and nothing else, and no event has
    /// room for text, a point or a rectangle: every value an event carries
    /// is a switch, a number, a version, or one of a fixed list of words.
    func testNoEventCanCarryTextOrCoordinates() {
        func check(_ value: Any, in event: DiagnosticEvent) {
            switch value {
            case is Bool, is Int, is Int32, is DiagnosticVersion,
                 is GestureKind, is SwipeDirection,
                 is DiagnosticEvent.WindowOperation,
                 is DiagnosticEvent.PermissionAction,
                 is DiagnosticEvent.UpdateStage:
                return
            default:
                break
            }
            XCTAssertFalse(value is String, "\(event) carries a string")
            XCTAssertFalse(value is CGPoint || value is CGRect || value is CGSize || value is CGFloat || value is Double,
                           "\(event) carries a coordinate")
            XCTAssertFalse(value is URL, "\(event) carries a URL")
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional, mirror.children.isEmpty { return }
            XCTAssertFalse(mirror.children.isEmpty, "\(event) carries a \(type(of: value)), which is not on the list")
            for child in mirror.children {
                check(child.value, in: event)
            }
        }
        for event in Self.samples {
            for child in Mirror(reflecting: event).children {
                check(child.value, in: event)
            }
        }
    }

    /// Every line is made of plain words and numbers, and is short.
    func testEveryMessageIsFixedWordsAndNumbers() {
        for event in Self.samples {
            let message = event.message
            XCTAssertNotNil(message.range(of: "^[A-Za-z0-9=._+-]+( [A-Za-z0-9=._+-]+)*$", options: .regularExpression),
                            "“\(message)” has something else in it")
            XCTAssertLessThanOrEqual(message.count, 80)
            XCTAssertTrue(DiagnosticCategory.allCases.contains(event.category))
        }
    }

    /// The one kind of text an event accepts is a version number. Anything
    /// that is not shaped like one is replaced.
    func testAVersionRefusesEverythingThatIsNotAVersion() {
        for good in ["2.1.2", "2.2.0-rc.1", "412", "10.0.0+build.5"] {
            XCTAssertEqual(DiagnosticVersion(good).text, good)
        }
        let forbidden = [
            "Budget 2026.xlsx — Numbers",            // a window title
            "Safari",                                // an app's name
            "com.apple.Safari",                      // a bundle identifier
            "hunter2 is my password",                // typed text
            "(0.3125, 0.7250)",                      // a finger position
            "{{100, 200}, {800, 600}}",              // a window frame
            "/Users/someone/Documents/Secret.txt",   // a path
            "2.1.2 Budget",
            "2.1.2\nBudget",
            "2.1.2\n",
            "",
            String(repeating: "1", count: 25),
        ]
        for text in forbidden {
            XCTAssertEqual(DiagnosticVersion(text).text, DiagnosticVersion.redacted, "“\(text)” got through")
        }
    }

    func testForbiddenTextNeverReachesALine() {
        let secret = "Budget 2026.xlsx — Numbers"
        let events: [DiagnosticEvent] = [
            .launched(version: DiagnosticVersion(secret), build: DiagnosticVersion("(0.31, 0.72)")),
            .update(.found, version: DiagnosticVersion(secret)),
            UpdateCenter.diagnostic(for: .offered(UpdateInfo(version: secret, summary: [secret], notesURL: nil))),
        ]
        var buffer = BreadcrumbBuffer()
        for event in events {
            buffer.record(event, at: start)
        }
        XCTAssertEqual(buffer.entries.count, 3)
        XCTAssertFalse(buffer.text.contains("Budget"))
        XCTAssertFalse(buffer.text.contains("0.31"))
        XCTAssertTrue(buffer.text.contains("version=redacted"))
    }

    /// A breadcrumb file that was edited cannot smuggle text in either.
    func testOnlyLinesTheBufferCouldHaveWrittenAreReadBack() {
        var buffer = BreadcrumbBuffer()
        buffer.record(.gestureBegan(.move), at: start)
        let honest = buffer.lines[0]
        XCTAssertNotNil(Breadcrumb(line: honest))

        let stamp = honest.prefix(20)
        let forged = [
            "\(stamp) [input] window title: Budget 2026.xlsx — Numbers",
            "\(stamp) [input] app \"Safari\"",
            "\(stamp) [input] touch (0.31, 0.72)",
            "\(stamp) [secrets] gesture ended",
            "yesterday [input] gesture ended",
            "\(stamp) [input] ",
            "",
        ]
        for line in forged {
            XCTAssertNil(Breadcrumb(line: line), "“\(line)” was read back")
        }
        let read = BreadcrumbBuffer(text: forged.joined(separator: "\n") + "\n" + honest + "\n")
        XCTAssertEqual(read.lines, [honest])
    }

    // MARK: The ring buffer

    func testTheBufferKeepsOnlyTheNewestLines() {
        var buffer = BreadcrumbBuffer(capacity: 5)
        for index in 0..<12 {
            // Alternate, so no two neighbours are the same event.
            buffer.record(index.isMultiple(of: 2) ? .armed(true) : .armed(false),
                          at: start.addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(buffer.entries.count, 5)
        XCTAssertEqual(buffer.entries.first?.date, start.addingTimeInterval(7))
        XCTAssertEqual(buffer.entries.last?.date, start.addingTimeInterval(11))
        XCTAssertEqual(BreadcrumbBuffer.defaultCapacity, 200)
        XCTAssertEqual(BreadcrumbBuffer(capacity: 0).capacity, 1)
    }

    func testARepeatedEventIsCountedNotRepeated() {
        var buffer = BreadcrumbBuffer(capacity: 5)
        XCTAssertTrue(buffer.record(.gestureBegan(.move), at: start))
        XCTAssertTrue(buffer.record(.accessibilityError(.move, code: -25204), at: start))
        for _ in 1..<60 {
            XCTAssertFalse(buffer.record(.accessibilityError(.move, code: -25204), at: start))
        }
        XCTAssertTrue(buffer.record(.gestureEnded, at: start))
        XCTAssertEqual(buffer.entries.map(\.count), [1, 60, 1])
        XCTAssertTrue(buffer.lines[1].hasSuffix("[windows] ax error op=move code=-25204 x60"))
    }

    func testTheBufferSurvivesBeingWrittenAndRead() {
        var buffer = BreadcrumbBuffer(capacity: 50)
        for (index, event) in Self.samples.enumerated() {
            buffer.record(event, at: start.addingTimeInterval(Double(index)))
        }
        buffer.record(.gestureEnded, at: start.addingTimeInterval(1000))
        buffer.record(.gestureEnded, at: start.addingTimeInterval(1001))
        let read = BreadcrumbBuffer(capacity: 50, text: buffer.text)
        XCTAssertEqual(read.lines, buffer.lines)
        XCTAssertEqual(read.entries.last?.count, 2)
        XCTAssertEqual(BreadcrumbBuffer(capacity: 3, text: buffer.text).lines, Array(buffer.lines.suffix(3)))
        XCTAssertEqual(BreadcrumbBuffer().text, "")
        XCTAssertEqual(buffer.lines.first?.prefix(21), "2027-01-15T08:00:00Z ")
    }

    // MARK: The store

    func testTheStoreKeepsTheListOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Diagnostics/breadcrumbs.log")
        var clock = start

        let store = BreadcrumbStore(fileURL: file, capacity: 4, now: { clock })
        XCTAssertEqual(store.lines, [])
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing to keep yet")

        for event in [DiagnosticEvent.armed(true), .gestureBegan(.resize), .gestureEnded, .armed(false), .terminating] {
            clock = clock.addingTimeInterval(1)
            store.record(event)
        }
        store.waitForWrites()
        store.flush()
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(saved.split(separator: "\n").count, 4)
        XCTAssertTrue(saved.hasSuffix("[app] terminating\n"))

        // The next launch starts from what the last one left.
        let next = BreadcrumbStore(fileURL: file, capacity: 4, now: { clock })
        XCTAssertEqual(next.lines, store.lines)

        next.removeAll()
        XCTAssertEqual(next.lines, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAStoreWithoutAFileStaysInMemory() {
        let store = BreadcrumbStore(fileURL: nil, now: { self.start })
        store.record(.paused(true))
        store.flush()
        XCTAssertEqual(store.lines.count, 1)
    }

    // MARK: The summary

    private func summary(_ settings: DiagnosticsSummary.Settings) -> DiagnosticsSummary {
        DiagnosticsSummary(version: "2.1.2", build: "412", system: "15.2 (24C101)", model: "Mac15,6",
                           architecture: "arm64", accessibilityAccess: true, trackpad: true, displays: 2,
                           crashReports: 1, settings: settings)
    }

    /// The ignored apps and the names of size presets are the user's own.
    /// The summary says how many there are and nothing more.
    func testTheSummaryCountsIgnoredAppsAndNeverNamesThem() {
        let suite = "DiagnosticsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.excludedBundleIDs = ["com.example.SecretApp", "org.private.Diary"]
        settings.sizePresets = [SizePreset(width: 1111, height: 777, name: "My Bank Window")]
        settings.modifiers = [.control, .shift]

        let snapshot = DiagnosticsSummary.Settings(settings, openAtLogin: true, updatesAutomatically: nil)
        XCTAssertEqual(snapshot.ignoredApps, 2)
        XCTAssertEqual(snapshot.sizePresets, 1)
        XCTAssertEqual(snapshot.keys, "control+shift")

        let text = summary(snapshot).fullText(breadcrumbs: ["2027-01-15T08:00:00Z [input] armed=1"])
        for secret in ["SecretApp", "com.example", "org.private", "Diary", "My Bank Window", "1111", "777"] {
            XCTAssertFalse(text.contains(secret), "the summary contains “\(secret)”")
        }
        XCTAssertTrue(text.contains("Ignored apps: 2, size presets: 1"))
        XCTAssertTrue(text.contains("Origami 2.1.2 (412)"))
        XCTAssertTrue(text.contains("macOS 15.2 (24C101)"))
        XCTAssertTrue(text.contains("Mac Mac15,6, arm64"))
        XCTAssertTrue(text.contains("Keys: control+shift"))
        XCTAssertTrue(text.contains("[input] armed=1"))
        XCTAssertFalse(text.contains("Update automatically"), "a build with no update feed has no such setting")
        // The short form, which goes into a new issue, has no breadcrumbs.
        XCTAssertFalse(summary(snapshot).shortText.contains("armed"))
        XCTAssertTrue(summary(snapshot).fullText(breadcrumbs: []).contains("(none)"))
    }

    func testKeysAreNamedInWords() {
        XCTAssertEqual(ModifierCombo.default.diagnosticName, "option+command")
        XCTAssertEqual(ModifierCombo([.function, .control]).diagnosticName, "fn+control")
        XCTAssertEqual(ModifierCombo(rawValue: 0).diagnosticName, "none")
    }

    // MARK: The link to a new issue

    private var sampleSettings: DiagnosticsSummary.Settings {
        DiagnosticsSummary.Settings(keys: "option+command", moveSpeed: 1, resizeSpeed: 1.25, bringToFront: true,
                                    indicator: "automatic", haptics: true, snapToEdges: true,
                                    singleAxisResize: false, swipes: true, mouse: false, paused: false,
                                    openAtLogin: true, updatesAutomatically: true, ignoredApps: 3, sizePresets: 7)
    }

    private func fields(of url: URL) -> [String: String] {
        var fields: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            fields[item.name] = item.value
        }
        return fields
    }

    func testTheLinkOpensTheBugFormWithTheSummaryFilledIn() throws {
        let summary = summary(sampleSettings)
        let url = try XCTUnwrap(ProblemReportLink.url(summary: summary, crashed: true, hasReportFile: true))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/kentywang/Origami/issues/new?template=bug_report.yml&"))
        XCTAssertLessThanOrEqual(url.absoluteString.count, ProblemReportLink.maximumLength)
        // "+" would arrive as a space.
        XCTAssertFalse(url.absoluteString.contains("+"))
        XCTAssertFalse(url.absoluteString.contains(" "))

        let fields = fields(of: url)
        XCTAssertEqual(fields["template"], "bug_report.yml")
        XCTAssertEqual(fields["title"], "Bug: Origami quit unexpectedly")
        XCTAssertEqual(fields["origami-version"], "2.1.2 (412)")
        XCTAssertEqual(fields["macos-version"], "15.2 (24C101)")
        XCTAssertEqual(fields["architecture"], "Apple silicon")
        let diagnostics = try XCTUnwrap(fields[ProblemReportLink.diagnosticsField])
        XCTAssertTrue(diagnostics.hasPrefix(summary.shortText))
        XCTAssertTrue(diagnostics.contains("Keys: option+command"))
        XCTAssertTrue(diagnostics.contains("Drag it into this box"))
        // Only the names the form knows.
        XCTAssertEqual(Set(fields.keys), ["template", "title", "origami-version", "macos-version", "architecture", "diagnostics"])

        let plain = try XCTUnwrap(ProblemReportLink.url(summary: summary, crashed: false))
        XCTAssertEqual(self.fields(of: plain)["title"], "Bug: ")
        XCTAssertFalse(self.fields(of: plain)["diagnostics"]?.contains("Drag it") ?? true)

        var intel = summary
        intel.architecture = "x86_64"
        XCTAssertEqual(self.fields(of: try XCTUnwrap(ProblemReportLink.url(summary: intel, crashed: false)))["architecture"], "Intel")
    }

    /// The form asks for these fields by `id`; the link must use the same.
    func testTheLinkUsesTheIdsOfTheIssueForm() throws {
        let form = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".github/ISSUE_TEMPLATE/\(ProblemReportLink.template)")
        let text = try String(contentsOf: form, encoding: .utf8)
        for id in ["origami-version", "macos-version", "architecture", ProblemReportLink.diagnosticsField] {
            XCTAssertTrue(text.contains("id: \(id)\n"), "the issue form has no field “\(id)”")
        }
        XCTAssertTrue(text.contains("- Apple silicon\n"))
        XCTAssertTrue(text.contains("- Intel\n"))
    }

    func testTheLinkIsCutToItsLimit() throws {
        let summary = summary(sampleSettings)
        let whole = try XCTUnwrap(ProblemReportLink.url(summary: summary, crashed: true))
        let limit = whole.absoluteString.count - 200
        let cut = try XCTUnwrap(ProblemReportLink.url(summary: summary, crashed: true, maximumLength: limit))
        XCTAssertLessThanOrEqual(cut.absoluteString.count, limit)
        let diagnostics = try XCTUnwrap(fields(of: cut)[ProblemReportLink.diagnosticsField])
        // Whole lines from the top, then a mark that something is missing.
        XCTAssertTrue(diagnostics.hasPrefix("Origami 2.1.2 (412)\nmacOS 15.2 (24C101)\n"))
        XCTAssertTrue(diagnostics.hasSuffix("\n…"))
        XCTAssertFalse(diagnostics.contains("Ignored apps"))

        // With room for the fixed fields only, the summary is left out.
        let bare = try XCTUnwrap(ProblemReportLink.url(summary: summary, crashed: true, maximumLength: 260))
        XCTAssertLessThanOrEqual(bare.absoluteString.count, 260)
        XCTAssertNil(fields(of: bare)[ProblemReportLink.diagnosticsField])
        XCTAssertEqual(fields(of: bare)["origami-version"], "2.1.2 (412)")
        // With room for nothing, there is no link at all.
        XCTAssertNil(ProblemReportLink.url(summary: summary, crashed: true, maximumLength: 40))

        // A system that reports absurdly long values still gives a link in bounds.
        var long = summary
        long.model = String(repeating: "M", count: 9000)
        let capped = try XCTUnwrap(ProblemReportLink.url(summary: long, crashed: true))
        XCTAssertLessThanOrEqual(capped.absoluteString.count, ProblemReportLink.maximumLength)
    }

    // MARK: Exceptions

    func testAnExceptionIsWrittenWithItsCallStack() {
        let text = ExceptionReport.text(name: "NSRangeException", reason: "index 3 beyond bounds",
                                        callStack: ["0 Origami a", "1 Origami b"],
                                        version: "2.1.2", build: "412", system: "15.2 (24C101)", date: start)
        XCTAssertEqual(text, """
        Origami 2.1.2 (412), macOS 15.2 (24C101)
        Date: 2027-01-15T08:00:00Z
        Uncaught exception: NSRangeException
        Reason: index 3 beyond bounds

        Call stack:
        0 Origami a
        1 Origami b

        """)
        XCTAssertTrue(ExceptionReport.text(name: "X", reason: nil, callStack: [], version: "", build: "",
                                           system: "", date: start).contains("Reason: (none)"))
    }

    // MARK: Facts about this Mac

    func testSystemFactsAreFilledIn() {
        XCTAssertFalse(SystemFacts.model.isEmpty)
        XCTAssertNotEqual(SystemFacts.model, "unknown")
        XCTAssertTrue(["arm64", "x86_64"].contains(SystemFacts.architecture))
        XCTAssertNotNil(SystemFacts.system.range(of: "^[0-9]+\\.[0-9]+", options: .regularExpression))
    }
}
