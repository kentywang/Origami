// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class GestureEngineTests: XCTestCase {
    /// A 100 mm square surface and a gain of 1 pt/mm make the numbers easy to
    /// read: moving a finger 0.1 of the surface is 10 mm, which is 10 points.
    private let surface = CGSize(width: 100, height: 100)

    private func engine(_ tweak: (inout GestureEngine.Configuration) -> Void = { _ in }) -> GestureEngine {
        var config = GestureEngine.Configuration()
        config.pointsPerMillimetre = 1
        tweak(&config)
        return GestureEngine(configuration: config)
    }

    private func frame(_ t: TimeInterval, _ points: [(id: Int, x: CGFloat, y: CGFloat)]) -> TouchFrame {
        TouchFrame(timestamp: t,
                   touches: points.map { TouchPoint(id: $0.id, position: CGPoint(x: $0.x, y: $0.y)) },
                   surfaceSize: surface)
    }

    func testFirstFrameOnlySetsBaseline() {
        var e = engine()
        XCTAssertNil(e.process(frame(0, [(1, 0.5, 0.5)])))
    }

    func testOneFingerMovesWindowRightAndUp() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.5, 0.5)]))
        let update = e.process(frame(0.01, [(1, 0.6, 0.7)]))
        XCTAssertEqual(update?.kind, .move)
        // Finger up on the trackpad means the window goes up, which is a
        // smaller y in screen coordinates.
        XCTAssertEqual(update?.delta, WindowDelta(dx: 10, dy: -20, dw: 0, dh: 0))
    }

    func testPurelyHorizontalMoveIsNotSwallowed() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.2, 0.5)]))
        let update = e.process(frame(0.01, [(1, 0.3, 0.5)]))
        XCTAssertEqual(update?.delta, WindowDelta(dx: 10, dy: 0, dw: 0, dh: 0))
    }

    func testSpreadGrowsWindowOnEverySide() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.4, 0.4), (2, 0.6, 0.6)]))
        let update = e.process(frame(0.01, [(1, 0.3, 0.3), (2, 0.7, 0.7)]))
        XCTAssertEqual(update?.kind, .resize)
        // Each edge travels 10 pt outward: origin moves up-left by 10, size
        // grows by 20 in both directions.
        XCTAssertEqual(update?.delta, WindowDelta(dx: -10, dy: -10, dw: 20, dh: 20))
    }

    func testPinchShrinksWindow() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.3, 0.3), (2, 0.7, 0.7)]))
        let update = e.process(frame(0.01, [(1, 0.4, 0.4), (2, 0.6, 0.6)]))
        XCTAssertEqual(update?.delta, WindowDelta(dx: 10, dy: 10, dw: -20, dh: -20))
    }

    func testOnlyRightFingerMovingDragsRightEdgeOnly() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.3, 0.5), (2, 0.6, 0.5)]))
        let update = e.process(frame(0.01, [(1, 0.3, 0.5), (2, 0.8, 0.5)]))
        XCTAssertEqual(update?.delta, WindowDelta(dx: 0, dy: 0, dw: 20, dh: 0))
    }

    func testTwoFingersTravellingTogetherMoveWithoutResizing() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.3, 0.5), (2, 0.5, 0.5)]))
        let update = e.process(frame(0.01, [(1, 0.4, 0.5), (2, 0.6, 0.5)]))
        XCTAssertEqual(update?.delta, WindowDelta(dx: 10, dy: 0, dw: 0, dh: 0))
    }

    func testAddingAFingerDoesNotJump() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.5, 0.5)]))
        XCTAssertNil(e.process(frame(0.01, [(1, 0.5, 0.5), (2, 0.9, 0.9)])))
        // The frame after that is a normal resize frame.
        let update = e.process(frame(0.02, [(1, 0.5, 0.5), (2, 1.0, 0.9)]))
        XCTAssertEqual(update?.delta, WindowDelta(dx: 0, dy: 0, dw: 10, dh: 0))
    }

    func testLiftingAFingerDoesNotJump() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.2, 0.2), (2, 0.8, 0.8)]))
        XCTAssertNil(e.process(frame(0.01, [(2, 0.8, 0.8)])))
    }

    func testThreeFingersAreIgnored() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.2, 0.2), (2, 0.5, 0.5), (3, 0.8, 0.8)]))
        XCTAssertNil(e.process(frame(0.01, [(1, 0.3, 0.3), (2, 0.6, 0.6), (3, 0.9, 0.9)])))
    }

    func testTrackingGlitchIsRejected() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.1, 0.1)]))
        XCTAssertNil(e.process(frame(0.01, [(1, 0.9, 0.9)])))
    }

    func testHoveringTouchIsIgnored() {
        var e = engine()
        let hover = TouchPoint(id: 2, position: CGPoint(x: 0.9, y: 0.9), size: 0.01)
        func f(_ t: TimeInterval, _ x: CGFloat) -> TouchFrame {
            TouchFrame(timestamp: t,
                       touches: [TouchPoint(id: 1, position: CGPoint(x: x, y: 0.5)), hover],
                       surfaceSize: surface)
        }
        _ = e.process(f(0, 0.5))
        XCTAssertEqual(e.process(f(0.01, 0.6))?.kind, .move)
    }

    func testSlowMotionAccumulatesInsteadOfBeingRoundedAway() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.500, 0.5)]))
        var total: CGFloat = 0
        // Ten steps of 0.4 pt each: individually below one point, 4 pt in sum.
        for step in 1...10 {
            let x = 0.5 + CGFloat(step) * 0.004
            total += e.process(frame(Double(step) * 0.01, [(1, x, 0.5)]))?.delta.dx ?? 0
        }
        XCTAssertEqual(total, 4, accuracy: 1)
    }

    func testSensitivityScalesMoveAndResizeIndependently() {
        var e = engine { $0.moveSensitivity = 2; $0.resizeSensitivity = 0.5 }
        _ = e.process(frame(0, [(1, 0.5, 0.5)]))
        XCTAssertEqual(e.process(frame(0.01, [(1, 0.6, 0.5)]))?.delta.dx, 20)
        e.reset()
        _ = e.process(frame(1, [(1, 0.3, 0.5), (2, 0.6, 0.5)]))
        XCTAssertEqual(e.process(frame(1.01, [(1, 0.3, 0.5), (2, 0.8, 0.5)]))?.delta.dw, 10)
    }

    func testAspectLockKeepsRatio() {
        var e = engine { $0.lockAspectRatio = true; $0.aspectRatio = 2 }
        _ = e.process(frame(0, [(1, 0.3, 0.5), (2, 0.6, 0.5)]))
        let delta = e.process(frame(0.01, [(1, 0.3, 0.5), (2, 0.8, 0.5)]))?.delta
        XCTAssertEqual(delta?.dw, 20)
        XCTAssertEqual(delta?.dh, 10)
        // The derived axis grows around the centre.
        XCTAssertEqual(delta?.dy, -5)
    }

    func testResetForgetsFingers() {
        var e = engine()
        _ = e.process(frame(0, [(1, 0.5, 0.5)]))
        e.reset()
        XCTAssertNil(e.process(frame(0.01, [(1, 0.6, 0.5)])))
    }

    // MARK: Single-axis resize

    /// Two fingers side by side; the right one is moved by the caller.
    private func sideBySide(_ t: TimeInterval, right: (x: CGFloat, y: CGFloat)) -> TouchFrame {
        frame(t, [(1, 0.40, 0.50), (2, right.x, right.y)])
    }

    private func total(_ deltas: [WindowDelta?]) -> WindowDelta {
        deltas.reduce(WindowDelta()) { sum, delta in
            WindowDelta(dx: sum.dx + (delta?.dx ?? 0), dy: sum.dy + (delta?.dy ?? 0),
                        dw: sum.dw + (delta?.dw ?? 0), dh: sum.dh + (delta?.dh ?? 0))
        }
    }

    func testAxisLockIsOffByDefault() {
        XCTAssertFalse(GestureEngine.Configuration().axisLock)
        var e = engine()
        _ = e.process(sideBySide(0, right: (0.60, 0.50)))
        let delta = e.process(sideBySide(0.01, right: (0.70, 0.52)))?.delta
        XCTAssertEqual(delta, WindowDelta(dx: 0, dy: -2, dw: 10, dh: 2), "A wobble changes the height, as in 2.0")
        XCTAssertNil(e.lockedAxis)
    }

    func testMostlyHorizontalPinchChangesOnlyTheWidth() {
        var e = engine { $0.axisLock = true }
        _ = e.process(sideBySide(0, right: (0.60, 0.50)))
        // Too little travel to tell yet: let through untouched.
        let early = e.process(sideBySide(0.01, right: (0.62, 0.52)))?.delta
        XCTAssertEqual(early, WindowDelta(dx: 0, dy: -2, dw: 2, dh: 2))
        XCTAssertNil(e.lockedAxis)
        // Now it is clearly horizontal. The height that leaked is taken back.
        let decided = e.process(sideBySide(0.02, right: (0.70, 0.52)))?.delta
        XCTAssertEqual(e.lockedAxis, .horizontal)
        XCTAssertEqual(total([early, decided]), WindowDelta(dx: 0, dy: -1, dw: 10, dh: 0))
        // From here a wobble does not reach the height.
        let later = e.process(sideBySide(0.03, right: (0.75, 0.54)))?.delta
        XCTAssertEqual(later, WindowDelta(dx: 0, dy: -1, dw: 5, dh: 0))
    }

    func testMostlyVerticalPinchChangesOnlyTheHeight() {
        var e = engine { $0.axisLock = true }
        _ = e.process(frame(0, [(1, 0.50, 0.40), (2, 0.50, 0.60)]))
        let first = e.process(frame(0.01, [(1, 0.50, 0.40), (2, 0.51, 0.70)]))?.delta
        XCTAssertEqual(e.lockedAxis, .vertical)
        // The top edge follows the upper finger; the width is untouched and
        // the window shifts by half of what the fingers drifted sideways.
        XCTAssertEqual(first?.dw, 0)
        XCTAssertEqual(first?.dh, 10)
        XCTAssertEqual(first?.dy, -10)
        let second = e.process(frame(0.02, [(1, 0.50, 0.40), (2, 0.53, 0.80)]))?.delta
        XCTAssertEqual(second?.dw, 0)
        XCTAssertEqual(second?.dh, 10)
        XCTAssertEqual(second?.dx, 1)
    }

    func testDiagonalPinchIsNeverLocked() {
        var e = engine { $0.axisLock = true }
        _ = e.process(frame(0, [(1, 0.40, 0.40), (2, 0.60, 0.60)]))
        let first = e.process(frame(0.01, [(1, 0.37, 0.37), (2, 0.63, 0.63)]))?.delta
        XCTAssertEqual(first, WindowDelta(dx: -3, dy: -3, dw: 6, dh: 6))
        XCTAssertNil(e.lockedAxis)
        // Once judged free it stays free, even if one axis takes over later.
        let second = e.process(frame(0.02, [(1, 0.37, 0.37), (2, 0.83, 0.64)]))?.delta
        XCTAssertEqual(second, WindowDelta(dx: 0, dy: -1, dw: 20, dh: 1))
        XCTAssertNil(e.lockedAxis)
    }

    func testDeliberateTravelAcrossTheLockReleasesIt() {
        var e = engine { $0.axisLock = true }
        _ = e.process(sideBySide(0, right: (0.60, 0.50)))
        _ = e.process(sideBySide(0.01, right: (0.70, 0.50)))
        XCTAssertEqual(e.lockedAxis, .horizontal)
        XCTAssertEqual(e.process(sideBySide(0.02, right: (0.70, 0.54)))?.delta, WindowDelta(dy: -2))
        // 4 mm so far, 12 mm after this frame: past the release distance.
        let released = e.process(sideBySide(0.03, right: (0.70, 0.62)))?.delta
        XCTAssertNil(e.lockedAxis)
        XCTAssertEqual(released, WindowDelta(dx: 0, dy: -8, dw: 0, dh: 8))
    }

    func testAxisLockStillLetsTwoFingersCarryTheWindow() {
        var e = engine { $0.axisLock = true }
        _ = e.process(frame(0, [(1, 0.30, 0.50), (2, 0.50, 0.50)]))
        let delta = e.process(frame(0.01, [(1, 0.40, 0.45), (2, 0.60, 0.45)]))?.delta
        XCTAssertEqual(delta, WindowDelta(dx: 10, dy: 5, dw: 0, dh: 0))
        XCTAssertNil(e.lockedAxis)
    }

    func testAspectLockTakesPrecedenceOverAxisLock() {
        var e = engine { $0.axisLock = true; $0.lockAspectRatio = true; $0.aspectRatio = 2 }
        _ = e.process(frame(0, [(1, 0.3, 0.5), (2, 0.6, 0.5)]))
        let delta = e.process(frame(0.01, [(1, 0.3, 0.5), (2, 0.8, 0.5)]))?.delta
        XCTAssertEqual(delta?.dw, 20)
        XCTAssertEqual(delta?.dh, 10)
        XCTAssertNil(e.lockedAxis)
    }

    func testAxisLockIsDecidedAfreshForEachPinch() {
        var e = engine { $0.axisLock = true }
        _ = e.process(sideBySide(0, right: (0.60, 0.50)))
        _ = e.process(sideBySide(0.01, right: (0.70, 0.50)))
        XCTAssertEqual(e.lockedAxis, .horizontal)
        // Fingers up, then a vertical pinch.
        _ = e.process(frame(0.02, []))
        XCTAssertNil(e.lockedAxis)
        _ = e.process(frame(0.03, [(3, 0.50, 0.40), (4, 0.50, 0.60)]))
        _ = e.process(frame(0.04, [(3, 0.50, 0.40), (4, 0.50, 0.70)]))
        XCTAssertEqual(e.lockedAxis, .vertical)
    }
}

final class SnapTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testEdgesAndCorners() {
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 2, y: 450), in: screen), .leftHalf)
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 1438, y: 450), in: screen), .rightHalf)
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 720, y: 3), in: screen), .maximize)
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 2, y: 20), in: screen), .topLeft)
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 1438, y: 880), in: screen), .bottomRight)
        XCTAssertNil(SnapDetector.target(for: CGPoint(x: 720, y: 450), in: screen))
    }

    func testSecondaryScreenWithOffsetOrigin() {
        let second = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        XCTAssertEqual(SnapDetector.target(for: CGPoint(x: 1442, y: 300), in: second), .leftHalf)
        XCTAssertNil(SnapDetector.target(for: CGPoint(x: 2400, y: 300), in: second))
    }

    func testSnapFramesTileTheVisibleArea() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 800)
        XCTAssertEqual(SnapTarget.leftHalf.frame(in: visible), CGRect(x: 0, y: 25, width: 720, height: 800))
        XCTAssertEqual(SnapTarget.bottomRight.frame(in: visible), CGRect(x: 720, y: 425, width: 720, height: 400))
        XCTAssertEqual(SnapTarget.maximize.frame(in: visible), visible)
    }
}

final class SettingsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "OrigamiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testDefaults() {
        let settings = AppSettings(defaults: freshDefaults())
        XCTAssertEqual(settings.modifiers, [.option, .command])
        XCTAssertEqual(settings.moveSensitivity, 1)
        XCTAssertTrue(settings.bringToFront)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertFalse(settings.isPaused)
    }

    func testNewGesturesAreOffUntilSwitchedOn() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.singleAxisResize)
        XCTAssertFalse(settings.threeFingerSwipes)
        XCTAssertFalse(settings.mouseFallback)

        settings.singleAxisResize = true
        settings.threeFingerSwipes = true
        settings.mouseFallback = true
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertTrue(reloaded.singleAxisResize)
        XCTAssertTrue(reloaded.threeFingerSwipes)
        XCTAssertTrue(reloaded.mouseFallback)
    }

    func testChangesPersist() {
        let defaults = freshDefaults()
        let first = AppSettings(defaults: defaults)
        first.modifiers = [.control, .option]
        first.resizeSensitivity = 2
        first.excludedBundleIDs = ["com.example.game"]
        first.hasCompletedOnboarding = true

        let second = AppSettings(defaults: defaults)
        XCTAssertEqual(second.modifiers, [.control, .option])
        XCTAssertEqual(second.resizeSensitivity, 2)
        XCTAssertEqual(second.excludedBundleIDs, ["com.example.game"])
        XCTAssertTrue(second.hasCompletedOnboarding)
    }

    func testOutOfRangeSensitivityIsClamped() {
        let defaults = freshDefaults()
        defaults.set(99.0, forKey: AppSettings.Key.moveSensitivity)
        defaults.set(-1.0, forKey: AppSettings.Key.resizeSensitivity)
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.moveSensitivity, 3)
        XCTAssertEqual(settings.resizeSensitivity, 1)
    }

    func testModifierSymbolsFollowAppleOrder() {
        XCTAssertEqual(ModifierCombo([.command, .option]).symbols, "⌥⌘")
        XCTAssertEqual(ModifierCombo([.command, .control, .shift]).symbols, "⌃⇧⌘")
        XCTAssertEqual(ModifierCombo([.function, .control]).symbols, "fn ⌃")
    }
}
