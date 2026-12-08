// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class IgnoreSuggestionTests: XCTestCase {
    private let own = "io.github.example.Origami"

    private func suggestion(_ bundleID: String,
                            name: String = "Preview",
                            regular: Bool = true,
                            excluded: [String] = []) -> IgnoreSuggestion? {
        IgnoreSuggestion.suggestion(bundleID: bundleID,
                                    name: name,
                                    isRegularApp: regular,
                                    ownBundleID: own,
                                    excluded: excluded)
    }

    func testAnOrdinaryAppIsOfferedByName() throws {
        let row = try XCTUnwrap(suggestion("com.apple.Preview"))
        XCTAssertEqual(row.action, .turnOff)
        XCTAssertEqual(row.bundleID, "com.apple.Preview")
        XCTAssertTrue(row.title.contains("Preview"))
        XCTAssertFalse(row.toolTip.isEmpty)
    }

    func testAnIgnoredAppIsOfferedBack() throws {
        let row = try XCTUnwrap(suggestion("com.apple.Preview", excluded: ["com.apple.Preview"]))
        XCTAssertEqual(row.action, .turnBackOn)
        XCTAssertTrue(row.title.contains("Preview"))

        let off = try XCTUnwrap(suggestion("com.apple.Preview"))
        XCTAssertNotEqual(row.title, off.title)
        XCTAssertNotEqual(row.toolTip, off.toolTip)
    }

    func testSystemSettingsAndSystemAgentsAreNotOffered() {
        for bundleID in ["com.apple.systempreferences", "com.apple.loginwindow", "com.apple.dock",
                         "com.apple.controlcenter", "com.apple.SecurityAgent"] {
            XCTAssertNil(suggestion(bundleID, name: "System Settings"), bundleID)
        }
    }

    func testOrigamiItselfIsNeverOffered() {
        XCTAssertNil(suggestion(own, name: "Origami"))
        XCTAssertNil(suggestion(own, name: "Origami", excluded: [own]))
    }

    func testBackgroundAppsAreNotOffered() {
        XCTAssertNil(suggestion("com.example.agent", name: "Agent", regular: false))
    }

    func testNothingWithoutABundleIdentifier() {
        XCTAssertNil(suggestion("", name: "Mystery"))
    }

    func testFinderIsStillOffered() {
        XCTAssertEqual(suggestion("com.apple.finder", name: "Finder")?.action, .turnOff)
    }

    /// An app that is already ignored can always be switched back on from
    /// the menu, even one that would not be suggested.
    func testAnIgnoredAppCanAlwaysBeTurnedBackOn() {
        XCTAssertEqual(suggestion("com.apple.systempreferences", name: "System Settings",
                                  excluded: ["com.apple.systempreferences"])?.action, .turnBackOn)
        XCTAssertEqual(suggestion("com.example.agent", name: "Agent", regular: false,
                                  excluded: ["com.example.agent"])?.action, .turnBackOn)
    }

    func testTheBundleIdentifierStandsInForAMissingName() throws {
        let row = try XCTUnwrap(suggestion("com.example.Nameless", name: ""))
        XCTAssertTrue(row.title.contains("com.example.Nameless"))
    }

    func testChoosingTheRowChangesTheList() throws {
        let off = try XCTUnwrap(suggestion("com.apple.Preview", excluded: ["a.b"]))
        XCTAssertEqual(off.applied(to: ["a.b"]), ["a.b", "com.apple.Preview"])
        XCTAssertEqual(off.applied(to: ["com.apple.Preview"]), ["com.apple.Preview"])

        let on = try XCTUnwrap(suggestion("com.apple.Preview", excluded: ["a.b", "com.apple.Preview"]))
        XCTAssertEqual(on.applied(to: ["a.b", "com.apple.Preview"]), ["a.b"])
    }
}
