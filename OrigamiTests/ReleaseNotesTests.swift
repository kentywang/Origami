// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class ReleaseNotesTests: XCTestCase {
    private let markdown = """
    ## [2.2.0] - 2026-12-07

    ### Added

    - **Crash reports, kept on your Mac.** If Origami crashes, the next time it
      opens a banner says so. [PRIVACY.md](PRIVACY.md) says what is stored.
    - Settings › General › Diagnostics: the number of crash reports kept.
    - **Exact size shortcut**: a keyboard shortcut of your choice opens the
      **Set Exact Size** panel.

    ### Changed

    - **Set Window Size** now keeps the window on its screen.

    ### Fixed

    - One fix with `code`.

    ### Security

    - Signed updates only.
    """

    func testReadsSectionsItemsAndTheHeading() throws {
        let notes = ReleaseNotes.parse(markdown)
        XCTAssertEqual(notes.version, "2.2.0")
        XCTAssertEqual(notes.date.map { ReleaseNotes.displayDate($0, locale: Locale(identifier: "en_US")) },
                       "December 7, 2026")
        XCTAssertEqual(notes.sections.map(\.kind), [.added, .changed, .fixed, .security])
        XCTAssertEqual(notes.sections.map(\.items.count), [3, 1, 1, 1])
        XCTAssertFalse(notes.isEmpty)

        let added = notes.sections[0].items
        XCTAssertEqual(added[0].title, "Crash reports, kept on your Mac.")
        XCTAssertEqual(added[0].body,
                       "If Origami crashes, the next time it opens a banner says so. [PRIVACY.md](https://github.com/kentywang/Origami/blob/HEAD/PRIVACY.md) says what is stored.")
        XCTAssertNil(added[1].title, "no bold lead-in")
        XCTAssertEqual(added[1].body, "Settings › General › Diagnostics: the number of crash reports kept.")
        XCTAssertEqual(added[2].title, "Exact size shortcut")
        XCTAssertEqual(added[2].body, "A keyboard shortcut of your choice opens the **Set Exact Size** panel.")

        // Bold that is part of the sentence is not a lead-in.
        XCTAssertNil(notes.sections[1].items[0].title)
        XCTAssertEqual(notes.sections[1].items[0].body, "**Set Window Size** now keeps the window on its screen.")
        XCTAssertEqual(notes.sections[2].items[0].body, "One fix with `code`.")
    }

    func testReadsTheHTMLOfTheUpdateFeed() {
        // What scripts/release-notes.py --format html writes.
        let html = """
        <h3>Added</h3>
        <ul>
        <li><strong>Crash reports, kept on your Mac.</strong> If Origami crashes, see
        <a href="PRIVACY.md">PRIVACY.md</a> &amp; <code>docs/GUIDE.md</code>.</li>
        <li>Settings &rsaquo; General &#8250; Diagnostics.</li>
        </ul>
        <h3>Fixed</h3>
        <ul>
        <li>Onboarding no longer stays on &quot;Waiting&quot;.</li>
        </ul>
        """
        let notes = ReleaseNotes.parse(html)
        XCTAssertEqual(notes.sections.map(\.kind), [.added, .fixed])
        XCTAssertEqual(notes.sections[0].items[0].title, "Crash reports, kept on your Mac.")
        XCTAssertEqual(notes.sections[0].items[0].body,
                       "If Origami crashes, see [PRIVACY.md](https://github.com/kentywang/Origami/blob/HEAD/PRIVACY.md) & `docs/GUIDE.md`.")
        XCTAssertEqual(notes.sections[0].items[1].body, "Settings › General › Diagnostics.")
        XCTAssertEqual(notes.sections[1].items[0].body, "Onboarding no longer stays on \"Waiting\".")
        XCTAssertNil(notes.version)
    }

    func testHeadingsAndOddInput() {
        XCTAssertEqual(ReleaseNotes.Kind(heading: "Added"), .added)
        XCTAssertEqual(ReleaseNotes.Kind(heading: "changed"), .changed)
        XCTAssertEqual(ReleaseNotes.Kind(heading: "Removed"), .removed)
        XCTAssertEqual(ReleaseNotes.Kind(heading: "Deprecated"), .deprecated)
        XCTAssertEqual(ReleaseNotes.Kind(heading: "Thanks"), .other("Thanks"))

        XCTAssertTrue(ReleaseNotes.parse(nil).isEmpty)
        XCTAssertTrue(ReleaseNotes.parse("").isEmpty)
        XCTAssertTrue(ReleaseNotes.parse("## [Unreleased]\n\n### Added\n\n").isEmpty)

        let loose = ReleaseNotes.parse("Fixes a crash at launch.\n\n- And one more thing.")
        XCTAssertEqual(loose.sections.count, 1)
        XCTAssertEqual(loose.sections[0].kind, .untitled)
        XCTAssertEqual(loose.sections[0].items.map(\.body), ["Fixes a crash at launch.", "And one more thing."])

        let unreleased = ReleaseNotes.parse("## [Unreleased]\n\n- Soon.")
        XCTAssertEqual(unreleased.version, "Unreleased")
        XCTAssertNil(unreleased.date)
    }

    func testLeadIns() {
        XCTAssertEqual(ReleaseNotes.item(from: "**Bold** — rest"), ReleaseNotes.Item(title: "Bold", body: "Rest"))
        XCTAssertEqual(ReleaseNotes.item(from: "**Bold:** rest"), ReleaseNotes.Item(title: "Bold", body: "Rest"))
        XCTAssertEqual(ReleaseNotes.item(from: "**Only bold.**"), ReleaseNotes.Item(title: nil, body: "**Only bold.**"))
        XCTAssertEqual(ReleaseNotes.item(from: "Plain."), ReleaseNotes.Item(title: nil, body: "Plain."))
        XCTAssertEqual(ReleaseNotes.resolvingLinks("[a](https://x.org/a) [b](docs/B.md) [c](#top)"),
                       "[a](https://x.org/a) [b](https://github.com/kentywang/Origami/blob/HEAD/docs/B.md) [c](#top)")
    }

    func testFeedDates() {
        let date = ReleaseNotes.feedDate("Mon, 07 Dec 2026 11:24:33 +0000")
        XCTAssertNotNil(date)
        XCTAssertEqual(date.map { ReleaseNotes.displayDate($0, locale: Locale(identifier: "en_US")) }, "December 7, 2026")
        XCTAssertNil(ReleaseNotes.feedDate("yesterday"))
        XCTAssertNil(ReleaseNotes.feedDate(nil))
    }

    // MARK: What the window shows

    func testTheWindowShowsTheFullNotesOrElseTheSummary() {
        let full = UpdateInfo(version: "2.2.0", summary: ["Short."], notesURL: nil, releaseNotes: markdown)
        let content = WhatsNewContent(info: full, mode: .installed)
        XCTAssertEqual(content.sections.count, 4)
        XCTAssertEqual(content.date, ReleaseNotes.parse(markdown).date)
        XCTAssertEqual(content.notesURL?.absoluteString, "https://github.com/kentywang/Origami/releases/tag/v2.2.0")

        let short = WhatsNewContent(info: UpdateInfo(version: "2.3.0", summary: ["One.", "Two."], notesURL: nil), mode: .available)
        XCTAssertEqual(short.sections, [ReleaseNotes.Section(kind: .untitled, items: [
            ReleaseNotes.Item(title: nil, body: "One."), ReleaseNotes.Item(title: nil, body: "Two."),
        ])])
        XCTAssertNil(short.date)
        // The date of notes for another version is not this one's.
        let other = WhatsNewContent(info: UpdateInfo(version: "2.3.0", summary: [], notesURL: nil, releaseNotes: markdown),
                                    mode: .installed)
        XCTAssertNil(other.date)

        XCTAssertTrue(WhatsNewContent(info: UpdateInfo(version: "2.3.0", summary: [], notesURL: nil), mode: .ready)
                        .sections.isEmpty)
    }

    func testTitlesAndButtonsFollowTheMode() {
        let info = UpdateInfo(version: "2.3.0", summary: [], notesURL: nil)
        let installed = WhatsNewContent(info: info, mode: .installed)
        let available = WhatsNewContent(info: info, mode: .available)
        let ready = WhatsNewContent(info: info, mode: .ready)
        XCTAssertTrue(installed.title.contains("2.3.0"))
        XCTAssertNotEqual(installed.title, available.title)
        XCTAssertEqual(available.title, ready.title)
        XCTAssertNotEqual(installed.primaryTitle, available.primaryTitle)
        XCTAssertNotEqual(available.primaryTitle, ready.primaryTitle)
        XCTAssertNil(installed.subtitle)
        XCTAssertNotNil(ready.subtitle, "says when it will be installed")
    }

    func testTheBundledNotesCarryTheReleaseDate() {
        let info = UpdateInfo.installed(version: "2.2.0", saved: nil, bundledNotes: markdown)
        XCTAssertEqual(info.releaseNotes, markdown)
        XCTAssertNotNil(info.date)
        XCTAssertEqual(info.summary.first?.hasPrefix("Crash reports, kept on your Mac."), true)
        XCTAssertNil(UpdateInfo.installed(version: "2.2.1", saved: nil, bundledNotes: markdown).date)

        // Kept between launches with the rest.
        let saved = UpdateInfo(version: "2.3.0", summary: ["A."], notesURL: nil, releaseNotes: "<ul><li>A.</li></ul>",
                               date: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(UpdateInfo(stored: saved.stored), saved)
        XCTAssertEqual(UpdateInfo.installed(version: "2.3.0", saved: saved).releaseNotes, saved.releaseNotes)
    }
}
