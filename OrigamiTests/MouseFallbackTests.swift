// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class ResizeCornerTests: XCTestCase {
    private let frame = CGRect(x: 100, y: 200, width: 800, height: 600)

    func testNearestCornerIsTheQuadrantThePointIsIn() {
        XCTAssertEqual(ResizeCorner.nearest(to: CGPoint(x: 150, y: 250), in: frame), .topLeft)
        XCTAssertEqual(ResizeCorner.nearest(to: CGPoint(x: 850, y: 250), in: frame), .topRight)
        XCTAssertEqual(ResizeCorner.nearest(to: CGPoint(x: 150, y: 750), in: frame), .bottomLeft)
        XCTAssertEqual(ResizeCorner.nearest(to: CGPoint(x: 850, y: 750), in: frame), .bottomRight)
        // Dead centre has to go somewhere; it goes where a resize handle would be.
        XCTAssertEqual(ResizeCorner.nearest(to: CGPoint(x: 500, y: 500), in: frame), .bottomRight)
    }

    func testDraggingACornerKeepsTheOppositeCornerStill() {
        for corner in ResizeCorner.allCases {
            let after = corner.delta(dx: 30, dy: -20).applied(to: frame)
            switch corner {
            case .topLeft:
                XCTAssertEqual(CGPoint(x: after.maxX, y: after.maxY), CGPoint(x: frame.maxX, y: frame.maxY))
                XCTAssertEqual(after.origin, CGPoint(x: 130, y: 180))
            case .topRight:
                XCTAssertEqual(CGPoint(x: after.minX, y: after.maxY), CGPoint(x: frame.minX, y: frame.maxY))
                XCTAssertEqual(CGPoint(x: after.maxX, y: after.minY), CGPoint(x: 930, y: 180))
            case .bottomLeft:
                XCTAssertEqual(CGPoint(x: after.maxX, y: after.minY), CGPoint(x: frame.maxX, y: frame.minY))
                XCTAssertEqual(CGPoint(x: after.minX, y: after.maxY), CGPoint(x: 130, y: 780))
            case .bottomRight:
                XCTAssertEqual(after.origin, frame.origin)
                XCTAssertEqual(CGPoint(x: after.maxX, y: after.maxY), CGPoint(x: 930, y: 780))
            }
        }
    }
}

final class MouseFallbackTests: XCTestCase {
    private typealias Result = MouseFallback.Result

    private let window = CGRect(x: 100, y: 100, width: 800, height: 600)

    private func target(_ point: CGPoint) -> CGRect? {
        window.contains(point) ? window : nil
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) -> MouseFallback.Effect {
        .changed(GestureUpdate(kind: .move, delta: WindowDelta(dx: dx, dy: dy)))
    }

    func testLeftDragMovesTheWindowUnderThePointer() {
        var m = MouseFallback()
        let start = CGPoint(x: 500, y: 400)
        XCTAssertEqual(m.handle(.down(.left, at: start), armed: true, target: target), Result(consume: true))
        XCTAssertFalse(m.isDragging, "Nothing happens to the window until the pointer moves")

        XCTAssertEqual(m.handle(.dragged(.left, to: CGPoint(x: 510, y: 405)), armed: true, target: target),
                       Result(consume: true, effects: [.began(.move, at: start), move(10, 5)]))
        XCTAssertTrue(m.isDragging)
        XCTAssertEqual(m.handle(.dragged(.left, to: CGPoint(x: 530, y: 400)), armed: true, target: target),
                       Result(consume: true, effects: [move(20, -5)]))
        XCTAssertEqual(m.handle(.up(.left), armed: true, target: target),
                       Result(consume: true, effects: [.ended]))
        XCTAssertFalse(m.ownsButton)
    }

    func testRightDragResizesFromTheNearestCorner() {
        var m = MouseFallback()
        // Lower left quarter of the window.
        let start = CGPoint(x: 200, y: 600)
        _ = m.handle(.down(.right, at: start), armed: true, target: target)
        let result = m.handle(.dragged(.right, to: CGPoint(x: 190, y: 620)), armed: true, target: target)
        XCTAssertEqual(result, Result(consume: true, effects: [
            .began(.resize, at: start),
            .changed(GestureUpdate(kind: .resize, delta: WindowDelta(dx: -10, dy: 0, dw: 10, dh: 20))),
        ]))
        // The corner is chosen once, where the drag began.
        let across = m.handle(.dragged(.right, to: CGPoint(x: 900, y: 150)), armed: true, target: target)
        XCTAssertEqual(across.effects, [
            .changed(GestureUpdate(kind: .resize, delta: WindowDelta(dx: 710, dy: 0, dw: -710, dh: -470))),
        ])
    }

    func testNothingIsSwallowedWhenNotArmed() {
        var m = MouseFallback()
        let inputs: [MouseFallback.Input] = [
            .down(.left, at: CGPoint(x: 500, y: 400)),
            .dragged(.left, to: CGPoint(x: 600, y: 400)),
            .up(.left),
            .down(.right, at: CGPoint(x: 500, y: 400)),
            .dragged(.right, to: CGPoint(x: 600, y: 400)),
            .up(.right),
        ]
        for input in inputs {
            XCTAssertEqual(m.handle(input, armed: false, target: target), Result())
        }
        XCTAssertFalse(m.ownsButton)
    }

    func testNothingIsSwallowedWhereThereIsNoWindow() {
        var m = MouseFallback()
        let desktop = CGPoint(x: 20, y: 20)
        XCTAssertEqual(m.handle(.down(.left, at: desktop), armed: true, target: target), Result())
        XCTAssertEqual(m.handle(.dragged(.left, to: CGPoint(x: 500, y: 400)), armed: true, target: target), Result(),
                       "A drag that began elsewhere stays the app's, even once it is over a window")
        XCTAssertEqual(m.handle(.up(.left), armed: true, target: target), Result())
    }

    func testTheWindowIsOnlyLookedUpForAnArmedPress() {
        var m = MouseFallback()
        var lookups = 0
        let counting: (CGPoint) -> CGRect? = { point in
            lookups += 1
            return self.target(point)
        }
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: false, target: counting)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 600, y: 400)), armed: true, target: counting)
        _ = m.handle(.up(.left), armed: true, target: counting)
        XCTAssertEqual(lookups, 0)
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: counting)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 600, y: 400)), armed: true, target: counting)
        XCTAssertEqual(lookups, 1)
    }

    func testAPressWithoutADragIsHandedBackAsAClick() {
        var m = MouseFallback()
        let point = CGPoint(x: 500, y: 400)
        _ = m.handle(.down(.left, at: point), armed: true, target: target)
        // A pixel or two of tremor is still a click.
        XCTAssertEqual(m.handle(.dragged(.left, to: CGPoint(x: 501, y: 401)), armed: true, target: target),
                       Result(consume: true))
        XCTAssertEqual(m.handle(.up(.left), armed: true, target: target),
                       Result(consume: true, effects: [.click(.left, at: point)]))
        XCTAssertFalse(m.ownsButton)
    }

    func testTheWindowFollowsThePointerFromWhereThePressWas() {
        var m = MouseFallback()
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 502, y: 400)), armed: true, target: target)
        // Past the slop: the whole distance since the press is applied.
        let result = m.handle(.dragged(.left, to: CGPoint(x: 504, y: 400)), armed: true, target: target)
        XCTAssertEqual(result.effects, [.began(.move, at: CGPoint(x: 500, y: 400)), move(4, 0)])
    }

    func testLettingGoOfTheKeysEndsTheGestureButKeepsTheClickFromTheApp() {
        var m = MouseFallback()
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 520, y: 400)), armed: true, target: target)
        XCTAssertEqual(m.disarm(), [.ended])
        XCTAssertFalse(m.isDragging)
        // The app never saw the press, so it must not see the rest either.
        XCTAssertEqual(m.handle(.dragged(.left, to: CGPoint(x: 540, y: 400)), armed: false, target: target),
                       Result(consume: true))
        XCTAssertEqual(m.handle(.up(.left), armed: false, target: target), Result(consume: true))
        // After that, everything passes again.
        XCTAssertEqual(m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: false, target: target), Result())
        XCTAssertEqual(m.disarm(), [])
    }

    func testLettingGoOfTheKeysBeforeDraggingDoesNotClick() {
        var m = MouseFallback()
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        XCTAssertEqual(m.disarm(), [])
        XCTAssertEqual(m.handle(.up(.left), armed: false, target: target), Result(consume: true))
    }

    func testTheOtherButtonIsLeftAlone() {
        var m = MouseFallback()
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 520, y: 400)), armed: true, target: target)
        XCTAssertEqual(m.handle(.down(.right, at: CGPoint(x: 520, y: 400)), armed: true, target: target), Result())
        XCTAssertEqual(m.handle(.dragged(.right, to: CGPoint(x: 530, y: 400)), armed: true, target: target), Result())
        XCTAssertEqual(m.handle(.up(.right), armed: true, target: target), Result())
        XCTAssertTrue(m.isDragging, "The left drag carries on")
        XCTAssertEqual(m.handle(.up(.left), armed: true, target: target), Result(consume: true, effects: [.ended]))
    }

    func testAMissedReleaseDoesNotLeaveAGestureOpen() {
        var m = MouseFallback()
        _ = m.handle(.down(.left, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        _ = m.handle(.dragged(.left, to: CGPoint(x: 520, y: 400)), armed: true, target: target)
        // No release arrives; the next thing seen is another press.
        let again = m.handle(.down(.left, at: CGPoint(x: 300, y: 300)), armed: true, target: target)
        XCTAssertEqual(again, Result(consume: true, effects: [.ended]))
        XCTAssertFalse(m.isDragging)
        XCTAssertTrue(m.ownsButton)
    }

    func testResetEndsADragAndForgetsTheButton() {
        var m = MouseFallback()
        _ = m.handle(.down(.right, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        XCTAssertEqual(m.reset(), [], "Nothing had started yet")
        _ = m.handle(.down(.right, at: CGPoint(x: 500, y: 400)), armed: true, target: target)
        _ = m.handle(.dragged(.right, to: CGPoint(x: 520, y: 400)), armed: true, target: target)
        XCTAssertEqual(m.reset(), [.ended])
        XCTAssertFalse(m.ownsButton)
        XCTAssertEqual(m.handle(.up(.right), armed: true, target: target), Result())
    }
}

final class WindowProbeTests: XCTestCase {
    private typealias Entry = WindowProbe.Entry

    private let own: Int32 = 1
    private let safari: Int32 = 2
    private let game: Int32 = 3
    private let point = CGPoint(x: 500, y: 400)
    private let front = CGRect(x: 300, y: 300, width: 400, height: 300)
    private let back = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private func target(_ entries: [Entry], excluded: Set<Int32> = []) -> CGRect? {
        WindowProbe.target(at: point, in: entries, ownPID: own, isExcluded: { excluded.contains($0) })
    }

    func testTheFrontmostWindowUnderThePointWins() {
        let entries = [Entry(bounds: front, layer: 0, pid: safari), Entry(bounds: back, layer: 0, pid: game)]
        XCTAssertEqual(target(entries), front)
    }

    func testWindowsElsewhereAreSkipped() {
        let entries = [
            Entry(bounds: CGRect(x: 900, y: 0, width: 300, height: 300), layer: 0, pid: safari),
            Entry(bounds: back, layer: 0, pid: game),
        ]
        XCTAssertEqual(target(entries), back)
    }

    func testOverlaysAndSystemFurnitureAreLookedThrough() {
        let entries = [
            // Origami's own indicator, the menu bar, a screen-sized overlay.
            Entry(bounds: back, layer: 25, pid: own),
            Entry(bounds: back, layer: 24, pid: 99),
            Entry(bounds: back, layer: 20, pid: 98),
            Entry(bounds: front, layer: 0, pid: safari),
        ]
        XCTAssertEqual(target(entries), front)
    }

    func testInvisibleWindowsAreSkipped() {
        let entries = [
            Entry(bounds: back, layer: 0, pid: game, alpha: 0),
            Entry(bounds: front, layer: 0, pid: safari),
        ]
        XCTAssertEqual(target(entries), front)
    }

    func testAnExcludedAppInFrontMeansNoTarget() {
        let entries = [Entry(bounds: front, layer: 0, pid: game), Entry(bounds: back, layer: 0, pid: safari)]
        XCTAssertNil(target(entries, excluded: [game]), "The window behind an ignored app is not fair game")
        XCTAssertEqual(target(entries, excluded: [safari]), front)
    }

    func testOrigamisOwnWindowsAreNeverATarget() {
        let entries = [Entry(bounds: front, layer: 0, pid: own), Entry(bounds: back, layer: 0, pid: safari)]
        XCTAssertNil(target(entries))
    }

    func testNoWindowNoTarget() {
        XCTAssertNil(target([]))
        XCTAssertNil(target([Entry(bounds: back, layer: 24, pid: 99)]))
    }
}

private final class FakeSink: PointerGestureSink {
    enum Call: Equatable {
        case began(GestureKind, CGPoint)
        case changed(GestureUpdate)
        case ended
    }

    private(set) var calls: [Call] = []

    func pointerGestureBegan(_ kind: GestureKind, at point: CGPoint) { calls.append(.began(kind, point)) }
    func pointerGestureChanged(_ update: GestureUpdate) { calls.append(.changed(update)) }
    func pointerGestureEnded() { calls.append(.ended) }
}

/// The controller's decisions, driven directly. No event tap is installed.
final class MouseFallbackControllerTests: XCTestCase {
    private typealias Configuration = MouseFallbackController.Configuration

    private var defaults: UserDefaults!
    private var suiteName = ""
    private var sink: FakeSink!
    private var controller: MouseFallbackController!
    private var probed: [(point: CGPoint, excluded: Set<String>)] = []
    private var window: CGRect? = CGRect(x: 100, y: 100, width: 800, height: 600)

    private let combo: ModifierCombo = [.option, .command]
    private let start = CGPoint(x: 500, y: 400)

    override func setUp() {
        super.setUp()
        suiteName = "OrigamiTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        sink = FakeSink()
        probed = []
        window = CGRect(x: 100, y: 100, width: 800, height: 600)
        controller = MouseFallbackController(settings: AppSettings(defaults: defaults),
                                             state: AppState(),
                                             permissions: PermissionManager(trustCheck: { true }),
                                             sink: sink,
                                             probe: { [unowned self] point, excluded in
                                                 self.probed.append((point, excluded))
                                                 return self.window
                                             })
    }

    override func tearDown() {
        controller = nil
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func enabled(_ tweak: (inout Configuration) -> Void = { _ in }) -> Configuration {
        var configuration = Configuration(isEnabled: true, combo: combo, isTrusted: true)
        tweak(&configuration)
        return configuration
    }

    /// Press and drag far enough to count. Returns whether each was swallowed.
    private func pressAndDrag(_ button: MouseFallback.Button = .left, held: ModifierCombo) -> [Bool] {
        [controller.process(.down(button, at: start), held: held).consume,
         controller.process(.dragged(button, to: CGPoint(x: start.x + 10, y: start.y)), held: held).consume]
    }

    func testOffByDefaultAndThenNothingIsSwallowed() {
        XCTAssertFalse(Configuration().isUsable)
        XCTAssertEqual(pressAndDrag(held: combo), [false, false])
        XCTAssertFalse(controller.process(.up(.left), held: combo).consume)
        XCTAssertEqual(sink.calls, [])
        XCTAssertTrue(probed.isEmpty)
    }

    func testDragWithTheComboHeldMovesTheWindow() {
        controller.apply(enabled { $0.excludedBundleIDs = ["com.example.game"] })
        XCTAssertEqual(pressAndDrag(held: combo), [true, true])
        let release = controller.process(.up(.left), held: combo)
        XCTAssertTrue(release.consume)
        XCTAssertTrue(release.clicks.isEmpty)
        XCTAssertEqual(sink.calls, [
            .began(.move, start),
            .changed(GestureUpdate(kind: .move, delta: WindowDelta(dx: 10))),
            .ended,
        ])
        XCTAssertEqual(probed.map(\.point), [start])
        XCTAssertEqual(probed.first?.excluded, ["com.example.game"], "The ignored apps reach the window lookup")
    }

    func testRightDragResizes() {
        controller.apply(enabled())
        XCTAssertEqual(pressAndDrag(.right, held: combo), [true, true])
        XCTAssertEqual(sink.calls, [
            .began(.resize, start),
            .changed(GestureUpdate(kind: .resize, delta: WindowDelta(dw: 10))),
        ])
    }

    func testNothingIsSwallowedWithoutTheExactCombo() {
        controller.apply(enabled())
        let others: [ModifierCombo] = [[], [.option], [.command], [.option, .command, .shift], [.control, .option, .command]]
        for held in others {
            XCTAssertEqual(pressAndDrag(held: held), [false, false], "held: \(held.symbols)")
            XCTAssertFalse(controller.process(.up(.left), held: held).consume)
        }
        XCTAssertEqual(sink.calls, [])
        XCTAssertTrue(probed.isEmpty, "No window lookup for an ordinary click")
    }

    func testNothingIsSwallowedWhilePausedUntrustedOrPracticing() {
        let blocked: [Configuration] = [
            enabled { $0.isPaused = true },
            enabled { $0.isTrusted = false },
            enabled { $0.isPracticing = true },
            enabled { $0.isEnabled = false },
        ]
        for configuration in blocked {
            controller.apply(configuration)
            XCTAssertFalse(configuration.isUsable)
            XCTAssertEqual(pressAndDrag(held: combo), [false, false])
            XCTAssertFalse(controller.process(.up(.left), held: combo).consume)
        }
        XCTAssertEqual(sink.calls, [])
    }

    func testNothingIsSwallowedOverAnIgnoredAppOrTheDesktop() {
        controller.apply(enabled())
        window = nil
        XCTAssertEqual(pressAndDrag(held: combo), [false, false])
        XCTAssertFalse(controller.process(.up(.left), held: combo).consume)
        XCTAssertEqual(sink.calls, [])
    }

    func testAClickWithTheComboHeldIsHandedBack() {
        controller.apply(enabled())
        XCTAssertTrue(controller.process(.down(.left, at: start), held: combo).consume)
        let release = controller.process(.up(.left), held: combo)
        XCTAssertTrue(release.consume)
        XCTAssertEqual(release.clicks, [.click(.left, at: start)])
        XCTAssertEqual(sink.calls, [])
    }

    func testReleasingAKeyMidDragEndsItAndTheClickStaysSwallowed() {
        controller.apply(enabled())
        _ = pressAndDrag(held: combo)
        controller.modifiersChanged(held: [.option])
        XCTAssertEqual(sink.calls.last, .ended)
        XCTAssertTrue(controller.process(.dragged(.left, to: CGPoint(x: 600, y: 400)), held: [.option]).consume)
        XCTAssertTrue(controller.process(.up(.left), held: []).consume)
        XCTAssertEqual(sink.calls.count, 3)
        // The next plain click is the app's again.
        XCTAssertFalse(controller.process(.down(.left, at: start), held: []).consume)
    }

    func testADragNoticesTheKeysWereReleasedEvenWithoutAFlagsEvent() {
        controller.apply(enabled())
        _ = pressAndDrag(held: combo)
        XCTAssertTrue(controller.process(.dragged(.left, to: CGPoint(x: 600, y: 400)), held: []).consume)
        XCTAssertEqual(sink.calls.last, .ended)
        XCTAssertEqual(sink.calls.count, 3)
    }

    func testAddingShiftMidDragDoesNotEndIt() {
        controller.apply(enabled())
        _ = pressAndDrag(held: combo)
        controller.modifiersChanged(held: [.option, .command, .shift])
        _ = controller.process(.dragged(.left, to: CGPoint(x: 530, y: 400)), held: [.option, .command, .shift])
        XCTAssertEqual(sink.calls.last, .changed(GestureUpdate(kind: .move, delta: WindowDelta(dx: 20))))
    }

    func testPausingMidDragEndsIt() {
        controller.apply(enabled())
        _ = pressAndDrag(held: combo)
        controller.apply(enabled { $0.isPaused = true })
        XCTAssertEqual(sink.calls.last, .ended)
        XCTAssertTrue(controller.process(.up(.left), held: combo).consume, "The release of a swallowed press")
        XCTAssertEqual(pressAndDrag(held: combo), [false, false])
    }

    func testAnInterruptedTapEndsTheDrag() {
        controller.apply(enabled())
        _ = pressAndDrag(held: combo)
        controller.tapWasInterrupted()
        XCTAssertEqual(sink.calls.last, .ended)
        XCTAssertFalse(controller.process(.up(.left), held: combo).consume)
    }

    func testChangingTheComboAppliesToTheNextPress() {
        controller.apply(enabled { $0.combo = [.control, .option] })
        XCTAssertEqual(pressAndDrag(held: combo), [false, false])
        XCTAssertEqual(pressAndDrag(held: [.control, .option]), [true, true])
    }
}
