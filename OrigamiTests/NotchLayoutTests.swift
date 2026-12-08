// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class NotchLayoutTests: XCTestCase {
    /// A 14-inch MacBook Pro at its default scaling: 1512 × 982 points with a
    /// 185 × 32 point housing in the middle of the top edge.
    private func notched(origin: CGPoint = .zero, localAuxiliaryAreas: Bool = false) -> DisplayGeometry {
        let frame = CGRect(x: origin.x, y: origin.y, width: 1512, height: 982)
        let base = localAuxiliaryAreas ? CGPoint.zero : origin
        return DisplayGeometry(
            frame: frame,
            safeAreaTop: 32,
            auxiliaryTopLeft: CGRect(x: base.x, y: base.y + 950, width: 663.5, height: 32),
            auxiliaryTopRight: CGRect(x: base.x + 848.5, y: base.y + 950, width: 663.5, height: 32)
        )
    }

    private func plain(_ frame: CGRect) -> DisplayGeometry {
        DisplayGeometry(frame: frame)
    }

    private let external = DisplayGeometry(frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))
    private let window = CGRect(x: 100, y: 100, width: 800, height: 600)

    // MARK: Finding the notch

    func testNotchRectIsTheGapBetweenTheAuxiliaryAreas() {
        let notch = NotchLayout.notchRect(of: notched())
        XCTAssertEqual(notch, CGRect(x: 663.5, y: 950, width: 185, height: 32))
    }

    func testNotchRectFollowsADisplayThatIsNotAtTheOrigin() {
        let origin = CGPoint(x: -1512, y: 200)
        let expected = CGRect(x: -1512 + 663.5, y: 200 + 950, width: 185, height: 32)
        // Whichever coordinate space the system reports the auxiliary areas
        // in, the notch is found in global coordinates.
        XCTAssertEqual(NotchLayout.notchRect(of: notched(origin: origin)), expected)
        XCTAssertEqual(NotchLayout.notchRect(of: notched(origin: origin, localAuxiliaryAreas: true)), expected)
    }

    func testDisplayWithoutACameraHousingHasNoNotch() {
        XCTAssertNil(NotchLayout.notchRect(of: plain(CGRect(x: 0, y: 0, width: 2560, height: 1440))))
    }

    func testSafeAreaAloneIsNotANotch() {
        var display = notched()
        display.auxiliaryTopLeft = nil
        XCTAssertNil(NotchLayout.notchRect(of: display))
        display = notched()
        display.auxiliaryTopRight = nil
        XCTAssertNil(NotchLayout.notchRect(of: display))
    }

    func testAuxiliaryAreasAloneAreNotANotch() {
        var display = notched()
        display.safeAreaTop = 0
        XCTAssertNil(NotchLayout.notchRect(of: display))
    }

    func testImplausibleAuxiliaryAreasAreRejected() {
        var display = notched()
        // The two strips cover the whole edge: nothing is hidden.
        display.auxiliaryTopLeft = CGRect(x: 0, y: 950, width: 756, height: 32)
        display.auxiliaryTopRight = CGRect(x: 756, y: 950, width: 756, height: 32)
        XCTAssertNil(NotchLayout.notchRect(of: display))
        // A "notch" most of the display wide is not a camera housing.
        display.auxiliaryTopLeft = CGRect(x: 0, y: 950, width: 100, height: 32)
        display.auxiliaryTopRight = CGRect(x: 1412, y: 950, width: 100, height: 32)
        XCTAssertNil(NotchLayout.notchRect(of: display))
        display.auxiliaryTopLeft = CGRect(x: 0, y: 950, width: 0, height: 32)
        XCTAssertNil(NotchLayout.notchRect(of: display))
    }

    func testNotchDisplayIndex() {
        XCTAssertEqual(NotchLayout.notchDisplayIndex(in: [notched(), external]), 0)
        XCTAssertEqual(NotchLayout.notchDisplayIndex(in: [plain(CGRect(x: 0, y: 0, width: 2560, height: 1440)),
                                                          notched(origin: CGPoint(x: 2560, y: 0))]), 1)
        XCTAssertNil(NotchLayout.notchDisplayIndex(in: [external]))
        XCTAssertNil(NotchLayout.notchDisplayIndex(in: []))
    }

    // MARK: Which display

    func testWindowBelongsToTheDisplayHoldingItsCentre() {
        let displays = [notched(), external]
        XCTAssertEqual(NotchLayout.displayIndex(containing: window, in: displays), 0)
        XCTAssertEqual(NotchLayout.displayIndex(containing: CGRect(x: 2000, y: 100, width: 800, height: 600), in: displays), 1)
        // Straddling the seam: the centre decides.
        XCTAssertEqual(NotchLayout.displayIndex(containing: CGRect(x: 1200, y: 100, width: 800, height: 600), in: displays), 1)
        XCTAssertEqual(NotchLayout.displayIndex(containing: CGRect(x: 1000, y: 100, width: 800, height: 600), in: displays), 0)
    }

    func testWindowMostlyOffScreenBelongsToTheDisplayItOverlapsMost() {
        let displays = [notched(), external]
        // Centre below every display, a sliver still showing on one of them.
        XCTAssertEqual(NotchLayout.displayIndex(containing: CGRect(x: 100, y: -700, width: 800, height: 800), in: displays), 0)
        XCTAssertEqual(NotchLayout.displayIndex(containing: CGRect(x: 2000, y: -700, width: 800, height: 800), in: displays), 1)
        XCTAssertNil(NotchLayout.displayIndex(containing: CGRect(x: -5000, y: -5000, width: 100, height: 100), in: displays))
    }

    // MARK: Placement

    func testAutomaticUsesTheNotchForAGestureOnTheNotchedDisplay() {
        let placement = NotchLayout.gesturePlacement(style: .automatic,
                                                     windowFrame: window,
                                                     displays: [notched(), external],
                                                     isFullScreen: false)
        XCTAssertEqual(placement, .notch(displayIndex: 0))
    }

    func testAutomaticFallsBackToFloatingOnADisplayWithoutANotch() {
        let onExternal = NotchLayout.gesturePlacement(style: .automatic,
                                                      windowFrame: CGRect(x: 2000, y: 100, width: 800, height: 600),
                                                      displays: [notched(), external],
                                                      isFullScreen: false)
        XCTAssertEqual(onExternal, .floating)

        let onDesktopMac = NotchLayout.gesturePlacement(style: .automatic,
                                                        windowFrame: window,
                                                        displays: [plain(CGRect(x: 0, y: 0, width: 2560, height: 1440))],
                                                        isFullScreen: false)
        XCTAssertEqual(onDesktopMac, .floating)
    }

    func testAutomaticFallsBackToFloatingInFullScreen() {
        let placement = NotchLayout.gesturePlacement(style: .automatic,
                                                     windowFrame: window,
                                                     displays: [notched()],
                                                     isFullScreen: true)
        XCTAssertEqual(placement, .floating)
    }

    func testAutomaticFallsBackToFloatingWhenTheWindowIsOnNoDisplay() {
        let placement = NotchLayout.gesturePlacement(style: .automatic,
                                                     windowFrame: CGRect(x: -5000, y: -5000, width: 100, height: 100),
                                                     displays: [notched()],
                                                     isFullScreen: false)
        XCTAssertEqual(placement, .floating)
    }

    func testFloatingAndOffNeverUseTheNotch() {
        let floating = NotchLayout.gesturePlacement(style: .floating,
                                                    windowFrame: window,
                                                    displays: [notched()],
                                                    isFullScreen: false)
        XCTAssertEqual(floating, .floating)
        let off = NotchLayout.gesturePlacement(style: .off,
                                               windowFrame: window,
                                               displays: [notched()],
                                               isFullScreen: false)
        XCTAssertEqual(off, .hidden)
    }

    func testStatusConfirmationsAppearOnlyInANotch() {
        let desk = plain(CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let displays = [desk, notched(origin: CGPoint(x: 2560, y: 0))]
        XCTAssertEqual(NotchLayout.statusPlacement(style: .automatic, displays: displays, isFullScreen: false),
                       .notch(displayIndex: 1))
        XCTAssertEqual(NotchLayout.statusPlacement(style: .automatic, displays: [desk], isFullScreen: false), .hidden)
        XCTAssertEqual(NotchLayout.statusPlacement(style: .automatic, displays: displays, isFullScreen: true), .hidden)
        XCTAssertEqual(NotchLayout.statusPlacement(style: .floating, displays: displays, isFullScreen: false), .hidden)
        XCTAssertEqual(NotchLayout.statusPlacement(style: .off, displays: displays, isFullScreen: false), .hidden)
    }

    // MARK: Frames

    func testPillIsCentredOnTheNotchAndHangsFromTheTopEdge() throws {
        for origin in [CGPoint.zero, CGPoint(x: -1512, y: 200)] {
            let display = notched(origin: origin)
            let notch = try XCTUnwrap(NotchLayout.notchRect(of: display))
            let widths: [CGFloat] = [0, 60, 133.5, 250, 5000]
            for contentWidth in widths {
                let pill = NotchLayout.pillFrame(notch: notch, contentWidth: contentWidth, display: display)
                XCTAssertEqual(pill.midX, notch.midX, accuracy: 0.001)
                XCTAssertEqual(pill.maxY, display.frame.maxY, accuracy: 0.001)
                XCTAssertEqual(pill.height, notch.height + NotchLayout.lipHeight, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(pill.width, notch.width)
                XCTAssertTrue(display.frame.contains(pill))
            }
        }
    }

    func testPillGrowsWithItsLabelUpToALimit() throws {
        let display = notched()
        let notch = try XCTUnwrap(NotchLayout.notchRect(of: display))
        let short = NotchLayout.pillSize(notch: notch, contentWidth: 40, displayWidth: display.frame.width)
        let long = NotchLayout.pillSize(notch: notch, contentWidth: 300, displayWidth: display.frame.width)
        let huge = NotchLayout.pillSize(notch: notch, contentWidth: 5000, displayWidth: display.frame.width)
        // A short label still reaches a little past the notch on both sides.
        XCTAssertEqual(short.width, notch.width + 2 * NotchLayout.minimumSideGrowth)
        XCTAssertEqual(long.width, 300 + 2 * NotchLayout.horizontalPadding)
        XCTAssertEqual(huge.width, NotchLayout.maximumPillWidth)
    }

    func testPanelHoldsTheWidestPillOnWholePointsInsideTheDisplay() throws {
        for origin in [CGPoint.zero, CGPoint(x: -1512, y: 200)] {
            let display = notched(origin: origin)
            let notch = try XCTUnwrap(NotchLayout.notchRect(of: display))
            let panel = NotchLayout.panelFrame(notch: notch, display: display)
            let widest = NotchLayout.pillFrame(notch: notch, contentWidth: 5000, display: display)
                .insetBy(dx: -NotchLayout.shoulderRadius, dy: 0)

            XCTAssertEqual(panel, panel.integral)
            XCTAssertEqual(panel.maxY, display.frame.maxY)
            XCTAssertTrue(display.frame.contains(panel))
            XCTAssertTrue(panel.contains(widest))
            XCTAssertGreaterThanOrEqual(widest.minY - panel.minY, NotchLayout.overshootAllowance)

            // The view centres the pill on this offset; it must land exactly
            // on the notch even though the panel is on whole points.
            let anchor = NotchLayout.anchorX(notch: notch, panel: panel)
            XCTAssertEqual(panel.minX + anchor, notch.midX, accuracy: 0.001)
        }
    }

    func testPanelStaysInsideANarrowDisplay() throws {
        let display = DisplayGeometry(
            frame: CGRect(x: 0, y: 0, width: 400, height: 300),
            safeAreaTop: 32,
            auxiliaryTopLeft: CGRect(x: 0, y: 268, width: 120, height: 32),
            auxiliaryTopRight: CGRect(x: 280, y: 268, width: 120, height: 32)
        )
        let notch = try XCTUnwrap(NotchLayout.notchRect(of: display))
        let panel = NotchLayout.panelFrame(notch: notch, display: display)
        XCTAssertTrue(display.frame.contains(panel))
        let pill = NotchLayout.pillFrame(notch: notch, contentWidth: 5000, display: display)
        XCTAssertTrue(display.frame.contains(pill.insetBy(dx: -NotchLayout.shoulderRadius, dy: 0)))
        XCTAssertEqual(pill.midX, notch.midX, accuracy: 0.001)
    }
}

final class HUDStyleSettingsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "OrigamiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testDefaultIsAutomatic() {
        let settings = AppSettings(defaults: freshDefaults())
        XCTAssertEqual(settings.hudStyle, .automatic)
        XCTAssertTrue(settings.showHUD)
    }

    func testIndicatorSwitchedOffBeforeTheStyleExistedStaysOff() {
        let defaults = freshDefaults()
        defaults.set(false, forKey: AppSettings.Key.showHUD)
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.hudStyle, .off)
        XCTAssertFalse(settings.showHUD)
    }

    func testIndicatorSwitchedOnBeforeTheStyleExistedBecomesAutomatic() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: AppSettings.Key.showHUD)
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .automatic)
    }

    func testStylePersistsAndKeepsTheOldKeyInStep() {
        let defaults = freshDefaults()
        let first = AppSettings(defaults: defaults)
        first.hudStyle = .floating
        XCTAssertEqual(defaults.string(forKey: AppSettings.Key.hudStyle), "floating")
        XCTAssertTrue(defaults.bool(forKey: AppSettings.Key.showHUD))
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .floating)

        first.hudStyle = .off
        XCTAssertFalse(defaults.bool(forKey: AppSettings.Key.showHUD))
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .off)
    }

    func testTheOldSwitchMapsOntoTheStyle() {
        let settings = AppSettings(defaults: freshDefaults())
        settings.hudStyle = .floating
        // Already on: the chosen style is kept.
        settings.showHUD = true
        XCTAssertEqual(settings.hudStyle, .floating)
        settings.showHUD = false
        XCTAssertEqual(settings.hudStyle, .off)
        settings.showHUD = true
        XCTAssertEqual(settings.hudStyle, .automatic)
    }

    func testAnOlderVersionChangingTheSwitchWins() {
        let defaults = freshDefaults()
        let current = AppSettings(defaults: defaults)
        current.hudStyle = .floating
        // An earlier version only knows the boolean.
        defaults.set(false, forKey: AppSettings.Key.showHUD)
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .off)
        defaults.set(true, forKey: AppSettings.Key.showHUD)
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .floating)

        current.hudStyle = .off
        defaults.set(true, forKey: AppSettings.Key.showHUD)
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .automatic)
    }

    func testUnknownStoredStyleFallsBackToTheSwitch() {
        let defaults = freshDefaults()
        defaults.set("sideways", forKey: AppSettings.Key.hudStyle)
        XCTAssertEqual(AppSettings(defaults: defaults).hudStyle, .automatic)
    }
}
