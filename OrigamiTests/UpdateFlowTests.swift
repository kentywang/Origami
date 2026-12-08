// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class UpdateFlowTests: XCTestCase {
    private let info = UpdateInfo(version: "2.2.0", summary: ["One.", "Two."], notesURL: URL(string: "https://example.com/n"))
    private let newer = UpdateInfo(version: "2.3.0", summary: [], notesURL: nil)

    private func run(_ events: [UpdateEvent], from start: UpdatePhase = .none) -> (phase: UpdatePhase, banners: Int) {
        var phase = start
        var banners = 0
        for event in events {
            let result = UpdateFlow.reduce(phase, event)
            phase = result.phase
            if result.showsBanner { banners += 1 }
        }
        return (phase, banners)
    }

    func testAutomaticUpdateGoesFromFoundToReadyWithOneBanner() {
        var result = run([.found(info, automatic: true)])
        XCTAssertEqual(result.phase, .downloading(info))
        XCTAssertEqual(result.banners, 0, "a download in progress interrupts nobody")

        result = run([.found(info, automatic: true), .readyToInstall(info), .cycleFinished])
        XCTAssertEqual(result.phase, .ready(info))
        XCTAssertEqual(result.banners, 1)
    }

    func testTheNextDailyCheckDoesNotAnnounceTheSameVersionAgain() {
        let result = run([.found(info, automatic: true), .readyToInstall(info), .cycleFinished,
                          .found(info, automatic: true), .readyToInstall(info), .cycleFinished])
        XCTAssertEqual(result.phase, .ready(info))
        XCTAssertEqual(result.banners, 1)
    }

    func testAFailedDownloadLeavesNothingBehind() {
        let result = run([.found(info, automatic: true), .cycleFinished])
        XCTAssertEqual(result.phase, .none)
        XCTAssertEqual(result.banners, 0)
    }

    func testWithAutomaticOffTheVersionIsOfferedAndWaits() {
        var result = run([.found(info, automatic: false)])
        XCTAssertEqual(result.phase, .available(info))
        XCTAssertEqual(result.banners, 0, "the updater says next who shows it")

        result = run([.found(info, automatic: false), .offered(info), .cycleFinished])
        XCTAssertEqual(result.phase, .available(info), "an unanswered offer outlives the check")
        XCTAssertEqual(result.banners, 1)

        result = run([.found(info, automatic: false), .offered(info), .sessionEnded])
        XCTAssertEqual(result.phase, .none, "dismissed or skipped in the updater's window")
    }

    func testANewerVersionReplacesTheOneWaiting() {
        let result = run([.offered(info), .found(newer, automatic: false), .offered(newer)])
        XCTAssertEqual(result.phase, .available(newer))
        XCTAssertEqual(result.banners, 2)
    }

    func testUpdatedIsShownUntilAcknowledged() {
        var result = run([.launchedUpdated(info)])
        XCTAssertEqual(result.phase, .installed(info))
        XCTAssertEqual(result.banners, 1)

        result = run([.launchedUpdated(info), .cycleFinished, .sessionEnded])
        XCTAssertEqual(result.phase, .installed(info), "a check that finds nothing does not clear it")

        result = run([.launchedUpdated(info), .acknowledged])
        XCTAssertEqual(result.phase, .none)
    }

    func testAcknowledgingOnlyClearsUpdated() {
        XCTAssertEqual(run([.acknowledged], from: .ready(info)).phase, .ready(info))
        XCTAssertEqual(run([.acknowledged], from: .available(info)).phase, .available(info))
        XCTAssertEqual(run([.sessionEnded], from: .ready(info)).phase, .ready(info))
    }

    func testOnlyPhasesWithSomethingToDoHaveABanner() {
        XCTAssertFalse(UpdatePhase.none.hasBanner)
        XCTAssertFalse(UpdatePhase.downloading(info).hasBanner)
        XCTAssertTrue(UpdatePhase.available(info).hasBanner)
        XCTAssertTrue(UpdatePhase.ready(info).hasBanner)
        XCTAssertTrue(UpdatePhase.installed(info).hasBanner)
        XCTAssertNil(UpdatePhase.none.info)
        XCTAssertEqual(UpdatePhase.ready(info).info, info)
    }

    // MARK: Content

    func testBannerOffersWhatThePhaseAllows() {
        XCTAssertNil(UpdateBannerContent(phase: .none))
        XCTAssertNil(UpdateBannerContent(phase: .downloading(info)))

        let available = UpdateBannerContent(phase: .available(info))
        XCTAssertEqual(available?.actions, [.later, .releaseNotes, .install])
        XCTAssertNil(available?.detail)
        XCTAssertEqual(available?.summary, info.summary)
        XCTAssertTrue(available?.title.contains("2.2.0") ?? false)

        let ready = UpdateBannerContent(phase: .ready(info))
        XCTAssertEqual(ready?.actions, [.later, .releaseNotes, .installAndRelaunch])
        XCTAssertNotNil(ready?.detail)

        // After an update the What's New window opens instead of a banner.
        XCTAssertNil(UpdateBannerContent(phase: .installed(info)))
    }

    func testBannerStaysOnTheScreenUnderTheIcon() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 870)
        let size = CGSize(width: 348, height: 160)
        // Under an icon in the middle of the menu bar: centred on it.
        var origin = UpdateBannerController.origin(size: size, anchor: NSRect(x: 900, y: 872, width: 28, height: 24), visible: visible)
        XCTAssertEqual(origin.x, 914 - 174)
        XCTAssertEqual(origin.y, 870 - 10 - 160)
        // An icon at the right end: kept inside the screen.
        origin = UpdateBannerController.origin(size: size, anchor: NSRect(x: 1400, y: 872, width: 28, height: 24), visible: visible)
        XCTAssertEqual(origin.x, 1440 - 348 - 10)
        // No icon to go by: the top right corner.
        origin = UpdateBannerController.origin(size: size, anchor: nil, visible: visible)
        XCTAssertEqual(origin, NSPoint(x: 1440 - 348 - 10, y: 870 - 160 - 10))
    }

    // MARK: Kept between launches

    func testInfoSurvivesThePreferences() {
        XCTAssertEqual(UpdateInfo(stored: info.stored), info)
        XCTAssertEqual(UpdateInfo(stored: newer.stored), newer)
        XCTAssertNil(UpdateInfo(stored: nil))
        XCTAssertNil(UpdateInfo(stored: ["summary": ["x"]]))
        XCTAssertNil(UpdateInfo(stored: ["version": ""]))
    }

    func testUpdatedUsesTheSummarySavedForThatVersionOnly() {
        XCTAssertEqual(UpdateInfo.installed(version: "2.2.0", saved: info), info)
        let other = UpdateInfo.installed(version: "2.2.1", saved: info)
        XCTAssertEqual(other.version, "2.2.1")
        XCTAssertEqual(other.summary, [])
        XCTAssertEqual(other.notesURL?.absoluteString, "https://github.com/kentywang/Origami/releases/tag/v2.2.1")
        XCTAssertEqual(UpdateInfo.installed(version: "2.2.0", saved: nil).summary, [])
        // With nothing saved, the notes bundled with the app are used.
        let bundled = UpdateInfo.installed(version: "2.2.1", saved: nil,
                                           bundledNotes: "### Added\n\n- A banner that says what changed.\n- Another thing.\n")
        XCTAssertEqual(bundled.summary, ["A banner that says what changed.", "Another thing."])
        XCTAssertEqual(UpdateInfo.installed(version: "2.2.0", saved: info, bundledNotes: "- Ignored.").summary, info.summary)
        // A version that is not one never ends up in a link.
        XCTAssertEqual(UpdateInfo.releasePage(forVersion: "2.2/../x")?.absoluteString, UpdateInfo.releasesPage)
    }

    func testTheCenterRemembersWhatWasFoundAndCountsBanners() {
        let suite = "UpdateFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let center = UpdateCenter(defaults: defaults)
        XCTAssertNil(center.saved)
        center.handle(.found(info, automatic: true))
        XCTAssertEqual(center.saved, info)
        XCTAssertEqual(center.bannerRequests, 0)
        center.requestBanner()
        XCTAssertEqual(center.bannerRequests, 0, "nothing to show while downloading")

        var installed = false
        center.handle(.readyToInstall(info))
        center.installNow = { installed = true }
        XCTAssertEqual(center.bannerRequests, 1)
        center.requestBanner()
        XCTAssertEqual(center.bannerRequests, 2)
        center.installNow?()
        XCTAssertTrue(installed)

        // A second launch reads what the first one saved.
        let next = UpdateCenter(defaults: defaults)
        next.handle(.launchedUpdated(UpdateInfo.installed(version: "2.2.0", saved: next.saved)))
        XCTAssertEqual(next.phase, .installed(info))
        next.handle(.acknowledged)
        XCTAssertEqual(next.phase, .none)
        XCTAssertNil(next.saved)
        XCTAssertNil(next.installNow)
    }
}

final class ReleaseNotesSummaryTests: XCTestCase {
    private let markdown = """
    ## [2.2.0] - 2026-12-08

    ### Added

    - **Set exact size**: give a window a size by typing numbers. After a resize
      the size shown by the gesture indicator stays for two seconds and can be
      clicked.
    - Size presets in Settings › Gestures › Window sizes.
    - Every setting has an [info button](https://example.com/guide) that opens a `short` guide.

    ### Fixed

    - Onboarding no longer stays on "Waiting for access…".
    - A fifth line that does not fit.
    """

    func testTakesTheFirstBulletsOfMarkdownWithoutMarkup() {
        let lines = ReleaseNotesSummary.lines(from: markdown, maximumLines: 4, maximumLength: 200)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0], "Set exact size: give a window a size by typing numbers. After a resize the size shown by the gesture indicator stays for two seconds and can be clicked.")
        XCTAssertEqual(lines[1], "Size presets in Settings › Gestures › Window sizes.")
        XCTAssertEqual(lines[2], "Every setting has an info button that opens a short guide.")
        XCTAssertEqual(lines[3], "Onboarding no longer stays on \"Waiting for access…\".")
    }

    func testTakesTheSameFromHTML() {
        let html = """
        <h2>Added</h2>
        <ul>
        <li><strong>Set exact size</strong>: give a window a size by typing
        numbers &amp; presets.</li>
        <li>Size presets in <em>Settings</em> &rsaquo; Gestures.</li>
        </ul>
        <h2>Fixed</h2>
        <ul><li>Onboarding no longer stays on &quot;Waiting&quot;.</li></ul>
        """
        let lines = ReleaseNotesSummary.lines(from: html)
        XCTAssertEqual(lines.first, "Set exact size: give a window a size by typing numbers & presets.")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines.last, "Onboarding no longer stays on \"Waiting\".")
        for line in lines {
            XCTAssertFalse(line.contains("<"), line)
            XCTAssertFalse(line.contains("Added"), line)
        }
    }

    func testLongLinesAreCutAtAWord() {
        let lines = ReleaseNotesSummary.lines(from: markdown)
        XCTAssertEqual(lines.count, ReleaseNotesSummary.maximumLines)
        for line in lines {
            XCTAssertLessThanOrEqual(line.count, ReleaseNotesSummary.maximumLength)
        }
        XCTAssertTrue(lines[0].hasSuffix("…"))
        XCTAssertTrue(lines[0].hasPrefix("Set exact size: give a window a size"))
        XCTAssertFalse(lines[0].hasSuffix(" …"))
        XCTAssertEqual(ReleaseNotesSummary.shortened("short", to: 20), "short")
        XCTAssertEqual(ReleaseNotesSummary.shortened("one two three four", to: 12), "one two…")
    }

    func testNotesWithoutAListUseTheirParagraphs() {
        let lines = ReleaseNotesSummary.lines(from: "# Origami 2.2\n\nFixes a crash at launch.\n\nNothing else changed.")
        XCTAssertEqual(lines, ["Fixes a crash at launch.", "Nothing else changed."])
        XCTAssertEqual(ReleaseNotesSummary.lines(from: "<p>One <b>bold</b> thing.</p><p>Another.</p>"),
                       ["One bold thing.", "Another."])
    }

    func testNoNotesNoLines() {
        XCTAssertEqual(ReleaseNotesSummary.lines(from: nil), [])
        XCTAssertEqual(ReleaseNotesSummary.lines(from: ""), [])
        XCTAssertEqual(ReleaseNotesSummary.lines(from: "### Added\n\n"), [])
        XCTAssertEqual(ReleaseNotesSummary.lines(from: markdown, maximumLines: 0), [])
        XCTAssertEqual(ReleaseNotesSummary.lines(from: markdown, maximumLines: 2).count, 2)
    }
}
