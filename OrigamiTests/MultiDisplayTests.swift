// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

/// Display arrangements that are easy to get wrong: displays above, below
/// and to the left of the primary one (negative coordinates in one space or
/// the other), displays of different sizes, and Retina beside non-Retina.
///
/// Every arrangement is written the way AppKit reports it (origin at the
/// bottom-left of the primary display, y up) and checked in Accessibility
/// coordinates (origin at the top-left of the primary display, y down).
final class MultiDisplayTests: XCTestCase {
    /// 1440×900 primary display: menu bar 25 high, Dock 70 high.
    private static let primary = (frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805))
    /// The same display with the Dock hidden.
    private static let primaryNoDock = (frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))

    /// A 1280×720 display centred above the primary one, with its own menu bar.
    private static let above = (frame: CGRect(x: 80, y: 900, width: 1280, height: 720),
                                visibleFrame: CGRect(x: 80, y: 900, width: 1280, height: 695))
    /// A 1920×1080 display below the primary one, with its own menu bar.
    private static let below = (frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080),
                                visibleFrame: CGRect(x: 0, y: -1080, width: 1920, height: 1055))
    /// A 1920×1080 display to the left, bottoms aligned.
    private static let left = (frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                               visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))

    private func layout(_ screens: (frame: CGRect, visibleFrame: CGRect)...) -> ScreenLayout {
        ScreenLayout(cocoaScreens: screens)
    }

    private final class Window: WindowHandle {
        var frame: CGRect
        init(frame: CGRect) { self.frame = frame }
        func currentFrame() -> CGRect? { frame }
        func setOrigin(_ origin: CGPoint) -> Bool {
            frame.origin = CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
            return true
        }
        func setSize(_ size: CGSize) -> Bool {
            frame.size = CGSize(width: size.width.rounded(), height: size.height.rounded())
            return true
        }
    }

    // MARK: Conversion

    func testDisplayAboveThePrimaryHasNegativeY() {
        let layout = layout(Self.primary, Self.above)
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: 80, y: -720, width: 1280, height: 720))
        // Its menu bar is at its own top, which is the far side from the primary display.
        XCTAssertEqual(layout.screens[1].visibleFrame, CGRect(x: 80, y: -695, width: 1280, height: 695))
    }

    func testDisplayBelowThePrimaryStartsAtItsHeight() {
        let layout = layout(Self.primary, Self.below)
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: 0, y: 900, width: 1920, height: 1080))
        XCTAssertEqual(layout.screens[1].visibleFrame, CGRect(x: 0, y: 925, width: 1920, height: 1055))
    }

    func testDisplayToTheLeftHasNegativeX() {
        let layout = layout(Self.primary, Self.left)
        // Taller than the primary display with bottoms aligned, so it also
        // reaches 180 above it.
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: -1920, y: -180, width: 1920, height: 1080))
        XCTAssertEqual(layout.screens[1].visibleFrame, CGRect(x: -1920, y: -155, width: 1920, height: 1055))
    }

    func testConversionUsesThePrimaryHeightForEveryDisplay() {
        // A window 100 below the top of each display, as AppKit would
        // describe it, lands 100 below that display's top in AX coordinates.
        let layout = layout(Self.primary, Self.above, Self.below, Self.left)
        let primaryHeight = Self.primary.frame.height
        for (index, cocoa) in [Self.primary, Self.above, Self.below, Self.left].enumerated() {
            let window = CGRect(x: cocoa.frame.minX + 50, y: cocoa.frame.maxY - 100 - 300, width: 400, height: 300)
            let converted = ScreenLayout.flip(window, primaryHeight: primaryHeight)
            XCTAssertEqual(converted.minY, layout.screens[index].frame.minY + 100, "display \(index)")
            XCTAssertEqual(converted.minX, layout.screens[index].frame.minX + 50, "display \(index)")
            XCTAssertEqual(ScreenLayout.flip(converted, primaryHeight: primaryHeight), window)
        }
    }

    func testPointConversionMatchesRectConversion() {
        let rect = CGRect(x: -700, y: 1200, width: 300, height: 200)
        let flipped = ScreenLayout.flip(rect, primaryHeight: 900)
        // The top-left corner in AX coordinates is the AppKit top-left corner, flipped.
        XCTAssertEqual(ScreenLayout.flip(CGPoint(x: rect.minX, y: rect.maxY), primaryHeight: 900), flipped.origin)
    }

    // MARK: Finding the display

    func testPointsWithNegativeCoordinatesFindTheirDisplay() {
        let layout = layout(Self.primary, Self.above, Self.below, Self.left)
        XCTAssertEqual(layout.screen(containing: CGPoint(x: 700, y: 450)), layout.screens[0])
        XCTAssertEqual(layout.screen(containing: CGPoint(x: 700, y: -1)), layout.screens[1])
        XCTAssertEqual(layout.screen(containing: CGPoint(x: 700, y: 900)), layout.screens[2])
        XCTAssertEqual(layout.screen(containing: CGPoint(x: -1, y: 450)), layout.screens[3])
        // Beside the narrower display above: no display there.
        XCTAssertNil(layout.screen(containing: CGPoint(x: 40, y: -300)))
    }

    func testWindowStraddlingTwoDisplaysBelongsToTheOneHoldingItsCentre() {
        let layout = layout(Self.primary, Self.left)
        XCTAssertEqual(layout.screen(forWindow: CGRect(x: -500, y: 100, width: 800, height: 500)), layout.screens[1])
        XCTAssertEqual(layout.screen(forWindow: CGRect(x: -300, y: 100, width: 800, height: 500)), layout.screens[0])
    }

    // MARK: Snapping

    func testSnapOnADisplayToTheLeft() {
        let layout = layout(Self.primary, Self.left)
        // Its outer (left) edge snaps.
        let snap = layout.snap(at: CGPoint(x: -1918, y: 400))
        XCTAssertEqual(snap?.target, .leftHalf)
        XCTAssertEqual(snap?.frame, CGRect(x: -1920, y: -155, width: 960, height: 1055))
        // Its right edge is shared with the primary display and does not.
        XCTAssertNil(layout.snap(at: CGPoint(x: -3, y: 400)))
        XCTAssertNil(layout.snap(at: CGPoint(x: 3, y: 400)))
        // Above the top of the primary display the same edge leads nowhere,
        // so there it snaps.
        XCTAssertEqual(layout.snap(at: CGPoint(x: -3, y: -50))?.target, .rightHalf)
    }

    func testSnapOnADisplayAbove() {
        let layout = layout(Self.primary, Self.above)
        let snap = layout.snap(at: CGPoint(x: 700, y: -718))
        XCTAssertEqual(snap?.target, .maximize)
        XCTAssertEqual(snap?.frame, CGRect(x: 80, y: -695, width: 1280, height: 695))
        // The top of the primary display is shared where the upper display
        // sits over it…
        XCTAssertNil(layout.snap(at: CGPoint(x: 700, y: 2)))
        // …and is an outer edge beside it.
        XCTAssertEqual(layout.snap(at: CGPoint(x: 1400, y: 2))?.target, .topRight)
        XCTAssertEqual(layout.snap(at: CGPoint(x: 20, y: 2))?.target, .topLeft)
    }

    func testSnapOnADisplayBelow() {
        let layout = layout(Self.primary, Self.below)
        // The lower display is wider: its top edge is free beyond the
        // primary display's right end.
        XCTAssertEqual(layout.snap(at: CGPoint(x: 1700, y: 903))?.target, .maximize)
        XCTAssertNil(layout.snap(at: CGPoint(x: 700, y: 903)))
        let right = layout.snap(at: CGPoint(x: 1918, y: 1500))
        XCTAssertEqual(right?.target, .rightHalf)
        XCTAssertEqual(right?.frame, CGRect(x: 960, y: 925, width: 960, height: 1055))
    }

    func testSnapFramesStayInsideTheirDisplayOnEverySide() {
        let layout = layout(Self.primary, Self.above, Self.below, Self.left)
        for screen in layout.screens {
            for target in SnapTarget.allCases {
                let frame = target.frame(in: screen.visibleFrame)
                XCTAssertTrue(screen.visibleFrame.contains(frame), "\(target) on \(screen.frame)")
            }
        }
    }

    // MARK: Mixed scale factors

    /// A Retina display and a standard one share one coordinate space,
    /// measured in points; the scale factor never enters into it. What
    /// matters is that frames are whole points, which is all the
    /// Accessibility API takes.
    func testHalvesOfAnOddWidthStayOnTheDisplayOnceRounded() {
        // 1512×982 points (a 3024×1964 pixel panel) beside a standard
        // display given an odd width, so that half of it is not a whole point.
        let layout = layout((frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                             visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944)),
                            (frame: CGRect(x: 1512, y: -229, width: 2561, height: 1440),
                             visibleFrame: CGRect(x: 1512, y: -229, width: 2561, height: 1415)))
        let visible = layout.screens[1].visibleFrame
        let leftHalf = SnapTarget.leftHalf.frame(in: visible).integral
        let rightHalf = SnapTarget.rightHalf.frame(in: visible).integral
        XCTAssertTrue(visible.contains(leftHalf))
        XCTAssertTrue(visible.contains(rightHalf))
        XCTAssertEqual(leftHalf.minX, visible.minX)
        XCTAssertEqual(rightHalf.maxX, visible.maxX)
        XCTAssertLessThanOrEqual(abs(leftHalf.maxX - rightHalf.minX), 1)
    }

    // MARK: Keeping windows reachable

    func testWindowOnADisplayWithNegativeCoordinatesIsLeftAlone() {
        let layout = layout(Self.primary, Self.above, Self.left)
        for frame in [CGRect(x: 200, y: -600, width: 600, height: 400),
                      CGRect(x: -1800, y: -100, width: 600, height: 400)] {
            XCTAssertEqual(layout.clampedOrigin(for: frame), frame.origin)
        }
    }

    func testWindowBetweenStackedDisplaysGoesToTheNearerOne() {
        let layout = layout(Self.primary, Self.below)
        // The title bar may rest no lower than 802 on the primary display
        // (above the Dock) and no higher than 925 on the lower one (below
        // its menu bar).
        XCTAssertEqual(layout.clampedOrigin(for: CGRect(x: 300, y: 820, width: 600, height: 400)).y, 802)
        XCTAssertEqual(layout.clampedOrigin(for: CGRect(x: 300, y: 910, width: 600, height: 400)).y, 925)
    }

    // MARK: Dragging across displays

    /// Moves `window` by `step` at a time, as a steady drag does, and
    /// returns where it ends up.
    private func drag(_ window: Window,
                      model: inout WindowFrameModel,
                      by step: WindowDelta,
                      times: Int,
                      screens: ScreenLayout) {
        for _ in 0..<times {
            _ = model.apply(step, to: window, screens: screens)
        }
    }

    func testSteadyDragCarriesAWindowToTheDisplayBelowAndBack() {
        let layout = layout(Self.primary, Self.below)
        let window = Window(frame: CGRect(x: 300, y: 300, width: 600, height: 400))
        var model = WindowFrameModel(frame: window.frame)

        // Past the Dock and the lower display's menu bar, three points at a time.
        drag(window, model: &model, by: WindowDelta(dy: 3), times: 260, screens: layout)
        XCTAssertGreaterThan(window.frame.minY, 925, "The window must not stay stuck above the Dock")
        XCTAssertEqual(layout.screen(forWindow: window.frame), layout.screens[1])

        drag(window, model: &model, by: WindowDelta(dy: -3), times: 300, screens: layout)
        XCTAssertLessThan(window.frame.minY, 802)
        XCTAssertEqual(layout.screen(forWindow: window.frame), layout.screens[0])
    }

    func testSteadyDragCarriesAWindowToTheDisplayAboveAndBack() {
        let layout = layout(Self.primaryNoDock, Self.above)
        let window = Window(frame: CGRect(x: 400, y: 200, width: 600, height: 400))
        var model = WindowFrameModel(frame: window.frame)

        drag(window, model: &model, by: WindowDelta(dy: -2), times: 300, screens: layout)
        XCTAssertLessThan(window.frame.minY, -28, "The window must cross the primary display's menu bar")
        XCTAssertGreaterThanOrEqual(window.frame.minY, -695, "Never under the upper display's menu bar")

        drag(window, model: &model, by: WindowDelta(dy: 2), times: 300, screens: layout)
        XCTAssertGreaterThanOrEqual(window.frame.minY, 25)
    }

    func testNarrowWindowCrossesBetweenSideBySideDisplays() {
        let layout = layout(Self.primary, Self.left)
        // Too narrow to keep 80 points on each display at once.
        let window = Window(frame: CGRect(x: 300, y: 300, width: 100, height: 300))
        var model = WindowFrameModel(frame: window.frame)

        drag(window, model: &model, by: WindowDelta(dx: -2), times: 300, screens: layout)
        XCTAssertLessThan(window.frame.maxX, 0, "The window must not stay stuck at the shared edge")

        drag(window, model: &model, by: WindowDelta(dx: 2), times: 300, screens: layout)
        XCTAssertGreaterThan(window.frame.minX, 0)
    }

    func testWindowThatHasJustCrossedDoesNotJumpBackOnATremor() {
        let layout = layout(Self.primary, Self.below)
        let window = Window(frame: CGRect(x: 300, y: 790, width: 600, height: 400))
        var model = WindowFrameModel(frame: window.frame)
        var steps = 0
        while window.frame.minY < 925, steps < 200 {
            _ = model.apply(WindowDelta(dy: 3), to: window, screens: layout)
            steps += 1
        }
        XCTAssertEqual(window.frame.minY, 925, "Lands just under the lower display's menu bar")
        // A finger wavering by a point must not send it back over the Dock.
        _ = model.apply(WindowDelta(dy: -1), to: window, screens: layout)
        _ = model.apply(WindowDelta(dy: 1), to: window, screens: layout)
        _ = model.apply(WindowDelta(dy: -1), to: window, screens: layout)
        XCTAssertEqual(window.frame.minY, 925)
    }

    func testPushingAgainstTheOuterEdgeOfTheDesktopStillAnswersAtOnce() {
        let layout = layout(Self.primary, Self.left)
        let window = Window(frame: CGRect(x: 300, y: 300, width: 600, height: 400))
        var model = WindowFrameModel(frame: window.frame)
        // Far past the bottom of the primary display, where no display is.
        drag(window, model: &model, by: WindowDelta(dy: 20), times: 100, screens: layout)
        XCTAssertEqual(window.frame.minY, 802)
        _ = model.apply(WindowDelta(dy: -5), to: window, screens: layout)
        XCTAssertEqual(window.frame.minY, 797)
    }

    func testResizingAgainstTheMenuBarDoesNotThrowTheWindowToTheDisplayAbove() {
        let layout = layout(Self.primaryNoDock, Self.above)
        let top = CGRect(x: 400, y: 25, width: 600, height: 400)
        let window = Window(frame: top)
        var model = WindowFrameModel(frame: top)
        // Top finger travels up: top edge up, bottom edge still.
        drag(window, model: &model, by: WindowDelta(dy: -10, dh: 10), times: 60, screens: layout)
        XCTAssertEqual(window.frame, top)
    }
}
