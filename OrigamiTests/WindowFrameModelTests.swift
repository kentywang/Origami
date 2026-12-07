// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

/// A window that behaves the way real ones do: integral frames, size limits,
/// an optional sizing grid, and a menu bar it cannot go under.
private final class FakeWindow: WindowHandle {
    var frame: CGRect
    var minSize = CGSize(width: 1, height: 1)
    var maxSize = CGSize(width: 100_000, height: 100_000)
    var resizable = true
    var widthGrid: CGFloat = 1
    var menuBarBottom: CGFloat = -100_000
    var isResponding = true
    private(set) var originWrites = 0
    private(set) var sizeWrites = 0
    private(set) var widthsSeen: Set<CGFloat> = []
    private(set) var leftEdges: [CGFloat] = []

    init(frame: CGRect) {
        self.frame = frame
    }

    func currentFrame() -> CGRect? {
        isResponding ? frame : nil
    }

    func setOrigin(_ origin: CGPoint) -> Bool {
        guard isResponding else { return false }
        originWrites += 1
        frame.origin = CGPoint(x: origin.x.rounded(), y: max(origin.y.rounded(), menuBarBottom))
        return true
    }

    func setSize(_ size: CGSize) -> Bool {
        guard isResponding else { return false }
        sizeWrites += 1
        guard resizable else { return true }
        var width = min(max(size.width.rounded(), minSize.width), maxSize.width)
        width = (width / widthGrid).rounded(.down) * widthGrid
        let height = min(max(size.height.rounded(), minSize.height), maxSize.height)
        frame.size = CGSize(width: width, height: height)
        widthsSeen.insert(width)
        return true
    }

    /// Call after each `apply` to record where the window came to rest.
    func noteRest() {
        leftEdges.append(frame.minX)
    }
}

final class WindowFrameModelTests: XCTestCase {
    private let screens = ScreenLayout(screens: [
        ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 2000, height: 1200),
                            visibleFrame: CGRect(x: 0, y: 25, width: 2000, height: 1100)),
    ])
    private let start = CGRect(x: 400, y: 300, width: 700, height: 500)

    private func setUpWindow() -> (FakeWindow, WindowFrameModel) {
        let window = FakeWindow(frame: start)
        return (window, WindowFrameModel(frame: start))
    }

    // U27
    func testSubPointDeltasAccumulate() {
        let (window, initial) = setUpWindow()
        var model = initial
        for _ in 0..<10 {
            _ = model.apply(WindowDelta(dx: 0.3), to: window, screens: screens)
        }
        XCTAssertEqual(window.frame, CGRect(x: 403, y: 300, width: 700, height: 500))
    }

    func testPlainMoveWritesOnlyThePosition() {
        let (window, initial) = setUpWindow()
        var model = initial
        let result = model.apply(WindowDelta(dx: 25, dy: -40), to: window, screens: screens)
        XCTAssertEqual(result, CGRect(x: 425, y: 260, width: 700, height: 500))
        XCTAssertEqual(window.sizeWrites, 0)
        XCTAssertEqual(window.originWrites, 1)
    }

    func testResizeFromEveryEdge() {
        let (window, initial) = setUpWindow()
        var model = initial
        _ = model.apply(WindowDelta(dx: -10, dy: -20, dw: 30, dh: 50), to: window, screens: screens)
        XCTAssertEqual(window.frame, CGRect(x: 390, y: 280, width: 730, height: 550))
    }

    // U28
    func testFixedSizeWindowIgnoresASpread() {
        let window = FakeWindow(frame: start)
        window.resizable = false
        var model = WindowFrameModel(frame: start, canMove: true, canResize: false)
        for _ in 0..<20 {
            _ = model.apply(WindowDelta(dx: -5, dy: -5, dw: 10, dh: 10), to: window, screens: screens)
        }
        XCTAssertEqual(window.frame, start)
        XCTAssertEqual(window.sizeWrites, 0)
        XCTAssertEqual(window.originWrites, 0)
    }

    func testFixedSizeWindowCanStillBeCarriedByTwoFingers() {
        let window = FakeWindow(frame: start)
        window.resizable = false
        var model = WindowFrameModel(frame: start, canMove: true, canResize: false)
        _ = model.apply(WindowDelta(dx: 12, dy: 7), to: window, screens: screens)
        XCTAssertEqual(window.frame.origin, CGPoint(x: 412, y: 307))
    }

    func testWindowThatLiesAboutBeingResizableDoesNotCreep() {
        // Reports a settable size, then refuses every change.
        let window = FakeWindow(frame: start)
        window.resizable = false
        var model = WindowFrameModel(frame: start)
        for _ in 0..<40 {
            _ = model.apply(WindowDelta(dx: -3, dy: -3, dw: 6, dh: 6), to: window, screens: screens)
            XCTAssertEqual(window.frame, start)
        }
    }

    // U29
    func testPinchAtMinimumWidthLeavesTheWindowAlone() {
        let (window, initial) = setUpWindow()
        window.minSize = CGSize(width: 700, height: 100)
        var model = initial
        for _ in 0..<40 {
            _ = model.apply(WindowDelta(dx: 2, dw: -4), to: window, screens: screens)
            XCTAssertEqual(window.frame.width, 700)
            XCTAssertEqual(window.frame.minX, 400, "The window must not creep sideways")
        }
        // Reversing direction responds at once: no backlog of refused motion.
        _ = model.apply(WindowDelta(dx: -5, dw: 10), to: window, screens: screens)
        XCTAssertEqual(window.frame, CGRect(x: 395, y: 300, width: 710, height: 500))
    }

    func testOnceTheLimitIsKnownTheWindowIsNotAskedAgain() {
        let (window, initial) = setUpWindow()
        window.minSize = CGSize(width: 700, height: 100)
        var model = initial
        for _ in 0..<20 {
            _ = model.apply(WindowDelta(dx: 2, dw: -4), to: window, screens: screens)
        }
        let writes = window.sizeWrites + window.originWrites
        for _ in 0..<20 {
            _ = model.apply(WindowDelta(dx: 2, dw: -4), to: window, screens: screens)
        }
        XCTAssertEqual(window.sizeWrites + window.originWrites, writes)
    }

    func testGrowingLeftwardAtMaximumWidthDoesNotPushTheWindow() {
        let (window, initial) = setUpWindow()
        window.maxSize = CGSize(width: 700, height: 100_000)
        var model = initial
        for _ in 0..<30 {
            // Left finger travels left, right finger still.
            _ = model.apply(WindowDelta(dx: -4, dw: 4), to: window, screens: screens)
            XCTAssertEqual(window.frame.minX, 400)
            XCTAssertEqual(window.frame.width, 700)
        }
    }

    func testOneAxisRefusedTheOtherStillWorks() {
        let (window, initial) = setUpWindow()
        window.minSize = CGSize(width: 700, height: 100)
        var model = initial
        for _ in 0..<10 {
            _ = model.apply(WindowDelta(dx: 2, dy: 3, dw: -4, dh: -6), to: window, screens: screens)
        }
        XCTAssertEqual(window.frame, CGRect(x: 400, y: 330, width: 700, height: 440))
    }

    // U30
    func testSizingGridIsFollowedWithoutOscillation() {
        let (window, initial) = setUpWindow()
        window.widthGrid = 7
        var model = initial
        for _ in 0..<21 {
            // Symmetric spread, one point per side per frame.
            _ = model.apply(WindowDelta(dx: -1, dw: 2), to: window, screens: screens)
            window.noteRest()
        }
        // 42 points were asked for, which is exactly six grid steps.
        XCTAssertEqual(window.frame.width, 742)
        XCTAssertEqual(window.frame.minX, 379)
        XCTAssertTrue(window.widthsSeen.allSatisfy { $0.truncatingRemainder(dividingBy: 7) == 0 })
        // The left edge only ever travels left: no back-and-forth.
        for (earlier, later) in zip(window.leftEdges, window.leftEdges.dropFirst()) {
            XCTAssertLessThanOrEqual(later, earlier)
        }
        // And it never runs ahead of the size by more than a grid step.
        for edge in window.leftEdges {
            XCTAssertGreaterThanOrEqual(edge, 379)
        }
    }

    func testRightEdgeDragOnAGridKeepsTheOriginStill() {
        let (window, initial) = setUpWindow()
        window.widthGrid = 7
        var model = initial
        for _ in 0..<10 {
            _ = model.apply(WindowDelta(dw: 3), to: window, screens: screens)
            XCTAssertEqual(window.frame.minX, 400)
        }
        XCTAssertEqual(window.frame.width, 728, "30 points asked for, 28 fit the grid")
    }

    // U31
    func testWindowCannotBeDraggedOutOfReach() {
        let (window, initial) = setUpWindow()
        var model = initial
        for _ in 0..<50 {
            _ = model.apply(WindowDelta(dx: 100, dy: 100), to: window, screens: screens)
        }
        // 80 points of title bar stay on screen; the title bar stays above
        // the bottom of the visible area.
        XCTAssertEqual(window.frame.minX, 2000 - 80)
        XCTAssertEqual(window.frame.minY, 1125 - 28)

        for _ in 0..<80 {
            _ = model.apply(WindowDelta(dx: -100, dy: -100), to: window, screens: screens)
        }
        XCTAssertEqual(window.frame.minX, 80 - 700)
        XCTAssertEqual(window.frame.minY, 25, "Never under the menu bar")

        // Coming back takes effect immediately.
        _ = model.apply(WindowDelta(dx: 10, dy: 10), to: window, screens: screens)
        XCTAssertEqual(window.frame.origin, CGPoint(x: 80 - 700 + 10, y: 35))
    }

    func testPositionRefusedByTheSystemIsAdopted() {
        // No screen information, so only the window itself stops the move.
        let window = FakeWindow(frame: start)
        window.menuBarBottom = 25
        var model = WindowFrameModel(frame: start)
        for _ in 0..<10 {
            _ = model.apply(WindowDelta(dy: -100), to: window, screens: ScreenLayout())
        }
        XCTAssertEqual(window.frame.minY, 25)
        _ = model.apply(WindowDelta(dy: 10), to: window, screens: ScreenLayout())
        XCTAssertEqual(window.frame.minY, 35, "The model must not have run off above the screen")
    }

    // U32
    func testGrowingAtTheScreenEdgeMatchesTheRequest() {
        let edge = CGRect(x: 1300, y: 600, width: 700, height: 500)
        let window = FakeWindow(frame: edge)
        var model = WindowFrameModel(frame: edge)
        _ = model.apply(WindowDelta(dw: 120, dh: 90), to: window, screens: screens)
        XCTAssertEqual(window.frame, CGRect(x: 1300, y: 600, width: 820, height: 590))
    }

    func testTopEdgePushedIntoTheMenuBarDoesNotGrowTheWindowDownward() {
        let top = CGRect(x: 400, y: 25, width: 700, height: 500)
        let window = FakeWindow(frame: top)
        var model = WindowFrameModel(frame: top)
        for _ in 0..<5 {
            // Top finger travels up: top edge up, bottom edge still.
            _ = model.apply(WindowDelta(dy: -10, dh: 10), to: window, screens: screens)
        }
        XCTAssertEqual(window.frame, top)
    }

    func testUnresponsiveWindowEndsTheGesture() {
        let (window, initial) = setUpWindow()
        var model = initial
        window.isResponding = false
        XCTAssertNil(model.apply(WindowDelta(dx: 5), to: window, screens: screens))
    }

    func testZeroDeltaTouchesNothing() {
        let (window, initial) = setUpWindow()
        var model = initial
        XCTAssertEqual(model.apply(.zero, to: window, screens: screens), start)
        XCTAssertEqual(window.originWrites + window.sizeWrites, 0)
    }
}

final class ScreenLayoutTests: XCTestCase {
    /// A 1440×900 primary display with a 1920×1080 display to its right,
    /// bottoms aligned, as AppKit describes them.
    private let layout = ScreenLayout(cocoaScreens: [
        (frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
         visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805)),
        (frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
         visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055)),
    ])

    func testConversionFromAppKitCoordinates() {
        XCTAssertEqual(layout.screens[0].frame, CGRect(x: 0, y: 0, width: 1440, height: 900))
        // Menu bar 25 high at the top, Dock 70 high at the bottom.
        XCTAssertEqual(layout.screens[0].visibleFrame, CGRect(x: 0, y: 25, width: 1440, height: 805))
        // The taller display sticks out 180 above the primary one.
        XCTAssertEqual(layout.screens[1].frame, CGRect(x: 1440, y: -180, width: 1920, height: 1080))
        XCTAssertEqual(layout.screens[1].visibleFrame, CGRect(x: 1440, y: -155, width: 1920, height: 1055))
    }

    func testFlipIsItsOwnInverse() {
        let rect = CGRect(x: 30, y: 40, width: 500, height: 300)
        XCTAssertEqual(ScreenLayout.flip(ScreenLayout.flip(rect, primaryHeight: 900), primaryHeight: 900), rect)
    }

    func testSnapOnPrimaryLeftEdge() {
        let snap = layout.snap(at: CGPoint(x: 2, y: 450))
        XCTAssertEqual(snap?.target, .leftHalf)
        XCTAssertEqual(snap?.frame, CGRect(x: 0, y: 25, width: 720, height: 805))
    }

    func testSharedEdgeBetweenDisplaysDoesNotSnap() {
        // Pointer at the right edge of the primary display, on its way to
        // the other one.
        XCTAssertNil(layout.snap(at: CGPoint(x: 1438, y: 450)))
        // And just across, at the left edge of the second display.
        XCTAssertNil(layout.snap(at: CGPoint(x: 1442, y: 450)))
    }

    func testSnapOnSecondDisplayUsesItsVisibleFrame() {
        let snap = layout.snap(at: CGPoint(x: 3358, y: 400))
        XCTAssertEqual(snap?.target, .rightHalf)
        XCTAssertEqual(snap?.frame, CGRect(x: 2400, y: -155, width: 960, height: 1055))
    }

    func testSnapLandsOnTheDisplayHoldingTheWindow() {
        // Pointer against the far right edge of the second display, but the
        // window is still mostly on the primary one.
        let window = CGRect(x: 600, y: 100, width: 800, height: 600)
        let snap = layout.snap(at: CGPoint(x: 3358, y: 400), windowFrame: window)
        XCTAssertEqual(snap?.target, .rightHalf)
        XCTAssertEqual(snap?.frame, CGRect(x: 720, y: 25, width: 720, height: 805))
    }

    func testPointerOffEveryDisplayDoesNotSnap() {
        XCTAssertNil(layout.snap(at: CGPoint(x: 100, y: -100)))
    }

    func testScreenForWindowPrefersTheCentreThenTheOverlap() {
        XCTAssertEqual(layout.screen(forWindow: CGRect(x: 1000, y: 100, width: 1000, height: 400)),
                       layout.screens[1])
        // Centre above the primary display, where there is no screen.
        XCTAssertEqual(layout.screen(forWindow: CGRect(x: 100, y: -400, width: 400, height: 500)),
                       layout.screens[0])
    }

    func testReachableWindowIsNotMoved() {
        let frame = CGRect(x: 1500, y: -100, width: 600, height: 400)
        XCTAssertEqual(layout.clampedOrigin(for: frame), frame.origin)
    }

    func testWindowAboveTheShorterDisplayIsBroughtBackToTheNearestOne() {
        // Above the primary display there is no screen. The nearest way back
        // is down, onto the primary display.
        let frame = CGRect(x: 200, y: -300, width: 600, height: 400)
        XCTAssertEqual(layout.clampedOrigin(for: frame), CGPoint(x: 200, y: 25))
    }

    func testNoScreensMeansNoClamping() {
        let frame = CGRect(x: -5000, y: 9000, width: 10, height: 10)
        XCTAssertEqual(ScreenLayout().clampedOrigin(for: frame), frame.origin)
    }
}
