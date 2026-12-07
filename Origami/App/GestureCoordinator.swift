// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import CoreGraphics
import Foundation

/// Connects the parts: touches come in, windows move, the UI is told.
///
///     TouchSource ─▶ GestureTracker (GestureEngine) ─▶ WindowMoving
///                          ▲                               │
///                  ModifierMonitoring                 frame reports
///                                                          ▼
///                                                       AppState
///
/// Threads. Touch frames arrive on a thread owned by the multitouch
/// framework and are handed straight to one private serial queue, which owns
/// all gesture state. Window work happens on the mover's own queue. `AppState`
/// is only ever written on the main thread, at most sixty times a second.
/// Settings are read on the main thread and copied to the gesture queue as a
/// value whenever they change.
final class GestureCoordinator {
    /// The settings a gesture depends on, as a value that can cross threads.
    struct Tuning: Equatable {
        var moveSensitivity: CGFloat = 1
        var resizeSensitivity: CGFloat = 1
        var bringToFront = true
        var hapticFeedback = true
        var snapToEdges = false
        var singleAxisResize = false
        var threeFingerSwipes = false
        var isPaused = false
        var excludedBundleIDs: Set<String> = []
    }

    private struct UISnapshot: Equatable {
        var isArmed = false
        var gesture: GestureKind?
        var touches: [CGPoint] = []
        var targetFrame: CGRect?
        var snap: SnapTarget?
    }

    /// How often `AppState` may be updated.
    static let publishInterval: TimeInterval = 1.0 / 60.0

    private let source: TouchSource
    private let settings: AppSettings
    private let state: AppState
    private let permissions: PermissionManager
    private let modifiers: ModifierMonitoring
    private let mover: WindowMoving
    private let cursorLocation: () -> CGPoint?
    private let haptic: () -> Void
    private let screenLayout: () -> ScreenLayout
    private let queue = DispatchQueue(label: "app.origami.gestures", qos: .userInteractive)

    /// Called on the main thread with the display arrangement, at start and
    /// whenever it changes.
    var onScreenLayoutChange: ((ScreenLayout) -> Void)?

    // Main thread only.
    private var cancellables: Set<AnyCancellable> = []
    private var screenObserver: NSObjectProtocol?
    private var hasStarted = false

    // Gesture queue only.
    private var tracker = GestureTracker()
    private var tuning: Tuning
    private var isTrusted: Bool
    private var isPracticing: Bool
    private var isRunning = false
    private var forcedArmed = false
    private var layout = ScreenLayout()
    private var sessionIsPractice = false
    private var awaitingFirstFrame = false
    private var lastTargetFrame: CGRect?
    private var pendingSnap: SnapTarget?
    private var swipes = SwipeRecognizer()
    /// Everything applied to the window in the gesture in progress.
    private var sessionDelta = WindowDelta.zero
    /// A mouse drag (the mouse fallback) is the gesture in progress.
    private var pointerActive = false
    /// Where a mouse drag started, for the duration of its `.began`.
    private var pointerOrigin: CGPoint?

    // Guarded by `uiLock`.
    private let uiLock = NSLock()
    private var ui = UISnapshot()
    private var practiceBacklog: [GestureUpdate] = []
    private var flushScheduled = false
    private var lastFlush: TimeInterval = 0

    /// Create on the main thread.
    init(source: TouchSource,
         settings: AppSettings,
         state: AppState,
         permissions: PermissionManager,
         modifiers: ModifierMonitoring,
         mover: WindowMoving,
         cursorLocation: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location },
         haptic: @escaping () -> Void = GestureCoordinator.performHaptic,
         screenLayout: @escaping () -> ScreenLayout = { ScreenLayout.current() }) {
        self.source = source
        self.settings = settings
        self.state = state
        self.permissions = permissions
        self.modifiers = modifiers
        self.mover = mover
        self.cursorLocation = cursorLocation
        self.haptic = haptic
        self.screenLayout = screenLayout
        tuning = GestureCoordinator.tuning(from: settings)
        isTrusted = permissions.isTrusted
        isPracticing = state.isPracticing
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: - Lifecycle (main thread)

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        modifiers.combo = settings.modifiers
        pushScreenLayout()

        settings.objectWillChange
            .sink { [weak self] _ in
                // Fires before the change lands; read the values afterwards.
                DispatchQueue.main.async { self?.pushTuning() }
            }
            .store(in: &cancellables)

        state.$isPracticing
            .removeDuplicates()
            .sink { [weak self] practicing in
                self?.queue.async { self?.setPracticing(practicing) }
            }
            .store(in: &cancellables)

        permissions.$isTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                self?.queue.async {
                    guard let self else { return }
                    self.isTrusted = trusted
                    self.refreshArmedState()
                }
            }
            .store(in: &cancellables)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pushScreenLayout()
        }

        mover.onFrameChange = { [weak self] frame in
            self?.queue.async { self?.windowFrameChanged(frame) }
        }
        modifiers.onChange = { [weak self] in
            self?.queue.async { self?.refreshArmedState() }
        }
        source.onFrame = { [weak self] frame in
            self?.ingest(frame)
        }

        queue.async { [weak self] in self?.isRunning = true }
        modifiers.start()
        source.start()
    }

    func stop() {
        guard hasStarted else { return }
        hasStarted = false
        cancellables.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        source.stop()
        source.onFrame = nil
        modifiers.stop()
        modifiers.onChange = nil
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.forcedArmed = false
            self.tracker.cancel().forEach { self.handle($0) }
            self.endPointerGesture()
            self.swipes.reset()
            self.publish { $0 = UISnapshot() }
        }
    }

    // MARK: - Input (any thread)

    /// Feeds one frame through the pipeline. The touch source calls this;
    /// the demo calls it with synthetic frames.
    func ingest(_ frame: TouchFrame) {
        queue.async { [weak self] in
            self?.process(frame)
        }
    }

    /// Behave as if the modifier combo were held, whatever the keyboard
    /// says. For the scripted demo only.
    func setForcedArmed(_ armed: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.forcedArmed = armed
            self.refreshArmedState()
        }
    }

    // MARK: - Pointer gestures (any thread)

    /// A mouse drag started over the window under `point` (Accessibility
    /// coordinates). Takes over from any trackpad gesture; until it ends,
    /// touches are ignored. Does nothing while Origami may not act.
    func pointerGestureBegan(_ kind: GestureKind, at point: CGPoint) {
        queue.async { [weak self] in
            self?.beginPointerGesture(kind, at: point)
        }
    }

    func pointerGestureChanged(_ update: GestureUpdate) {
        queue.async { [weak self] in
            guard let self, self.pointerActive else { return }
            self.handle(.changed(update))
        }
    }

    func pointerGestureEnded() {
        queue.async { [weak self] in
            self?.endPointerGesture()
        }
    }

    /// Blocks until every frame received so far has been processed. For
    /// tests.
    func waitUntilIdle() {
        queue.sync {}
    }

    // MARK: - Settings (main thread)

    static func tuning(from settings: AppSettings) -> Tuning {
        Tuning(moveSensitivity: CGFloat(settings.moveSensitivity),
               resizeSensitivity: CGFloat(settings.resizeSensitivity),
               bringToFront: settings.bringToFront,
               hapticFeedback: settings.hapticFeedback,
               snapToEdges: settings.snapToEdges,
               singleAxisResize: settings.singleAxisResize,
               threeFingerSwipes: settings.threeFingerSwipes,
               isPaused: settings.isPaused,
               excludedBundleIDs: Set(settings.excludedBundleIDs))
    }

    private func pushTuning() {
        let combo = settings.modifiers
        if modifiers.combo != combo { modifiers.combo = combo }
        let latest = GestureCoordinator.tuning(from: settings)
        queue.async { [weak self] in
            guard let self, self.tuning != latest else { return }
            self.tuning = latest
            self.refreshArmedState()
        }
    }

    private func pushScreenLayout() {
        let latest = screenLayout()
        onScreenLayoutChange?(latest)
        queue.async { [weak self] in
            self?.layout = latest
        }
    }

    // MARK: - Gesture queue

    private func armedNow(_ snapshot: ModifierSnapshot) -> Bool {
        guard isRunning, !tuning.isPaused else { return false }
        guard forcedArmed || snapshot.isArmed else { return false }
        // Practice needs no permission; real windows do.
        return isPracticing || isTrusted
    }

    private func process(_ frame: TouchFrame) {
        guard isRunning else { return }
        // The keyboard is read directly here, which needs no permission and
        // cannot miss a key-up the way event monitors can.
        if !forcedArmed, !frame.touches.isEmpty { modifiers.reconcile() }
        let snapshot = modifiers.snapshot
        let armed = armedNow(snapshot)

        var configuration = tracker.configuration
        configuration.moveSensitivity = tuning.moveSensitivity
        configuration.resizeSensitivity = tuning.resizeSensitivity
        configuration.lockAspectRatio = snapshot.shiftHeld
        configuration.axisLock = tuning.singleAxisResize
        if let frame = lastTargetFrame, frame.width > 0, frame.height > 0 {
            configuration.aspectRatio = frame.width / frame.height
        }
        if configuration != tracker.configuration { tracker.configuration = configuration }

        if pointerActive {
            // A mouse drag owns the window until its button is released.
            swipes.reset()
        } else {
            if tuning.threeFingerSwipes {
                // Practice never reaches a real window, so it has no swipes.
                if let swipe = swipes.process(frame, armed: armed && !isPracticing) { perform(swipe) }
            } else {
                swipes.reset()
            }
            if swipes.isLatched {
                // The fingers of a swipe do nothing more until they lift.
                tracker.cancel().forEach { handle($0) }
            } else {
                tracker.process(frame, armed: armed).forEach { handle($0) }
            }
        }

        let minimumSize = configuration.minimumTouchSize
        let owner = tracker.ownerDevice
        publish { ui in
            ui.isArmed = armed
            if !armed {
                ui.touches = []
            } else if owner == nil || owner == frame.deviceID {
                ui.touches = frame.touches.filter { $0.size >= minimumSize }.map(\.position)
            }
        }
    }

    /// Re-evaluates the armed state when something other than a touch frame
    /// changed it: a key, a setting, the permission.
    private func refreshArmedState() {
        let armed = armedNow(modifiers.snapshot)
        if !armed {
            tracker.cancel().forEach { handle($0) }
        }
        // A mouse drag is armed by its own events, but it never outlives
        // being paused, losing the permission, or the start of practice.
        if pointerActive, !isRunning || tuning.isPaused || !isTrusted || isPracticing {
            endPointerGesture()
        }
        publish { ui in
            ui.isArmed = armed
            if !armed { ui.touches = [] }
        }
    }

    private func beginPointerGesture(_ kind: GestureKind, at point: CGPoint) {
        guard isRunning, !tuning.isPaused, isTrusted, !isPracticing, !pointerActive else { return }
        tracker.cancel().forEach { handle($0) }
        pointerActive = true
        pointerOrigin = point
        handle(.began(kind))
        pointerOrigin = nil
    }

    private func endPointerGesture() {
        guard pointerActive else { return }
        pointerActive = false
        handle(.ended)
    }

    /// A three-finger swipe: snap the window under the pointer.
    private func perform(_ swipe: SwipeDirection) {
        if tracker.isActive, !sessionIsPractice, !sessionDelta.isZero {
            // Fingers rarely land at the same instant, and the first one may
            // have nudged the window before the others arrived. Put it back.
            mover.apply(WindowDelta(dx: -sessionDelta.dx, dy: -sessionDelta.dy,
                                    dw: -sessionDelta.dw, dh: -sessionDelta.dh))
        }
        pendingSnap = nil
        tracker.cancel().forEach { handle($0) }
        guard let point = cursorLocation() else { return }
        Diagnostics.log(.swipe(swipe))
        mover.snap(at: point,
                   to: swipe.snap,
                   bringToFront: tuning.bringToFront,
                   excluding: tuning.excludedBundleIDs)
        if tuning.hapticFeedback { haptic() }
    }

    private func setPracticing(_ practicing: Bool) {
        guard practicing != isPracticing else { return }
        // Never let one gesture straddle practice and real windows.
        tracker.cancel().forEach { handle($0) }
        endPointerGesture()
        isPracticing = practicing
        refreshArmedState()
    }

    private func handle(_ event: GestureTracker.Event) {
        switch event {
        case .began(let kind):
            sessionIsPractice = isPracticing
            lastTargetFrame = nil
            pendingSnap = nil
            sessionDelta = .zero
            if sessionIsPractice {
                awaitingFirstFrame = false
                if tuning.hapticFeedback { haptic() }
            } else {
                // The trackpad's haptic tap would mean nothing to a hand on a mouse.
                awaitingFirstFrame = !pointerActive
                if let point = pointerOrigin ?? cursorLocation() {
                    mover.begin(at: point,
                                bringToFront: tuning.bringToFront,
                                excluding: tuning.excludedBundleIDs)
                }
            }
            publish { $0.gesture = kind }

        case .changed(let update):
            if sessionIsPractice {
                enqueuePractice(update)
            } else {
                mover.apply(update.delta)
                sessionDelta = WindowDelta(dx: sessionDelta.dx + update.delta.dx,
                                           dy: sessionDelta.dy + update.delta.dy,
                                           dw: sessionDelta.dw + update.delta.dw,
                                           dh: sessionDelta.dh + update.delta.dh)
                updateSnap(for: update.kind)
            }
            let snap = pendingSnap
            publish { ui in
                ui.gesture = update.kind
                ui.snap = snap
            }

        case .ended:
            if !sessionIsPractice {
                var snapFrame: CGRect?
                if let target = pendingSnap, let frame = lastTargetFrame,
                   let screen = layout.screen(forWindow: frame) {
                    snapFrame = target.frame(in: screen.visibleFrame)
                }
                mover.end(snappingTo: snapFrame)
            }
            sessionIsPractice = false
            awaitingFirstFrame = false
            lastTargetFrame = nil
            pendingSnap = nil
            sessionDelta = .zero
            publish { ui in
                ui.gesture = nil
                ui.snap = nil
                ui.targetFrame = nil
            }
        }
    }

    private func updateSnap(for kind: GestureKind) {
        guard tuning.snapToEdges, kind == .move, let frame = lastTargetFrame, let point = cursorLocation() else {
            pendingSnap = nil
            return
        }
        let target = layout.snap(at: point, windowFrame: frame)?.target
        if target != pendingSnap {
            pendingSnap = target
            if target != nil, tuning.hapticFeedback { haptic() }
        }
    }

    private func windowFrameChanged(_ frame: CGRect?) {
        guard tracker.isActive || pointerActive, !sessionIsPractice else { return }
        lastTargetFrame = frame
        if frame != nil, awaitingFirstFrame {
            awaitingFirstFrame = false
            if tuning.hapticFeedback { haptic() }
        }
        publish { $0.targetFrame = frame }
    }

    // MARK: - Publishing to the UI

    private func enqueuePractice(_ update: GestureUpdate) {
        uiLock.lock()
        if var last = practiceBacklog.last, last.kind == update.kind {
            // Merge with the previous one: the UI only needs the total.
            last.delta = WindowDelta(dx: last.delta.dx + update.delta.dx,
                                     dy: last.delta.dy + update.delta.dy,
                                     dw: last.delta.dw + update.delta.dw,
                                     dh: last.delta.dh + update.delta.dh)
            practiceBacklog[practiceBacklog.count - 1] = last
        } else {
            practiceBacklog.append(update)
        }
        scheduleFlushLocked()
        uiLock.unlock()
    }

    private func publish(_ change: (inout UISnapshot) -> Void) {
        uiLock.lock()
        let before = ui
        change(&ui)
        if ui != before { scheduleFlushLocked() }
        uiLock.unlock()
    }

    /// Call with `uiLock` held.
    private func scheduleFlushLocked() {
        guard !flushScheduled else { return }
        flushScheduled = true
        let wait = max(0, lastFlush + GestureCoordinator.publishInterval - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.flush()
        }
    }

    /// Main thread.
    private func flush() {
        uiLock.lock()
        flushScheduled = false
        lastFlush = ProcessInfo.processInfo.systemUptime
        let snapshot = ui
        let practice = practiceBacklog
        practiceBacklog.removeAll(keepingCapacity: true)
        uiLock.unlock()

        if snapshot.isArmed, !state.isArmed { state.isArmed = true }
        if state.hudTouches != snapshot.touches { state.hudTouches = snapshot.touches }
        if state.targetFrame != snapshot.targetFrame { state.targetFrame = snapshot.targetFrame }
        if state.pendingSnap != snapshot.snap { state.pendingSnap = snapshot.snap }
        if state.activeGesture != snapshot.gesture { state.activeGesture = snapshot.gesture }
        practice.forEach { state.practiceUpdates.send($0) }
        // Last, so listeners that settle on disarm have seen the final deltas.
        if !snapshot.isArmed, state.isArmed { state.isArmed = false }
    }

    // MARK: - Haptics

    /// A light tap on the trackpad. Safe from any thread.
    static func performHaptic() {
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
}
