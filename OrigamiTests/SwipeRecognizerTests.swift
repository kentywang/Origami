// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class SwipeRecognizerTests: XCTestCase {
    /// A 100 mm square surface: 0.01 of it is one millimetre.
    private let surface = CGSize(width: 100, height: 100)

    private func frame(_ t: TimeInterval,
                       device: Int = 0,
                       _ points: [(id: Int, x: CGFloat, y: CGFloat)]) -> TouchFrame {
        TouchFrame(deviceID: device,
                   timestamp: t,
                   touches: points.map { TouchPoint(id: $0.id, position: CGPoint(x: $0.x, y: $0.y)) },
                   surfaceSize: surface)
    }

    /// Three fingers in a row, all shifted by the same amount.
    private func three(_ t: TimeInterval, dx: CGFloat = 0, dy: CGFloat = 0) -> TouchFrame {
        frame(t, [(1, 0.30 + dx, 0.50 + dy), (2, 0.50 + dx, 0.52 + dy), (3, 0.70 + dx, 0.50 + dy)])
    }

    /// Feeds the frames and returns everything that fired.
    private func run(_ recognizer: inout SwipeRecognizer, _ frames: [TouchFrame], armed: Bool = true) -> [SwipeDirection] {
        frames.compactMap { recognizer.process($0, armed: armed) }
    }

    func testThreeFingersTravellingTogetherFireOnce() {
        var r = SwipeRecognizer()
        let fired = run(&r, [
            three(0.00),
            three(0.02, dx: 0.05),
            three(0.04, dx: 0.10),
            three(0.06, dx: 0.15),
            three(0.08, dx: 0.20),
            three(0.10, dx: 0.30),
        ])
        XCTAssertEqual(fired, [.right], "One swipe, however far the fingers go on")
        XCTAssertTrue(r.isLatched)
    }

    func testEveryDirection() {
        let cases: [(dx: CGFloat, dy: CGFloat, expected: SwipeDirection)] = [
            (-0.15, 0, .left), (0.15, 0, .right), (0, 0.15, .up), (0, -0.15, .down),
        ]
        for item in cases {
            var r = SwipeRecognizer()
            let fired = run(&r, [three(0), three(0.05, dx: item.dx, dy: item.dy)])
            XCTAssertEqual(fired, [item.expected])
        }
    }

    func testShortTravelDoesNotFire() {
        var r = SwipeRecognizer()
        XCTAssertEqual(run(&r, [three(0), three(0.05, dx: 0.05), three(0.10, dx: 0.10)]), [])
        XCTAssertFalse(r.isLatched)
    }

    func testNothingFiresUntilEveryFingerHasLifted() {
        var r = SwipeRecognizer()
        XCTAssertEqual(run(&r, [three(0), three(0.05, dx: 0.15)]), [.right])
        // Back the other way without lifting, then one finger lifts and the
        // rest carry on: all part of the same swipe.
        XCTAssertEqual(run(&r, [
            three(0.10, dx: -0.10),
            frame(0.15, [(1, 0.20, 0.50), (2, 0.40, 0.52)]),
            frame(0.20, [(1, 0.05, 0.50), (2, 0.25, 0.52)]),
        ]), [])
        XCTAssertTrue(r.isLatched)
        // Everything up: ready again.
        XCTAssertEqual(run(&r, [frame(0.25, [])]), [])
        XCTAssertFalse(r.isLatched)
        XCTAssertEqual(run(&r, [three(0.30), three(0.35, dy: 0.15)]), [.up])
    }

    func testFingersMayLandOneAfterAnother() {
        var r = SwipeRecognizer()
        let fired = run(&r, [
            frame(0.00, [(1, 0.30, 0.50)]),
            frame(0.03, [(1, 0.30, 0.50), (2, 0.50, 0.52)]),
            three(0.06),
            three(0.12, dx: -0.15),
        ])
        XCTAssertEqual(fired, [.left])
    }

    func testAMoveThatPicksUpTwoMoreContactsIsNotASwipe() {
        var r = SwipeRecognizer()
        // One finger has been dragging a window for a while.
        var frames = [frame(0.0, [(1, 0.20, 0.50)]), frame(0.2, [(1, 0.25, 0.50)]), frame(0.4, [(1, 0.30, 0.50)])]
        // Two more contacts appear and everything keeps travelling.
        frames += [three(0.42), three(0.50, dx: 0.10), three(0.58, dx: 0.20)]
        XCTAssertEqual(run(&r, frames), [])
        XCTAssertFalse(r.isLatched)
    }

    func testAFingerThatTravelsBeforeTheOthersLandIsNotASwipe() {
        var r = SwipeRecognizer()
        // Quick, but the first finger has gone 6 mm on its own.
        let fired = run(&r, [
            frame(0.00, [(1, 0.24, 0.50)]),
            frame(0.05, [(1, 0.30, 0.50)]),
            three(0.08),
            three(0.14, dx: 0.20),
        ])
        XCTAssertEqual(fired, [])
    }

    func testAResizeThatBrieflyShowsAThirdContactIsNotASwipe() {
        var r = SwipeRecognizer()
        var frames: [TouchFrame] = []
        // Two fingers pinching for half a second.
        for step in 0...10 {
            let spread = CGFloat(step) * 0.01
            frames.append(frame(Double(step) * 0.05, [(1, 0.40 - spread, 0.50), (2, 0.60 + spread, 0.50)]))
        }
        // A thumb brushes the surface while they carry on.
        frames.append(frame(0.55, [(1, 0.30, 0.50), (2, 0.70, 0.50), (3, 0.50, 0.10)]))
        frames.append(frame(0.60, [(1, 0.40, 0.50), (2, 0.80, 0.50), (3, 0.60, 0.10)]))
        frames.append(frame(0.65, [(1, 0.50, 0.50), (2, 0.90, 0.50), (3, 0.70, 0.10)]))
        XCTAssertEqual(run(&r, frames), [])
    }

    func testThreeFingersSpreadingAreNotASwipe() {
        var r = SwipeRecognizer()
        // The outer fingers go opposite ways; the middle one runs far enough
        // to carry the average past the distance on its own.
        let fired = run(&r, [
            frame(0.00, [(1, 0.30, 0.50), (2, 0.50, 0.50), (3, 0.70, 0.50)]),
            frame(0.05, [(1, 0.20, 0.50), (2, 0.98, 0.50), (3, 0.71, 0.50)]),
        ])
        XCTAssertEqual(fired, [])
        XCTAssertFalse(r.isLatched)
        // And it stays that way until the fingers lift.
        XCTAssertEqual(run(&r, [three(0.10), three(0.15, dx: 0.20)]), [])
    }

    func testDiagonalTravelIsNotASwipe() {
        var r = SwipeRecognizer()
        XCTAssertEqual(run(&r, [three(0), three(0.05, dx: 0.14, dy: 0.12)]), [])
    }

    func testFourFingersAreNotASwipe() {
        var r = SwipeRecognizer()
        let four: (TimeInterval, CGFloat) -> TouchFrame = { t, dx in
            self.frame(t, [(1, 0.2 + dx, 0.5), (2, 0.4 + dx, 0.5), (3, 0.6 + dx, 0.5), (4, 0.8 + dx, 0.5)])
        }
        XCTAssertEqual(run(&r, [four(0, 0), four(0.05, 0.15)]), [])
        // Dropping to three does not rescue it.
        XCTAssertEqual(run(&r, [three(0.10), three(0.15, dx: 0.20)]), [])
    }

    func testRestingThenSwipingWorks() {
        var r = SwipeRecognizer()
        // Three fingers settle for two seconds, drifting a little.
        var frames: [TouchFrame] = []
        for step in 0...20 {
            frames.append(three(Double(step) * 0.1, dx: CGFloat(step) * 0.001))
        }
        frames += [three(2.05, dx: 0.10), three(2.10, dx: 0.20), three(2.15, dx: 0.30)]
        XCTAssertEqual(run(&r, frames), [.right])
    }

    func testASlowDriftNeverFires() {
        var r = SwipeRecognizer()
        var frames: [TouchFrame] = []
        // 10 mm a second for three seconds.
        for step in 0...30 {
            frames.append(three(Double(step) * 0.1, dx: CGFloat(step) * 0.01))
        }
        XCTAssertEqual(run(&r, frames), [])
    }

    func testNothingFiresWhileDisarmed() {
        var r = SwipeRecognizer()
        XCTAssertEqual(run(&r, [three(0), three(0.05, dx: 0.15)], armed: false), [])
    }

    func testFingersAlreadyDownWhenArmedDoNotCount() {
        var r = SwipeRecognizer()
        XCTAssertNil(r.process(three(0), armed: false))
        XCTAssertNil(r.process(three(0.05), armed: true))
        XCTAssertNil(r.process(three(0.10, dx: 0.20), armed: true))
        // Lift and try again with the keys held: fine.
        XCTAssertNil(r.process(frame(0.15, []), armed: true))
        XCTAssertNil(r.process(three(0.20), armed: true))
        XCTAssertEqual(r.process(three(0.25, dx: 0.20), armed: true), .right)
    }

    func testHoveringContactsAreIgnored() {
        var r = SwipeRecognizer()
        let hover = TouchPoint(id: 9, position: CGPoint(x: 0.9, y: 0.9), size: 0.01)
        func withHover(_ base: TouchFrame) -> TouchFrame {
            var copy = base
            copy.touches.append(hover)
            return copy
        }
        XCTAssertEqual(run(&r, [withHover(three(0)), withHover(three(0.05, dx: 0.15))]), [.right])
    }

    func testASecondTrackpadDoesNotDisturbTheFirst() {
        var r = SwipeRecognizer()
        XCTAssertNil(r.process(three(0), armed: true))
        XCTAssertNil(r.process(frame(0.01, device: 1, [(7, 0.5, 0.5)]), armed: true))
        XCTAssertNil(r.process(frame(0.02, device: 1, []), armed: true))
        XCTAssertEqual(r.process(three(0.05, dx: 0.15), armed: true), .right)
    }

    func testASilentTrackpadIsForgotten() {
        var r = SwipeRecognizer()
        // Device 0 goes away with fingers down.
        XCTAssertNil(r.process(three(0), armed: true))
        let later: (TimeInterval, CGFloat) -> TouchFrame = { t, dx in
            self.frame(t, device: 1, [(1, 0.3 + dx, 0.5), (2, 0.5 + dx, 0.5), (3, 0.7 + dx, 0.5)])
        }
        XCTAssertNil(r.process(later(2.00, 0), armed: true))
        XCTAssertEqual(r.process(later(2.05, 0.15), armed: true), .right)
    }

    func testResetStartsFromScratch() {
        var r = SwipeRecognizer()
        XCTAssertEqual(run(&r, [three(0), three(0.05, dx: 0.15)]), [.right])
        r.reset()
        XCTAssertFalse(r.isLatched)
    }

    func testDirectionsMapToSnaps() {
        XCTAssertEqual(SwipeDirection.left.snap, .target(.leftHalf))
        XCTAssertEqual(SwipeDirection.right.snap, .target(.rightHalf))
        XCTAssertEqual(SwipeDirection.up.snap, .target(.maximize))
        XCTAssertEqual(SwipeDirection.down.snap, .restore)
    }
}

final class SnapMemoryTests: XCTestCase {
    private let original = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let leftHalf = CGRect(x: 0, y: 25, width: 720, height: 800)
    private let rightHalf = CGRect(x: 720, y: 25, width: 720, height: 800)

    func testRestoresTheFrameFromBeforeTheSnap() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        XCTAssertEqual(memory.takeOriginal(for: "a", current: leftHalf), original)
        XCTAssertNil(memory.takeOriginal(for: "a", current: original), "Restoring is not itself remembered")
    }

    func testSnappingAgainKeepsTheFirstFrame() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        memory.remember("a", from: leftHalf, landed: rightHalf)
        XCTAssertEqual(memory.count, 1)
        XCTAssertEqual(memory.takeOriginal(for: "a", current: rightHalf), original)
    }

    func testAWindowMovedSinceIsNotRestored() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        let moved = leftHalf.offsetBy(dx: 40, dy: 0)
        XCTAssertNil(memory.takeOriginal(for: "a", current: moved))
        XCTAssertEqual(memory.count, 0)
    }

    func testAWindowMovedAndSnappedAgainStartsOver() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        let moved = CGRect(x: 300, y: 200, width: 500, height: 400)
        memory.remember("a", from: moved, landed: rightHalf)
        XCTAssertEqual(memory.takeOriginal(for: "a", current: rightHalf), moved)
    }

    func testASmallDifferenceInWhereTheWindowLandedStillCounts() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        let nearly = CGRect(x: 1, y: 25, width: 720, height: 799)
        XCTAssertEqual(memory.takeOriginal(for: "a", current: nearly), original)
    }

    func testWindowsAreKeptApart() {
        var memory = SnapMemory<String>()
        memory.remember("a", from: original, landed: leftHalf)
        XCTAssertNil(memory.takeOriginal(for: "b", current: leftHalf))
        XCTAssertEqual(memory.takeOriginal(for: "a", current: leftHalf), original)
    }

    func testTheOldestWindowIsForgottenFirst() {
        var memory = SnapMemory<Int>(capacity: 3)
        for key in 1...5 {
            memory.remember(key, from: original, landed: leftHalf)
        }
        XCTAssertEqual(memory.count, 3)
        XCTAssertNil(memory.takeOriginal(for: 1, current: leftHalf))
        XCTAssertNil(memory.takeOriginal(for: 2, current: leftHalf))
        XCTAssertEqual(memory.takeOriginal(for: 5, current: leftHalf), original)
    }
}
