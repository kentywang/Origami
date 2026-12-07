// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import XCTest
@testable import Origami

@available(macOS 13.0, *)
final class OrigamiIntentTests: XCTestCase {
    func testNoIntentBringsTheAppToTheFront() {
        XCTAssertFalse(PauseOrigamiIntent.openAppWhenRun)
        XCTAssertFalse(ResumeOrigamiIntent.openAppWhenRun)
        XCTAssertFalse(ToggleOrigamiIntent.openAppWhenRun)
        XCTAssertFalse(GetOrigamiStatusIntent.openAppWhenRun)
        XCTAssertFalse(SetWindowSizeIntent.openAppWhenRun)
    }

    func testEveryStatusHasAName() {
        for status in OrigamiStatus.allCases {
            XCTAssertNotNil(OrigamiStatus.caseDisplayRepresentations[status], "\(status)")
        }
    }

    func testTheFourActionsAreOfferedAsShortcuts() {
        XCTAssertEqual(OrigamiShortcuts.appShortcuts.count, 4)
    }
}
