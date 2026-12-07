// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

/// Finding crash reports, keeping them for a while, and telling the user
/// once. The folders are temporary ones and the clock is a variable.
final class CrashReportTests: XCTestCase {
    private let bundleID = "com.kentywang.Origami"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A folder that exists only in memory.
    private struct FakeDirectory: CrashReportDirectory {
        var contents: [(file: CrashReportFile, text: String)] = []
        var readable = true

        mutating func add(_ name: String, modified: Date, text: String, size: Int? = nil) {
            let file = CrashReportFile(url: URL(fileURLWithPath: "/reports/\(name)"),
                                       modified: modified,
                                       size: size ?? text.utf8.count)
            contents.append((file, text))
        }

        func files() -> [CrashReportFile] { contents.map(\.file) }

        func head(of file: CrashReportFile, bytes: Int) -> String? {
            guard readable else { return nil }
            return contents.first { $0.file == file }.map { String($0.text.prefix(bytes)) }
        }
    }

    private func ips(_ bundleID: String) -> String {
        """
        {"app_name":"Origami","timestamp":"2027-01-15 08:00:00.00 +0000","app_version":"2.1.2","bundleID":"\(bundleID)","bug_type":"309","os_version":"macOS 15.2 (24C101)","name":"Origami"}
        {
          "uptime" : 5000
        }
        """
    }

    private func crash(_ bundleID: String) -> String {
        """
        Process:               Origami [4242]
        Path:                  /Applications/Origami.app/Contents/MacOS/Origami
        Identifier:            \(bundleID)
        Version:               2.1.2 (412)
        """
    }

    // MARK: Names

    func testOnlyReportsNamedForTheProcessMatch() {
        let matches = [
            "Origami-2027-01-15-080000.ips",
            "Origami_2027-01-15-080000_Marias-MacBook.crash",
            "Origami-2027-01-15-080000.IPS",
            "Origami.crash",
        ]
        for name in matches {
            XCTAssertTrue(CrashReportFinder.nameMatches(name, processName: "Origami"), name)
        }
        let others = [
            "OrigamiHelper-2027-01-15-080000.ips",   // another process
            "Origamist_2027-01-15.crash",
            "origami-2027-01-15-080000.ips",          // names are case-sensitive
            "Safari-2027-01-15-080000.ips",
            "Origami-2027-01-15-080000.hang",
            "Origami-2027-01-15-080000.ips.synced",
            "Origami-2027-01-15-080000",
            "Origami",
            ".ips",
            "",
        ]
        for name in others {
            XCTAssertFalse(CrashReportFinder.nameMatches(name, processName: "Origami"), name)
        }
        XCTAssertFalse(CrashReportFinder.nameMatches("-x.ips", processName: ""))
    }

    // MARK: Whose report

    func testAReportBelongsOnlyToItsExactBundleIdentifier() {
        XCTAssertTrue(CrashReportFinder.belongs(head: ips(bundleID), bundleID: bundleID))
        XCTAssertTrue(CrashReportFinder.belongs(head: crash(bundleID), bundleID: bundleID))
        XCTAssertTrue(CrashReportFinder.belongs(head: "{\"bundleID\" : \"\(bundleID)\"}", bundleID: bundleID))

        // Another build of Origami, the test bundle and a longer identifier.
        for other in ["com.ariomoniri.Origami", "com.kentywang.OrigamiTests", "com.kentywang.Origami.login",
                      "xcom.kentywang.Origami", "com-kentywang-Origami"] {
            XCTAssertFalse(CrashReportFinder.belongs(head: ips(other), bundleID: bundleID), other)
            XCTAssertFalse(CrashReportFinder.belongs(head: crash(other), bundleID: bundleID), other)
        }
        // Named somewhere else in the text is not enough.
        XCTAssertFalse(CrashReportFinder.belongs(head: "parent: \(bundleID)", bundleID: bundleID))
        XCTAssertFalse(CrashReportFinder.belongs(head: "", bundleID: bundleID))
        XCTAssertFalse(CrashReportFinder.belongs(head: ips(""), bundleID: ""))
    }

    // MARK: Discovery

    func testDiscoveryFiltersByNameDateAndBundleIdentifier() {
        let since = now.addingTimeInterval(-3600)
        var directory = FakeDirectory()
        directory.add("Origami-new.ips", modified: now.addingTimeInterval(-60), text: ips(bundleID))
        directory.add("Origami_newer.crash", modified: now.addingTimeInterval(-30), text: crash(bundleID))
        directory.add("Origami-old.ips", modified: since.addingTimeInterval(-1), text: ips(bundleID))
        directory.add("Origami-at-the-mark.ips", modified: since, text: ips(bundleID))
        directory.add("Origami-other-app.ips", modified: now, text: ips("com.ariomoniri.Origami"))
        directory.add("Safari-new.ips", modified: now, text: ips(bundleID))
        directory.add("Origami-new.hang", modified: now, text: ips(bundleID))
        directory.add("Origami-huge.ips", modified: now, text: ips(bundleID), size: CrashReportFinder.maximumSize + 1)
        directory.add("Origami-known.ips", modified: now, text: ips(bundleID))

        let found = CrashReportFinder.newReports(in: directory, processName: "Origami", bundleID: bundleID,
                                                 since: since, known: ["Origami-known.ips"])
        XCTAssertEqual(found.map(\.name), ["Origami_newer.crash", "Origami-new.ips"])

        // Nothing newer than now.
        XCTAssertEqual(CrashReportFinder.newReports(in: directory, processName: "Origami", bundleID: bundleID,
                                                    since: now), [])
        // A file that cannot be read is not ours.
        directory.readable = false
        XCTAssertEqual(CrashReportFinder.newReports(in: directory, processName: "Origami", bundleID: bundleID,
                                                    since: since), [])
        XCTAssertEqual(CrashReportFinder.newReports(in: FakeDirectory(), processName: "Origami", bundleID: bundleID,
                                                    since: since), [])
    }

    func testTheIdentifierMustBeInTheFirstPartOfTheReport() {
        var directory = FakeDirectory()
        let padding = String(repeating: " ", count: CrashReportFinder.headLength)
        directory.add("Origami-late.ips", modified: now, text: padding + ips(bundleID))
        XCTAssertEqual(CrashReportFinder.newReports(in: directory, processName: "Origami", bundleID: bundleID,
                                                    since: now.addingTimeInterval(-10)), [])
    }

    // MARK: Retention

    private func file(_ name: String, daysOld: Double) -> CrashReportFile {
        CrashReportFile(url: URL(fileURLWithPath: "/kept/\(name)"),
                        modified: now.addingTimeInterval(-daysOld * 86_400),
                        size: 10)
    }

    func testRetentionKeepsTenReportsForThirtyDays() {
        XCTAssertEqual(CrashReportRetention.maximumCount, 10)
        XCTAssertEqual(CrashReportRetention.maximumAge, 30 * 86_400)

        // Fourteen recent reports: the four oldest go.
        let recent = (0..<14).map { file("r\($0)", daysOld: Double($0)) }
        XCTAssertEqual(CrashReportRetention.expired(recent.shuffled(), now: now).map(\.name),
                       ["r10", "r11", "r12", "r13"])

        // Old reports go however few there are.
        let mixed = [file("fresh", daysOld: 1), file("edge", daysOld: 30), file("old", daysOld: 30.01),
                     file("ancient", daysOld: 400)]
        XCTAssertEqual(Set(CrashReportRetention.expired(mixed, now: now).map(\.name)), ["old", "ancient"])

        XCTAssertEqual(CrashReportRetention.expired([], now: now), [])
        XCTAssertEqual(CrashReportRetention.expired(recent, now: now, maximumCount: 0).count, 14)
        XCTAssertEqual(CrashReportRetention.expired(Array(recent.prefix(10)), now: now), [])
    }

    // MARK: The notice

    func testANewReportIsAnnouncedOnce() {
        var state = CrashNotice()
        var result = CrashNotice.reduce(state, .found(["b.ips", "a.ips"]))
        XCTAssertTrue(result.showsBanner)
        XCTAssertEqual(result.state.pending, "b.ips", "the newest is the one the notice is about")
        XCTAssertEqual(result.state.announced, ["b.ips", "a.ips"])
        state = result.state

        // The next launch finds the same reports: nothing new to say, and
        // the menu row is still there because nobody dismissed it.
        result = CrashNotice.reduce(state, .found(["b.ips", "a.ips"]))
        XCTAssertFalse(result.showsBanner)
        XCTAssertEqual(result.state, state)

        result = CrashNotice.reduce(state, .dismissed)
        XCTAssertFalse(result.showsBanner)
        XCTAssertNil(result.state.pending)
        state = result.state

        // Dismissed stays dismissed.
        result = CrashNotice.reduce(state, .found(["b.ips", "a.ips"]))
        XCTAssertFalse(result.showsBanner)
        XCTAssertNil(result.state.pending)

        // Another crash is news again, once.
        result = CrashNotice.reduce(state, .found(["c.ips", "b.ips", "a.ips"]))
        XCTAssertTrue(result.showsBanner)
        XCTAssertEqual(result.state.pending, "c.ips")
        XCTAssertFalse(CrashNotice.reduce(result.state, .found(["c.ips", "b.ips", "a.ips"])).showsBanner)

        XCTAssertFalse(CrashNotice.reduce(CrashNotice(), .found([])).showsBanner)
        XCTAssertFalse(CrashNotice.reduce(CrashNotice(), .dismissed).showsBanner)
    }

    func testTheNoticeForgetsReportsThatAreGone() {
        let state = CrashNotice(pending: "b.ips", announced: ["b.ips", "a.ips"])
        var result = CrashNotice.reduce(state, .existing(["a.ips", "b.ips"]))
        XCTAssertEqual(result.state, state)
        XCTAssertFalse(result.showsBanner)

        result = CrashNotice.reduce(state, .existing(["a.ips"]))
        XCTAssertNil(result.state.pending, "a row for a deleted report would lead nowhere")
        XCTAssertEqual(result.state.announced, ["a.ips"])
        XCTAssertFalse(result.showsBanner)

        result = CrashNotice.reduce(state, .existing([]))
        XCTAssertEqual(result.state, CrashNotice())
    }

    // MARK: The store, on disk

    private final class Sandbox {
        let root: URL
        let system: URL
        let kept: URL
        let suite: String
        let defaults: UserDefaults
        var clock: Date

        init(clock: Date) throws {
            self.clock = clock
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("CrashReportTests-\(UUID().uuidString)", isDirectory: true)
            system = root.appendingPathComponent("DiagnosticReports", isDirectory: true)
            kept = root.appendingPathComponent("Diagnostics/Reports", isDirectory: true)
            try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
            suite = "CrashReportTests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suite)!
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }

        func store() -> CrashReportStore {
            CrashReportStore(folder: kept,
                             system: FolderCrashReportDirectory(url: system),
                             processName: "Origami",
                             bundleID: "com.kentywang.Origami",
                             defaults: defaults,
                             now: { [unowned self] in self.clock })
        }

        func write(_ name: String, _ text: String, modified: Date, in folder: URL? = nil) throws {
            let folder = folder ?? system
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    func testTheFirstLookOnlyNotesTheTime() throws {
        let sandbox = try Sandbox(clock: now)
        try sandbox.write("Origami-before.ips", ips(bundleID), modified: now.addingTimeInterval(-600))
        let store = sandbox.store()
        XCTAssertEqual(store.importNewReports(), 0, "crashes from before the first launch are not dug up")
        XCTAssertEqual(store.reports(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.kept.path), "no folder until there is something to keep")
        XCTAssertEqual(sandbox.defaults.double(forKey: CrashReportStore.checkedKey), now.timeIntervalSince1970)
    }

    func testReportsWrittenSinceTheLastLookAreCopiedInOnce() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        store.importNewReports()

        // A crash, then the next launch.
        try sandbox.write("Origami-2027-01-15-080500.ips", ips(bundleID), modified: now.addingTimeInterval(300))
        try sandbox.write("Origami-2027-01-15-080600.ips", ips("com.ariomoniri.Origami"), modified: now.addingTimeInterval(360))
        try sandbox.write("Safari-2027-01-15-080700.ips", ips(bundleID), modified: now.addingTimeInterval(420))
        sandbox.clock = now.addingTimeInterval(600)
        XCTAssertEqual(store.importNewReports(), 1)
        XCTAssertEqual(store.reports().map(\.name), ["Origami-2027-01-15-080500.ips"])
        // macOS keeps its own copy; Origami does not touch it.
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandbox.system.appendingPathComponent("Origami-2027-01-15-080500.ips").path))
        let copy = try String(contentsOf: sandbox.kept.appendingPathComponent("Origami-2027-01-15-080500.ips"), encoding: .utf8)
        XCTAssertEqual(copy, ips(bundleID))

        // Nothing new at the launch after that.
        sandbox.clock = now.addingTimeInterval(1200)
        XCTAssertEqual(store.importNewReports(), 0)
        XCTAssertEqual(store.reports().count, 1)

        // A report macOS finished writing after Origami had already
        // looked is picked up by the next look.
        try sandbox.write("Origami-2027-01-15-082100.ips", ips(bundleID), modified: now.addingTimeInterval(1260))
        sandbox.clock = now.addingTimeInterval(1300)
        XCTAssertEqual(sandbox.store().importNewReports(), 1)
        XCTAssertEqual(store.reports().map(\.name), ["Origami-2027-01-15-082100.ips", "Origami-2027-01-15-080500.ips"])
    }

    func testDeletedReportsAreNotCopiedBackIn() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        store.importNewReports()
        try sandbox.write("Origami-crash.ips", ips(bundleID), modified: now.addingTimeInterval(60))
        sandbox.clock = now.addingTimeInterval(120)
        XCTAssertEqual(store.importNewReports(), 1)

        store.deleteAll()
        XCTAssertEqual(store.reports(), [])
        sandbox.clock = now.addingTimeInterval(180)
        XCTAssertEqual(store.importNewReports(), 0)
        XCTAssertEqual(store.reports(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sandbox.system.appendingPathComponent("Origami-crash.ips").path),
                      "Delete All leaves the system's own reports alone")
    }

    func testTheStoreAppliesRetentionToItsFolder() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        for index in 0..<12 {
            try sandbox.write("Origami-\(String(format: "%02d", index)).ips", ips(bundleID),
                              modified: now.addingTimeInterval(-Double(index) * 3600), in: sandbox.kept)
        }
        try sandbox.write("Origami-ancient.ips", ips(bundleID), modified: now.addingTimeInterval(-40 * 86_400), in: sandbox.kept)
        XCTAssertEqual(store.reports().count, 13)
        store.applyRetention()
        XCTAssertEqual(store.reports().map(\.name), (0..<10).map { "Origami-\(String(format: "%02d", $0)).ips" })
    }

    func testOwnReportsAreNamedForWhatTheyAre() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        let exception = try XCTUnwrap(store.save(Data("boom".utf8), kind: .exception))
        XCTAssertTrue(exception.lastPathComponent.hasPrefix("Origami-exception-"))
        XCTAssertEqual(exception.pathExtension, "txt")
        XCTAssertTrue(CrashReportStore.isCrash(exception.lastPathComponent))

        // Two in the same second do not overwrite each other.
        let first = try XCTUnwrap(store.save(Data("{}".utf8), kind: .metricKit))
        let second = try XCTUnwrap(store.save(Data("{}".utf8), kind: .metricKit))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.pathExtension, "json")
        XCTAssertFalse(CrashReportStore.isCrash(first.lastPathComponent))
        XCTAssertFalse(CrashReportStore.isCrash(second.lastPathComponent))
        XCTAssertTrue(CrashReportStore.isCrash("Origami-2027-01-15-080500.ips"))
        XCTAssertEqual(store.reports().count, 3)
    }

    // MARK: The center

    func testTheBannerIsRequestedOncePerReportAcrossLaunches() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        var logged: [DiagnosticEvent] = []
        try sandbox.write("Origami-crash.ips", ips(bundleID), modified: now, in: sandbox.kept)
        try sandbox.write("Origami-metrickit-2027-01-15-080000.json", "{}", modified: now.addingTimeInterval(10), in: sandbox.kept)

        let center = CrashReportCenter(store: store, defaults: sandbox.defaults, log: { logged.append($0) })
        XCTAssertNil(center.notice.pending)
        XCTAssertEqual(center.bannerRequests, 0)
        center.requestBanner()
        XCTAssertEqual(center.bannerRequests, 0, "nothing to show")

        center.apply(store.reports())
        XCTAssertEqual(center.reportCount, 2)
        XCTAssertEqual(center.bannerRequests, 1)
        XCTAssertEqual(center.notice.pending, "Origami-crash.ips", "a MetricKit payload alone is not a crash to announce")
        XCTAssertEqual(center.pendingReport?.lastPathComponent, "Origami-crash.ips")
        XCTAssertEqual(center.newestReport?.lastPathComponent, "Origami-metrickit-2027-01-15-080000.json")
        XCTAssertEqual(logged, [.crashReportsFound(1)])

        // The second look of the same launch.
        center.apply(store.reports())
        XCTAssertEqual(center.bannerRequests, 1)
        // The row in the menu brings the banner back.
        center.requestBanner()
        XCTAssertEqual(center.bannerRequests, 2)

        // The next launch: the row is still there, the banner stays away.
        let next = CrashReportCenter(store: store, defaults: sandbox.defaults, log: { logged.append($0) })
        XCTAssertEqual(next.notice.pending, "Origami-crash.ips")
        next.apply(store.reports())
        XCTAssertEqual(next.bannerRequests, 0)
        next.dismiss()
        XCTAssertNil(next.notice.pending)

        // And the launch after that: nothing at all.
        let last = CrashReportCenter(store: store, defaults: sandbox.defaults, log: { logged.append($0) })
        XCTAssertNil(last.notice.pending)
        last.apply(store.reports())
        XCTAssertEqual(last.bannerRequests, 0)
        XCTAssertEqual(logged, [.crashReportsFound(1)])

        last.deleteAll()
        XCTAssertEqual(last.reportCount, 0)
        XCTAssertEqual(store.reports(), [])
        XCTAssertEqual(last.notice, CrashNotice())
    }

    func testCheckingNeverBlocksAndAnnouncesWhatItFinds() throws {
        let sandbox = try Sandbox(clock: now)
        let store = sandbox.store()
        store.importNewReports()
        try sandbox.write("Origami-crash.ips", ips(bundleID), modified: now.addingTimeInterval(60))
        sandbox.clock = now.addingTimeInterval(120)

        let center = CrashReportCenter(store: store, defaults: sandbox.defaults, log: { _ in })
        let done = expectation(description: "checked")
        center.check { done.fulfill() }
        XCTAssertEqual(center.bannerRequests, 0, "the look happens off the main thread")
        wait(for: [done], timeout: 10)
        XCTAssertEqual(center.reportCount, 1)
        XCTAssertEqual(center.bannerRequests, 1)
        XCTAssertEqual(center.notice.pending, "Origami-crash.ips")
    }

    func testThePreviewIsNotRemembered() throws {
        let sandbox = try Sandbox(clock: now)
        let center = CrashReportCenter(store: sandbox.store(), defaults: sandbox.defaults, log: { _ in })
        let sample = sandbox.root.appendingPathComponent("Origami-sample-crash-report.txt")
        center.showPreview(sample: sample)
        XCTAssertEqual(center.bannerRequests, 1)
        XCTAssertEqual(center.pendingReport, sample)
        XCTAssertNotNil(center.notice.pending)
        center.apply([])
        XCTAssertNotNil(center.notice.pending, "a real look leaves the preview alone")
        center.dismiss()
        XCTAssertNil(center.notice.pending)
        XCTAssertNil(CrashReportCenter(store: sandbox.store(), defaults: sandbox.defaults, log: { _ in }).notice.pending)
    }

    // MARK: The banner

    func testTheBannerOffersToViewReportAndDismiss() {
        let content = CrashBannerContent()
        XCTAssertEqual(content.actions, [.dismiss, .viewReport, .report])
        XCTAssertEqual(content.title, String(localized: "Origami quit unexpectedly last time"))
        XCTAssertFalse(content.detail.isEmpty)
        let labels = content.actions.map(CrashBannerContent.label)
        XCTAssertEqual(Set(labels).count, 3)
        XCTAssertFalse(labels.contains(""))
    }

    func testTheGeneralPaneHasRoomForDiagnostics() {
        let height = SettingsTab.generalHeight(showsUpdates: false, accessIsOff: false, showsAccessHelp: false)
        XCTAssertGreaterThanOrEqual(height, 340 + DiagnosticsSection.height)
    }
}
