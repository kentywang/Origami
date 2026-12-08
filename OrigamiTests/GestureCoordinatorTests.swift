// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import XCTest
@testable import Origami

private final class FakeTouchSource: TouchSource {
    var onFrame: ((TouchFrame) -> Void)?
    var isAvailable = true
    private(set) var isStarted = false

    func start() { isStarted = true }
    func stop() { isStarted = false }

    func send(_ time: TimeInterval, _ points: [(id: Int, x: CGFloat, y: CGFloat)]) {
        onFrame?(TouchFrame(timestamp: time,
                            touches: points.map { TouchPoint(id: $0.id, position: CGPoint(x: $0.x, y: $0.y)) },
                            surfaceSize: CGSize(width: 100, height: 100)))
    }
}

private final class FakeModifiers: ModifierMonitoring {
    private let lock = NSLock()
    private var current = ModifierSnapshot()
    var combo: ModifierCombo = .default
    var onChange: (() -> Void)?
    private(set) var reconcileCount = 0

    var snapshot: ModifierSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func start() {}
    func stop() {}

    func reconcile() {
        lock.lock()
        reconcileCount += 1
        lock.unlock()
    }

    func set(armed: Bool, shift: Bool = false) {
        lock.lock()
        current = ModifierSnapshot(isArmed: armed, shiftHeld: shift)
        lock.unlock()
        onChange?()
    }
}

private final class FakeMover: WindowMoving {
    enum Call: Equatable {
        case begin(CGPoint, bringToFront: Bool, excluding: Set<String>)
        case apply(WindowDelta)
        case end(CGRect?)
        case snap(CGPoint, WindowSnap, bringToFront: Bool, excluding: Set<String>)
    }

    var onFrameChange: ((CGRect?) -> Void)?
    private let lock = NSLock()
    private var recorded: [Call] = []
    /// The pretend window. `nil` means there is nothing under the pointer.
    var window: CGRect? = CGRect(x: 100, y: 100, width: 800, height: 600)

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    private func record(_ call: Call) {
        lock.lock()
        recorded.append(call)
        lock.unlock()
    }

    func begin(at point: CGPoint, bringToFront: Bool, excluding excludedBundleIDs: Set<String>) {
        record(.begin(point, bringToFront: bringToFront, excluding: excludedBundleIDs))
        onFrameChange?(window)
    }

    func apply(_ delta: WindowDelta) {
        record(.apply(delta))
        if let frame = window {
            window = delta.applied(to: frame)
            onFrameChange?(window)
        }
    }

    func end(snappingTo snapFrame: CGRect?) {
        record(.end(snapFrame))
        onFrameChange?(nil)
    }

    func snap(at point: CGPoint, to snap: WindowSnap, bringToFront: Bool, excluding excludedBundleIDs: Set<String>) {
        record(.snap(point, snap, bringToFront: bringToFront, excluding: excludedBundleIDs))
    }
}

final class GestureCoordinatorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var settings: AppSettings!
    private var state: AppState!
    private var source: FakeTouchSource!
    private var modifiers: FakeModifiers!
    private var mover: FakeMover!
    private var coordinator: GestureCoordinator!
    private var pointer = CGPoint(x: 500, y: 400)
    private var trusted = true
    private var hapticCount = 0
    private let hapticLock = NSLock()

    private let layout = ScreenLayout(screens: [
        ScreenLayout.Screen(frame: CGRect(x: 0, y: 0, width: 2000, height: 1200),
                            visibleFrame: CGRect(x: 0, y: 25, width: 2000, height: 1100)),
    ])

    override func setUp() {
        super.setUp()
        suiteName = "OrigamiTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = AppSettings(defaults: defaults)
        state = AppState()
        source = FakeTouchSource()
        modifiers = FakeModifiers()
        mover = FakeMover()
        pointer = CGPoint(x: 500, y: 400)
        trusted = true
        hapticCount = 0
    }

    override func tearDown() {
        coordinator?.stop()
        coordinator = nil
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func start() {
        let permissions = PermissionManager(trustCheck: { [unowned self] in self.trusted })
        coordinator = GestureCoordinator(source: source,
                                         settings: settings,
                                         state: state,
                                         permissions: permissions,
                                         modifiers: modifiers,
                                         mover: mover,
                                         cursorLocation: { [unowned self] in self.pointer },
                                         haptic: { [unowned self] in
                                             self.hapticLock.lock()
                                             self.hapticCount += 1
                                             self.hapticLock.unlock()
                                         },
                                         screenLayout: { [layout] in layout })
        coordinator.start()
        settle()
    }

    /// Lets the gesture queue and then the main queue catch up.
    private func settle() {
        for _ in 0..<3 {
            coordinator.waitUntilIdle()
            let done = expectation(description: "main queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { done.fulfill() }
            wait(for: [done], timeout: 2)
        }
        coordinator.waitUntilIdle()
    }

    /// Surface is 100 mm and the engine's gain is 14 pt/mm, so 0.01 of the
    /// surface is 14 points.
    private let step: CGFloat = 14

    func testStartsTheSourceAndPassesTheComboOn() {
        settings.modifiers = [.control, .option]
        start()
        XCTAssertTrue(source.isStarted)
        XCTAssertEqual(modifiers.combo, [.control, .option])
    }

    func testOneFingerMovesTheWindowUnderThePointer() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        source.send(0.02, [(1, 0.52, 0.50)])
        source.send(0.03, [])
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 500, y: 400), bringToFront: true, excluding: []),
            .apply(WindowDelta(dx: step)),
            .apply(WindowDelta(dx: step)),
            .end(nil),
        ])
    }

    func testNothingHappensWithoutTheModifiers() {
        start()
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.60, 0.50)])
        settle()
        XCTAssertEqual(mover.calls, [])
        XCTAssertFalse(state.isArmed)
    }

    func testEndingAPinchDoesNotBecomeAMove() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.40, 0.50), (2, 0.60, 0.50)])
        source.send(0.01, [(1, 0.40, 0.50), (2, 0.61, 0.50)])
        // First finger lifts, the second keeps travelling.
        source.send(0.02, [(2, 0.61, 0.50)])
        source.send(0.03, [(2, 0.70, 0.55)])
        source.send(0.04, [(2, 0.80, 0.60)])
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 500, y: 400), bringToFront: true, excluding: []),
            .apply(WindowDelta(dw: step)),
        ], "Lifting to one finger must not move the window")
        XCTAssertEqual(state.activeGesture, .resize)

        // All fingers up ends it; a fresh single finger moves again.
        source.send(0.05, [])
        source.send(0.06, [(3, 0.50, 0.50)])
        source.send(0.07, [(3, 0.50, 0.49)])
        settle()
        XCTAssertEqual(Array(mover.calls.suffix(3)), [
            .end(nil),
            .begin(CGPoint(x: 500, y: 400), bringToFront: true, excluding: []),
            .apply(WindowDelta(dy: step)),
        ])
        XCTAssertEqual(state.activeGesture, .move)
    }

    func testReleasingTheModifiersEndsTheGesture() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        XCTAssertTrue(state.isArmed)
        XCTAssertEqual(state.activeGesture, .move)
        XCTAssertEqual(state.targetFrame, CGRect(x: 100 + step, y: 100, width: 800, height: 600))
        XCTAssertEqual(state.hudTouches, [CGPoint(x: 0.51, y: 0.50)])

        // No further touch frames: the key release alone must end it.
        modifiers.set(armed: false)
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
        XCTAssertFalse(state.isArmed)
        XCTAssertNil(state.activeGesture)
        XCTAssertNil(state.targetFrame)
        XCTAssertEqual(state.hudTouches, [])
    }

    func testPausedIgnoresEverything() {
        settings.isPaused = true
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.60, 0.50)])
        settle()
        XCTAssertEqual(mover.calls, [])
        XCTAssertFalse(state.isArmed)
    }

    func testPausingMidGestureEndsIt() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        settings.isPaused = true
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
        source.send(0.02, [(1, 0.60, 0.50)])
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
    }

    func testWithoutAccessibilityNoWindowIsTouched() {
        trusted = false
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.60, 0.50)])
        settle()
        XCTAssertEqual(mover.calls, [])
        XCTAssertFalse(state.isArmed)
    }

    func testPracticeWorksWithoutAccessibilityAndTouchesNoWindow() {
        trusted = false
        start()
        var received: [GestureUpdate] = []
        let subscription = state.practiceUpdates.sink { received.append($0) }
        defer { subscription.cancel() }

        state.isPracticing = true
        settle()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        source.send(0.02, [(1, 0.52, 0.50)])
        settle()

        XCTAssertEqual(mover.calls, [], "Practice must never reach a real window")
        XCTAssertTrue(state.isArmed)
        XCTAssertEqual(state.activeGesture, .move)
        XCTAssertEqual(state.hudTouches, [CGPoint(x: 0.52, y: 0.50)])
        XCTAssertNil(state.targetFrame)
        // Updates may be merged on the way to the UI; the total is what counts.
        XCTAssertFalse(received.isEmpty)
        XCTAssertTrue(received.allSatisfy { $0.kind == .move })
        XCTAssertEqual(received.reduce(0) { $0 + $1.delta.dx }, 2 * step)

        // Leaving practice without the permission disarms.
        state.isPracticing = false
        settle()
        XCTAssertFalse(state.isArmed)
        XCTAssertNil(state.activeGesture)
    }

    func testSensitivityAndExclusionsComeFromSettings() {
        settings.moveSensitivity = 2
        settings.bringToFront = false
        settings.excludedBundleIDs = ["com.example.app"]
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 500, y: 400), bringToFront: false, excluding: ["com.example.app"]),
            .apply(WindowDelta(dx: 2 * step)),
        ])
    }

    func testSettingsChangesApplyLive() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        settings.moveSensitivity = 0.5
        settle()
        source.send(0.02, [(1, 0.53, 0.50)])
        settle()
        XCTAssertEqual(mover.calls.last, .apply(WindowDelta(dx: step)))
    }

    func testShiftLocksTheAspectRatioOfTheTargetWindow() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.40, 0.50), (2, 0.60, 0.50)])
        source.send(0.01, [(1, 0.40, 0.50), (2, 0.61, 0.50)])
        settle()
        // The window is now 814 × 600. Hold Shift and widen by another 28.
        modifiers.set(armed: true, shift: true)
        source.send(0.02, [(1, 0.40, 0.50), (2, 0.63, 0.50)])
        settle()
        guard case .apply(let delta)? = mover.calls.last else {
            return XCTFail("Expected a resize")
        }
        XCTAssertEqual(delta.dw, 2 * step)
        XCTAssertEqual(delta.dh, 2 * step * 600 / 814, accuracy: 1)
    }

    func testSnapOnReleaseAgainstAScreenEdge() {
        settings.snapToEdges = true
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.49, 0.50)])
        settle()
        XCTAssertNil(state.pendingSnap)

        pointer = CGPoint(x: 2, y: 600)
        source.send(0.02, [(1, 0.48, 0.50)])
        settle()
        XCTAssertEqual(state.pendingSnap, .leftHalf)

        source.send(0.03, [])
        settle()
        XCTAssertEqual(mover.calls.last, .end(CGRect(x: 0, y: 25, width: 1000, height: 1100)))
        XCTAssertNil(state.pendingSnap)
    }

    func testNoSnapWhenTheSettingIsOff() {
        start()
        modifiers.set(armed: true)
        pointer = CGPoint(x: 2, y: 600)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.49, 0.50)])
        source.send(0.02, [(1, 0.48, 0.50)])
        source.send(0.03, [])
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
    }

    func testHapticAtGestureStartOnlyWhenEnabled() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        source.send(0.02, [(1, 0.52, 0.50)])
        settle()
        XCTAssertEqual(hapticCount, 1, "Once per gesture, not once per frame")

        settings.hapticFeedback = false
        settle()
        source.send(0.03, [])
        source.send(0.04, [(2, 0.50, 0.50)])
        source.send(0.05, [(2, 0.51, 0.50)])
        settle()
        XCTAssertEqual(hapticCount, 1)
    }

    func testNoHapticWhenThereIsNoWindowUnderThePointer() {
        mover.window = nil
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        XCTAssertEqual(hapticCount, 0)
        XCTAssertNil(state.targetFrame)
    }

    // MARK: Single-axis resize

    func testSingleAxisResizeComesFromSettings() {
        settings.singleAxisResize = true
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.40, 0.50), (2, 0.60, 0.50)])
        source.send(0.01, [(1, 0.40, 0.50), (2, 0.70, 0.50)])
        // The right finger wanders upward while it carries on.
        source.send(0.02, [(1, 0.40, 0.50), (2, 0.80, 0.52)])
        settle()
        XCTAssertEqual(Array(mover.calls.suffix(2)), [
            .apply(WindowDelta(dw: 10 * step)),
            .apply(WindowDelta(dy: -step, dw: 10 * step)),
        ], "The height must not change")
    }

    func testResizeIsFreeWhenSingleAxisIsOff() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.40, 0.50), (2, 0.60, 0.50)])
        source.send(0.01, [(1, 0.40, 0.50), (2, 0.70, 0.50)])
        source.send(0.02, [(1, 0.40, 0.50), (2, 0.80, 0.52)])
        settle()
        XCTAssertEqual(mover.calls.last, .apply(WindowDelta(dy: -2 * step, dw: 10 * step, dh: 2 * step)))
    }

    // MARK: Three-finger swipes

    private func sendThree(_ time: TimeInterval, dx: CGFloat = 0, dy: CGFloat = 0) {
        source.send(time, [(1, 0.30 + dx, 0.50 + dy), (2, 0.50 + dx, 0.50 + dy), (3, 0.70 + dx, 0.50 + dy)])
    }

    private var snaps: [FakeMover.Call] {
        mover.calls.filter {
            if case .snap = $0 { return true }
            return false
        }
    }

    func testThreeFingerSwipeSnapsTheWindowUnderThePointer() {
        settings.threeFingerSwipes = true
        start()
        modifiers.set(armed: true)
        sendThree(0)
        sendThree(0.03, dx: 0.08)
        sendThree(0.06, dx: 0.16)
        // The fingers travel on and lift one at a time: still one swipe.
        sendThree(0.09, dx: 0.24)
        source.send(0.12, [(1, 0.60, 0.50), (2, 0.80, 0.50)])
        source.send(0.15, [(1, 0.65, 0.55), (2, 0.90, 0.45)])
        source.send(0.18, [(1, 0.70, 0.60)])
        source.send(0.21, [(1, 0.80, 0.70)])
        source.send(0.24, [])
        settle()
        XCTAssertEqual(mover.calls, [
            .snap(CGPoint(x: 500, y: 400), .target(.rightHalf), bringToFront: true, excluding: []),
        ])
        XCTAssertNil(state.activeGesture)
    }

    func testSwipeDirectionsAndRestore() {
        settings.threeFingerSwipes = true
        settings.bringToFront = false
        settings.excludedBundleIDs = ["com.example.app"]
        start()
        modifiers.set(armed: true)
        let swipes: [(dx: CGFloat, dy: CGFloat)] = [(-0.16, 0), (0, 0.16), (0, -0.16)]
        var time: TimeInterval = 0
        for swipe in swipes {
            sendThree(time)
            sendThree(time + 0.05, dx: swipe.dx, dy: swipe.dy)
            source.send(time + 0.10, [])
            time += 1
        }
        settle()
        XCTAssertEqual(mover.calls, [
            .snap(CGPoint(x: 500, y: 400), .target(.leftHalf), bringToFront: false, excluding: ["com.example.app"]),
            .snap(CGPoint(x: 500, y: 400), .target(.maximize), bringToFront: false, excluding: ["com.example.app"]),
            .snap(CGPoint(x: 500, y: 400), .restore, bringToFront: false, excluding: ["com.example.app"]),
        ])
    }

    func testSwipesDoNothingUnlessSwitchedOn() {
        start()
        modifiers.set(armed: true)
        sendThree(0)
        sendThree(0.03, dx: 0.08)
        sendThree(0.06, dx: 0.16)
        source.send(0.09, [])
        settle()
        XCTAssertEqual(mover.calls, [])
    }

    func testSwipeNeedsTheModifiers() {
        settings.threeFingerSwipes = true
        start()
        sendThree(0)
        sendThree(0.03, dx: 0.08)
        sendThree(0.06, dx: 0.16)
        settle()
        XCTAssertEqual(mover.calls, [])
    }

    func testAMoveThatBrieflyShowsThreeContactsDoesNotSnap() {
        settings.threeFingerSwipes = true
        start()
        modifiers.set(armed: true)
        // A long one-finger drag.
        for index in 0...40 {
            source.send(Double(index) * 0.01, [(1, 0.20 + CGFloat(index) * 0.005, 0.50)])
        }
        // Two more contacts for a few frames, all travelling the same way.
        source.send(0.41, [(1, 0.40, 0.50), (2, 0.60, 0.50), (3, 0.80, 0.50)])
        source.send(0.42, [(1, 0.50, 0.50), (2, 0.70, 0.50), (3, 0.90, 0.50)])
        source.send(0.43, [(1, 0.60, 0.50), (2, 0.80, 0.50), (3, 1.00, 0.50)])
        settle()
        XCTAssertEqual(snaps, [])
        XCTAssertEqual(state.activeGesture, .move)
        XCTAssertNotEqual(mover.calls.last, .end(nil), "The move is still in progress")
    }

    func testANudgeFromTheFirstFingerLandingIsUndoneBeforeTheSnap() {
        settings.threeFingerSwipes = true
        start()
        modifiers.set(armed: true)
        // The first finger lands a moment early and creeps one point.
        source.send(0, [(1, 0.30, 0.50)])
        source.send(0.01, [(1, 0.3007, 0.50)])
        sendThree(0.02)
        sendThree(0.05, dy: 0.08)
        sendThree(0.08, dy: 0.16)
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 500, y: 400), bringToFront: true, excluding: []),
            .apply(WindowDelta(dx: 1)),
            .apply(WindowDelta(dx: -1)),
            .end(nil),
            .snap(CGPoint(x: 500, y: 400), .target(.maximize), bringToFront: true, excluding: []),
        ])
    }

    func testSwipesAreIgnoredDuringPractice() {
        settings.threeFingerSwipes = true
        start()
        state.isPracticing = true
        settle()
        modifiers.set(armed: true)
        sendThree(0)
        sendThree(0.03, dx: 0.08)
        sendThree(0.06, dx: 0.16)
        settle()
        XCTAssertEqual(mover.calls, [])
    }

    // MARK: Pointer gestures (mouse fallback)

    func testPointerGestureMovesTheWindowWhereItStarted() {
        settings.snapToEdges = true
        start()
        coordinator.pointerGestureBegan(.move, at: CGPoint(x: 700, y: 300))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: 12, dy: -4)))
        settle()
        XCTAssertEqual(state.activeGesture, .move)
        XCTAssertEqual(state.targetFrame, CGRect(x: 112, y: 96, width: 800, height: 600))
        XCTAssertEqual(hapticCount, 0, "No trackpad tap for a hand on a mouse")

        // Dropped against the left edge it snaps, like a trackpad move.
        pointer = CGPoint(x: 2, y: 600)
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: -30)))
        coordinator.pointerGestureEnded()
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 700, y: 300), bringToFront: true, excluding: []),
            .apply(WindowDelta(dx: 12, dy: -4)),
            .apply(WindowDelta(dx: -30)),
            .end(CGRect(x: 0, y: 25, width: 1000, height: 1100)),
        ])
        XCTAssertNil(state.activeGesture)
        XCTAssertNil(state.targetFrame)
    }

    func testPointerGestureTakesOverFromTheTrackpad() {
        start()
        modifiers.set(armed: true)
        source.send(0, [(1, 0.50, 0.50)])
        source.send(0.01, [(1, 0.51, 0.50)])
        settle()
        coordinator.pointerGestureBegan(.resize, at: CGPoint(x: 700, y: 300))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .resize, delta: WindowDelta(dw: 20, dh: 10)))
        // The finger is still down and still moving: ignored.
        source.send(0.02, [(1, 0.60, 0.50)])
        source.send(0.03, [(1, 0.70, 0.50)])
        settle()
        XCTAssertEqual(mover.calls, [
            .begin(CGPoint(x: 500, y: 400), bringToFront: true, excluding: []),
            .apply(WindowDelta(dx: step)),
            .end(nil),
            .begin(CGPoint(x: 700, y: 300), bringToFront: true, excluding: []),
            .apply(WindowDelta(dw: 20, dh: 10)),
        ])
        XCTAssertEqual(state.activeGesture, .resize)

        coordinator.pointerGestureEnded()
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
        // A second end is harmless.
        coordinator.pointerGestureEnded()
        settle()
        XCTAssertEqual(mover.calls.count, 6)
    }

    func testPointerGestureIsRefusedWhilePausedOrUntrusted() {
        settings.isPaused = true
        start()
        coordinator.pointerGestureBegan(.move, at: CGPoint(x: 700, y: 300))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: 12)))
        coordinator.pointerGestureEnded()
        settle()
        XCTAssertEqual(mover.calls, [])
        XCTAssertNil(state.activeGesture)
    }

    func testPointerGestureIsRefusedWithoutAccessibility() {
        trusted = false
        start()
        coordinator.pointerGestureBegan(.move, at: CGPoint(x: 700, y: 300))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: 12)))
        settle()
        XCTAssertEqual(mover.calls, [])
    }

    func testPausingEndsAPointerGesture() {
        start()
        coordinator.pointerGestureBegan(.move, at: CGPoint(x: 700, y: 300))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: 12)))
        settle()
        settings.isPaused = true
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
        coordinator.pointerGestureChanged(GestureUpdate(kind: .move, delta: WindowDelta(dx: 12)))
        settle()
        XCTAssertEqual(mover.calls.last, .end(nil))
    }

    func testForcedArmingDrivesTheDemoWithoutTheKeyboard() {
        start()
        coordinator.setForcedArmed(true)
        coordinator.ingest(TouchFrame(deviceID: -1, timestamp: 0,
                                      touches: [TouchPoint(id: 1, position: CGPoint(x: 0.5, y: 0.5))],
                                      surfaceSize: CGSize(width: 100, height: 100)))
        coordinator.ingest(TouchFrame(deviceID: -1, timestamp: 0.01,
                                      touches: [TouchPoint(id: 1, position: CGPoint(x: 0.51, y: 0.5))],
                                      surfaceSize: CGSize(width: 100, height: 100)))
        coordinator.setForcedArmed(false)
        settle()
        XCTAssertEqual(mover.calls.count, 3)
        XCTAssertEqual(mover.calls.last, .end(nil))
        XCTAssertEqual(modifiers.reconcileCount, 0)
    }
}
