// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class GestureTrackerTests: XCTestCase {
    private let surface = CGSize(width: 100, height: 100)

    private func tracker() -> GestureTracker {
        var config = GestureEngine.Configuration()
        config.pointsPerMillimetre = 1
        return GestureTracker(configuration: config)
    }

    private func frame(_ t: TimeInterval,
                       device: Int = 0,
                       _ points: [(id: Int, x: CGFloat, y: CGFloat)]) -> TouchFrame {
        TouchFrame(deviceID: device,
                   timestamp: t,
                   touches: points.map { TouchPoint(id: $0.id, position: CGPoint(x: $0.x, y: $0.y)) },
                   surfaceSize: surface)
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) -> GestureTracker.Event {
        .changed(GestureUpdate(kind: .move, delta: WindowDelta(dx: dx, dy: dy)))
    }

    func testNothingHappensUntilAFingerMoves() {
        var t = tracker()
        XCTAssertEqual(t.process(frame(0, [(1, 0.5, 0.5)]), armed: true), [])
        XCTAssertEqual(t.process(frame(0.01, [(1, 0.5, 0.5)]), armed: true), [])
        XCTAssertFalse(t.isActive, "A resting finger must not start a gesture")
    }

    func testMoveBeginsChangesAndEndsWhenTheFingerLifts() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.5, 0.5)]), armed: true)
        XCTAssertEqual(t.process(frame(0.01, [(1, 0.6, 0.5)]), armed: true), [.began(.move), move(10, 0)])
        XCTAssertEqual(t.process(frame(0.02, [(1, 0.7, 0.5)]), armed: true), [move(10, 0)])
        XCTAssertEqual(t.process(frame(0.03, []), armed: true), [.ended])
        XCTAssertFalse(t.isActive)
    }

    func testNotArmedMeansNoGesture() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.5, 0.5)]), armed: false)
        XCTAssertEqual(t.process(frame(0.01, [(1, 0.6, 0.5)]), armed: false), [])
    }

    func testDisarmingEndsTheGesture() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.5, 0.5)]), armed: true)
        _ = t.process(frame(0.01, [(1, 0.6, 0.5)]), armed: true)
        XCTAssertEqual(t.process(frame(0.02, [(1, 0.7, 0.5)]), armed: false), [.ended])
        // Arming again with the finger still down starts from a fresh
        // baseline: no jump.
        XCTAssertEqual(t.process(frame(0.03, [(1, 0.9, 0.5)]), armed: true), [])
        XCTAssertEqual(t.process(frame(0.04, [(1, 0.95, 0.5)]), armed: true), [.began(.move), move(5, 0)])
    }

    func testEndingAPinchDoesNotBecomeAMove() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.4, 0.5), (2, 0.6, 0.5)]), armed: true)
        let spread = t.process(frame(0.01, [(1, 0.3, 0.5), (2, 0.7, 0.5)]), armed: true)
        XCTAssertEqual(spread.first, .began(.resize))

        // One finger lifts; the other keeps sliding.
        XCTAssertEqual(t.process(frame(0.02, [(2, 0.7, 0.5)]), armed: true), [])
        XCTAssertEqual(t.process(frame(0.03, [(2, 0.8, 0.6)]), armed: true), [])
        XCTAssertEqual(t.process(frame(0.04, [(2, 0.9, 0.7)]), armed: true), [])
        XCTAssertTrue(t.isActive, "The resize is still the gesture in progress")

        // Only lifting everything ends it, and then one finger moves again.
        XCTAssertEqual(t.process(frame(0.05, []), armed: true), [.ended])
        _ = t.process(frame(0.06, [(3, 0.5, 0.5)]), armed: true)
        XCTAssertEqual(t.process(frame(0.07, [(3, 0.6, 0.5)]), armed: true), [.began(.move), move(10, 0)])
    }

    func testTwoFingersThatNeverMovedStillBlockTheMove() {
        // Touch with two, lift one before anything moved: still not a move.
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.4, 0.5), (2, 0.6, 0.5)]), armed: true)
        _ = t.process(frame(0.01, [(1, 0.4, 0.5)]), armed: true)
        XCTAssertEqual(t.process(frame(0.02, [(1, 0.5, 0.5)]), armed: true), [])
        XCTAssertFalse(t.isActive)
    }

    func testAddingAFingerTurnsAMoveIntoAResize() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.4, 0.5)]), armed: true)
        _ = t.process(frame(0.01, [(1, 0.5, 0.5)]), armed: true)
        XCTAssertEqual(t.kind, .move)
        XCTAssertEqual(t.process(frame(0.02, [(1, 0.5, 0.5), (2, 0.7, 0.5)]), armed: true), [],
                       "The landing frame is a baseline, not motion")
        let events = t.process(frame(0.03, [(1, 0.5, 0.5), (2, 0.8, 0.5)]), armed: true)
        XCTAssertEqual(events, [.changed(GestureUpdate(kind: .resize, delta: WindowDelta(dw: 10)))],
                       "Same gesture, so no second 'began'")
        XCTAssertEqual(t.kind, .resize)
    }

    func testHoveringTouchesDoNotCountAsFingers() {
        var t = tracker()
        let hovering = TouchPoint(id: 9, position: CGPoint(x: 0.9, y: 0.9), size: 0.01)
        func withHover(_ time: TimeInterval, x: CGFloat) -> TouchFrame {
            TouchFrame(timestamp: time,
                       touches: [TouchPoint(id: 1, position: CGPoint(x: x, y: 0.5)), hovering],
                       surfaceSize: surface)
        }
        _ = t.process(withHover(0, x: 0.5), armed: true)
        XCTAssertEqual(t.process(withHover(0.01, x: 0.6), armed: true), [.began(.move), move(10, 0)],
                       "A hovering second finger must not latch resize")
    }

    func testSecondTrackpadCannotInterfere() {
        var t = tracker()
        _ = t.process(frame(0, device: 1, [(1, 0.5, 0.5)]), armed: true)
        _ = t.process(frame(0.01, device: 1, [(1, 0.6, 0.5)]), armed: true)
        // The other trackpad reports nothing, and then a touch of its own.
        XCTAssertEqual(t.process(frame(0.015, device: 2, []), armed: true), [])
        XCTAssertEqual(t.process(frame(0.016, device: 2, [(1, 0.1, 0.1)]), armed: true), [])
        XCTAssertEqual(t.process(frame(0.02, device: 1, [(1, 0.7, 0.5)]), armed: true), [move(10, 0)])
    }

    func testSilentOwnerGivesUpTheGesture() {
        var t = tracker()
        _ = t.process(frame(0, device: 1, [(1, 0.5, 0.5)]), armed: true)
        _ = t.process(frame(0.01, device: 1, [(1, 0.6, 0.5)]), armed: true)
        // Device 1 was unplugged mid-touch. A second later device 2 is used.
        XCTAssertEqual(t.process(frame(1.2, device: 2, [(1, 0.2, 0.2)]), armed: true), [.ended])
        XCTAssertEqual(t.process(frame(1.21, device: 2, [(1, 0.3, 0.2)]), armed: true), [.began(.move), move(10, 0)])
    }

    func testCancelIsIdempotent() {
        var t = tracker()
        _ = t.process(frame(0, [(1, 0.5, 0.5)]), armed: true)
        _ = t.process(frame(0.01, [(1, 0.6, 0.5)]), armed: true)
        XCTAssertEqual(t.cancel(), [.ended])
        XCTAssertEqual(t.cancel(), [])
    }

    func testEmptyFramesAreHarmless() {
        var t = tracker()
        XCTAssertEqual(t.process(frame(0, []), armed: true), [])
        XCTAssertEqual(t.process(frame(0.01, []), armed: false), [])
    }
}
