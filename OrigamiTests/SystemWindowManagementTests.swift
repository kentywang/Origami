// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class StageManagerStateTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 25, width: 1440, height: 805)

    func testOffWhenThePreferencesAreMissing() {
        let state = StageManagerState(windowManager: [:], dock: [:])
        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.reservesStrip)
        XCTAssertEqual(state.stripEdge, .left)
    }

    func testOnWithRecentAppsShown() {
        let state = StageManagerState(windowManager: ["GloballyEnabled": true, "AutoHide": false], dock: [:])
        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.reservesStrip)
    }

    func testOnWithoutTheAutoHideKeyShowsTheStrip() {
        XCTAssertTrue(StageManagerState(windowManager: ["GloballyEnabled": true], dock: [:]).reservesStrip)
    }

    func testHiddenStripIsNotReserved() {
        let state = StageManagerState(windowManager: ["GloballyEnabled": true, "AutoHide": true], dock: [:])
        XCTAssertTrue(state.isEnabled)
        XCTAssertFalse(state.reservesStrip)
    }

    func testStripSettingAloneDoesNotTurnStageManagerOn() {
        XCTAssertFalse(StageManagerState(windowManager: ["AutoHide": false], dock: [:]).reservesStrip)
    }

    func testValuesOfTheWrongTypeCountAsMissing() {
        let state = StageManagerState(windowManager: ["GloballyEnabled": "yes"], dock: ["orientation": 3])
        XCTAssertFalse(state.isEnabled)
        XCTAssertEqual(state.stripEdge, .left)
    }

    func testStripMovesToTheRightWhenTheDockIsOnTheLeft() {
        let on: [String: Any] = ["GloballyEnabled": true]
        XCTAssertEqual(StageManagerState(windowManager: on, dock: ["orientation": "left"]).stripEdge, .right)
        XCTAssertEqual(StageManagerState(windowManager: on, dock: ["orientation": "bottom"]).stripEdge, .left)
        XCTAssertEqual(StageManagerState(windowManager: on, dock: ["orientation": "right"]).stripEdge, .left)
    }

    func testNoStripMeansNothingChanges() {
        let off = StageManagerState()
        XCTAssertNil(off.stripZone(in: visible))
        XCTAssertEqual(off.snapArea(in: visible), visible)
        let frame = SnapTarget.leftHalf.frame(in: visible)
        XCTAssertEqual(off.fit(frame, in: visible), frame)
    }

    func testStripZoneAndSnapAreaOnTheLeft() {
        let state = StageManagerState(isEnabled: true, showsRecentApps: true, stripEdge: .left)
        XCTAssertEqual(state.stripZone(in: visible), CGRect(x: 0, y: 25, width: 190, height: 805))
        XCTAssertEqual(state.snapArea(in: visible), CGRect(x: 190, y: 25, width: 1250, height: 805))
    }

    func testStripZoneAndSnapAreaOnTheRight() {
        let state = StageManagerState(isEnabled: true, showsRecentApps: true, stripEdge: .right)
        XCTAssertEqual(state.stripZone(in: visible), CGRect(x: 1250, y: 25, width: 190, height: 805))
        XCTAssertEqual(state.snapArea(in: visible), CGRect(x: 0, y: 25, width: 1250, height: 805))
    }

    func testStripTakesAtMostAQuarterOfANarrowDisplay() {
        let state = StageManagerState(isEnabled: true, showsRecentApps: true)
        let portrait = CGRect(x: -600, y: 0, width: 600, height: 1000)
        XCTAssertEqual(state.stripZone(in: portrait)?.width, 150)
        XCTAssertEqual(state.snapArea(in: portrait), CGRect(x: -450, y: 0, width: 450, height: 1000))
    }

    func testEverySnapTargetIsFittedBesideTheStrip() {
        for edge in [StageManagerState.StripEdge.left, .right] {
            let state = StageManagerState(isEnabled: true, showsRecentApps: true, stripEdge: edge)
            let area = state.snapArea(in: visible)
            guard let strip = state.stripZone(in: visible) else { return XCTFail("no strip") }
            for target in SnapTarget.allCases {
                let fitted = state.fit(target.frame(in: visible), in: visible)
                // The same target, worked out for the smaller area.
                let expected = target.frame(in: area)
                XCTAssertEqual(fitted.minX, expected.minX, accuracy: 0.001, "\(target) \(edge)")
                XCTAssertEqual(fitted.width, expected.width, accuracy: 0.001, "\(target) \(edge)")
                XCTAssertEqual(fitted.minY, expected.minY, "\(target) \(edge)")
                XCTAssertEqual(fitted.height, expected.height, "\(target) \(edge)")
                XCTAssertFalse(fitted.insetBy(dx: 0.01, dy: 0.01).intersects(strip), "\(target) \(edge)")
            }
        }
    }

    func testFittingWorksOnADisplayWithNegativeCoordinates() {
        let state = StageManagerState(isEnabled: true, showsRecentApps: true)
        let left = CGRect(x: -1920, y: -155, width: 1920, height: 1055)
        let fitted = state.fit(SnapTarget.rightHalf.frame(in: left), in: left)
        XCTAssertEqual(fitted, CGRect(x: -865, y: -155, width: 865, height: 1055))
    }

    func testPointOverTheStripOfItsOwnDisplay() {
        let screens = ScreenLayout(screens: [
            ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: visible),
            ScreenLayout.Screen(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                                visibleFrame: CGRect(x: 1440, y: 25, width: 1920, height: 1055)),
        ])
        let state = StageManagerState(isEnabled: true, showsRecentApps: true)
        XCTAssertTrue(state.isOverStrip(CGPoint(x: 100, y: 400), screens: screens))
        XCTAssertFalse(state.isOverStrip(CGPoint(x: 300, y: 400), screens: screens))
        // Each display has its own strip.
        XCTAssertTrue(state.isOverStrip(CGPoint(x: 1500, y: 400), screens: screens))
        // The menu bar is not part of it.
        XCTAssertFalse(state.isOverStrip(CGPoint(x: 100, y: 10), screens: screens))
        XCTAssertFalse(StageManagerState().isOverStrip(CGPoint(x: 100, y: 400), screens: screens))
        XCTAssertFalse(state.isOverStrip(CGPoint(x: 100, y: 400), screens: ScreenLayout()))
    }

    func testSnapFrameIsFittedOnTheDisplayItIsFor() {
        let second = CGRect(x: 1440, y: 25, width: 1920, height: 1055)
        let screens = ScreenLayout(screens: [
            ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: visible),
            ScreenLayout.Screen(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleFrame: second),
        ])
        let state = StageManagerState(isEnabled: true, showsRecentApps: true)
        let snap = SnapTarget.leftHalf.frame(in: second)
        XCTAssertEqual(state.fit(snap, screens: screens), CGRect(x: 1630, y: 25, width: 865, height: 1055))
        XCTAssertEqual(StageManagerState().fit(snap, screens: screens), snap)
        XCTAssertEqual(state.fit(snap, screens: ScreenLayout()), snap)
    }
}

final class WindowTilingTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 25, width: 1440, height: 805)

    func testExactTilesAreRecognised() {
        for target in SnapTarget.allCases {
            XCTAssertEqual(WindowTiling.tile(of: target.frame(in: visible), in: visible), target)
        }
    }

    func testTilesWithASmallMarginAreRecognised() {
        // The gap macOS can leave around tiled windows.
        for target in SnapTarget.allCases {
            let frame = target.frame(in: visible).insetBy(dx: 8, dy: 8)
            XCTAssertEqual(WindowTiling.tile(of: frame, in: visible), target, "\(target)")
        }
    }

    func testOrdinaryWindowsAreNotTiles() {
        XCTAssertNil(WindowTiling.tile(of: CGRect(x: 200, y: 150, width: 700, height: 500), in: visible))
        // Left half, but pulled 40 points away from the edge.
        XCTAssertNil(WindowTiling.tile(of: CGRect(x: 40, y: 25, width: 720, height: 805), in: visible))
        // Left half in width, but not full height.
        XCTAssertNil(WindowTiling.tile(of: CGRect(x: 0, y: 25, width: 720, height: 600), in: visible))
    }

    func testEmptyRectanglesAreNotTiles() {
        XCTAssertNil(WindowTiling.tile(of: .zero, in: visible))
        XCTAssertNil(WindowTiling.tile(of: visible, in: .zero))
    }

    func testTilesOnASecondDisplayWithNegativeCoordinates() {
        let above = CGRect(x: 80, y: -695, width: 1280, height: 695)
        let screens = ScreenLayout(screens: [
            ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: visible),
            ScreenLayout.Screen(frame: CGRect(x: 80, y: -720, width: 1280, height: 720), visibleFrame: above),
        ])
        let frame = SnapTarget.topRight.frame(in: above)
        XCTAssertEqual(WindowTiling.tile(of: frame, screens: screens, stage: StageManagerState()), .topRight)
        // The same rectangle is not a tile of the primary display.
        XCTAssertNil(WindowTiling.tile(of: frame, in: visible))
    }

    func testTilesBesideTheStageManagerStripAreRecognised() {
        let screens = ScreenLayout(screens: [
            ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: visible),
        ])
        let stage = StageManagerState(isEnabled: true, showsRecentApps: true)
        let beside = SnapTarget.leftHalf.frame(in: stage.snapArea(in: visible))
        XCTAssertEqual(WindowTiling.tile(of: beside, screens: screens, stage: stage), .leftHalf)
        XCTAssertNil(WindowTiling.tile(of: beside, screens: screens, stage: StageManagerState()))
        // A tile of the whole visible area still counts with Stage Manager on.
        XCTAssertEqual(WindowTiling.tile(of: visible, screens: screens, stage: stage), .maximize)
    }

    func testNoDisplaysMeansNoTile() {
        XCTAssertNil(WindowTiling.tile(of: visible, screens: ScreenLayout(), stage: StageManagerState()))
    }
}

final class TileBreakawayTests: XCTestCase {
    func testAWindowThatIsNotTiledFollowsAtOnce() {
        var breakaway = TileBreakaway(isTiled: false)
        XCTAssertFalse(breakaway.isHolding)
        XCTAssertEqual(breakaway.pass(WindowDelta(dx: 0.5)), WindowDelta(dx: 0.5))
    }

    func testATiledWindowIgnoresABrush() {
        var breakaway = TileBreakaway(isTiled: true)
        for _ in 0..<5 {
            XCTAssertNil(breakaway.pass(WindowDelta(dx: 2, dy: -1)))
        }
        XCTAssertTrue(breakaway.isHolding)
    }

    func testADeliberateMoveReleasesEverythingHeldBack() {
        var breakaway = TileBreakaway(isTiled: true)
        XCTAssertNil(breakaway.pass(WindowDelta(dx: 5)))
        XCTAssertNil(breakaway.pass(WindowDelta(dx: 5)))
        XCTAssertEqual(breakaway.pass(WindowDelta(dx: 5, dy: 1)), WindowDelta(dx: 15, dy: 1))
        XCTAssertFalse(breakaway.isHolding)
        // From then on the window follows every delta.
        XCTAssertEqual(breakaway.pass(WindowDelta(dx: 1)), WindowDelta(dx: 1))
    }

    func testAPinchReleasesOnTheTravelOfOneEdge() {
        var breakaway = TileBreakaway(isTiled: true)
        // Right edge pushed out, left edge still.
        XCTAssertNil(breakaway.pass(WindowDelta(dw: 8)))
        XCTAssertEqual(breakaway.pass(WindowDelta(dw: 6)), WindowDelta(dw: 14))
    }

    func testASymmetricPinchReleasesToo() {
        var breakaway = TileBreakaway(isTiled: true)
        // Both edges move in by 7: dx +7, width -14.
        XCTAssertNil(breakaway.pass(WindowDelta(dx: 7, dw: -14)))
        XCTAssertNotNil(breakaway.pass(WindowDelta(dx: 7, dw: -14)))
    }

    func testBackAndForthDoesNotAddUp() {
        var breakaway = TileBreakaway(isTiled: true)
        for _ in 0..<20 {
            XCTAssertNil(breakaway.pass(WindowDelta(dx: 6)))
            XCTAssertNil(breakaway.pass(WindowDelta(dx: -6)))
        }
    }
}
