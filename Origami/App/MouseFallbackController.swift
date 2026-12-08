// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import CoreGraphics
import Foundation

/// Where the mouse fallback sends its gestures. `GestureCoordinator` is the
/// real one; tests record the calls. Called from any thread, in order.
protocol PointerGestureSink: AnyObject {
    func pointerGestureBegan(_ kind: GestureKind, at point: CGPoint)
    func pointerGestureChanged(_ update: GestureUpdate)
    func pointerGestureEnded()
}

extension GestureCoordinator: PointerGestureSink {}

/// The mouse fallback, for Macs without a trackpad: with the modifier keys
/// held, drag with the left button to move the window under the pointer and
/// with the right button to resize it from the nearest corner.
///
///     MouseEventTap ─▶ MouseFallback (which events are ours) ─▶ PointerGestureSink
///
/// The gestures go through the gesture coordinator, so they share the window
/// mover, the indicator and snapping with the trackpad gestures and can
/// never run at the same time as one.
///
/// Threads. Mouse events arrive on the tap's thread and are answered there.
/// Settings are read on the main thread and copied across as a value. One
/// lock guards that value and the state machine.
final class MouseFallbackController {
    /// What the tap's thread needs to know, as a value that can cross threads.
    struct Configuration: Equatable {
        var isEnabled = false
        var combo = ModifierCombo.default
        var isPaused = false
        var isTrusted = false
        var isPracticing = false
        var excludedBundleIDs: Set<String> = []

        /// Origami may take a mouse press at all.
        var isUsable: Bool { isEnabled && isTrusted && !isPaused && !isPracticing }
    }

    /// Marks the clicks Origami posts itself, so its own tap lets them by.
    static let syntheticEventMarker: Int64 = 0x4F52_4947

    private let settings: AppSettings
    private let state: AppState
    private let permissions: PermissionManager
    private weak var sink: PointerGestureSink?
    private let probe: (CGPoint, Set<String>) -> CGRect?

    // Main thread only.
    private var tap: MouseEventTap?
    private var cancellables: Set<AnyCancellable> = []
    private var hasStarted = false

    // Guarded by `lock`.
    private let lock = NSLock()
    private var configuration = Configuration()
    private var machine = MouseFallback()

    /// Create on the main thread.
    init(settings: AppSettings,
         state: AppState,
         permissions: PermissionManager,
         sink: PointerGestureSink,
         probe: @escaping (CGPoint, Set<String>) -> CGRect? = { WindowProbe.target(at: $0, excluding: $1) }) {
        self.settings = settings
        self.state = state
        self.permissions = permissions
        self.sink = sink
        self.probe = probe
    }

    deinit {
        tap?.stop()
    }

    // MARK: - Lifecycle (main thread)

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        settings.objectWillChange
            .sink { [weak self] _ in
                // Fires before the change lands; read the values afterwards.
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)
        state.$isPracticing
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)
        permissions.$isTrusted
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)
        refresh()
    }

    func stop() {
        guard hasStarted else { return }
        hasStarted = false
        cancellables.removeAll()
        apply(Configuration())
        tap?.stop()
        tap = nil
    }

    private func refresh() {
        guard hasStarted else { return }
        let latest = Configuration(isEnabled: settings.mouseFallback,
                                   combo: settings.modifiers,
                                   isPaused: settings.isPaused,
                                   isTrusted: permissions.isTrusted,
                                   isPracticing: state.isPracticing,
                                   excludedBundleIDs: Set(settings.excludedBundleIDs))
        apply(latest)

        // The tap sees every mouse press in the session, so it only exists
        // while it has something to do. It must also be gone before the
        // permission is: a tap left behind without it can hold up input.
        if latest.isEnabled, latest.isTrusted, !latest.isPaused {
            if tap == nil {
                let created = MouseEventTap(handler: { [weak self] type, event in
                    self?.handle(type, event) ?? false
                }, onInterruption: { [weak self] in
                    self?.tapWasInterrupted()
                })
                // Refused if the permission was withdrawn a moment ago. The
                // next change tries again.
                if created.start() { tap = created }
            }
        } else if let existing = tap {
            existing.stop()
            tap = nil
        }
    }

    // MARK: - Decisions (any thread)

    /// Replaces the configuration. A drag in progress that is no longer
    /// allowed ends here.
    func apply(_ latest: Configuration) {
        lock.lock()
        defer { lock.unlock() }
        guard latest != configuration else { return }
        configuration = latest
        if !latest.isUsable { deliver(machine.disarm()) }
    }

    /// One mouse button event. `held` is the modifier keys down at the time.
    /// Returns whether to swallow the event, and any click to hand back to
    /// the app under the pointer.
    func process(_ input: MouseFallback.Input, held: ModifierCombo) -> (consume: Bool, clicks: [MouseFallback.Effect]) {
        lock.lock()
        defer { lock.unlock() }

        let config = configuration
        if machine.ownsButton, !config.isUsable || !MouseFallbackController.stillHeld(held, combo: config.combo) {
            deliver(machine.disarm())
        }
        let armed = config.isUsable && ModifierArming.matches(held, combo: config.combo)
        let result = machine.handle(input, armed: armed) { [probe] point in
            probe(point, config.excludedBundleIDs)
        }
        return (result.consume, deliver(result.effects))
    }

    /// The modifier keys changed with no mouse event to carry the news.
    func modifiersChanged(held: ModifierCombo) {
        lock.lock()
        defer { lock.unlock() }
        if machine.ownsButton, !MouseFallbackController.stillHeld(held, combo: configuration.combo) {
            deliver(machine.disarm())
        }
    }

    /// The tap was off for a while: a release may have been missed.
    func tapWasInterrupted() {
        lock.lock()
        defer { lock.unlock() }
        deliver(machine.reset())
    }

    /// A drag carries on while the combo is held, whatever else is added:
    /// only letting go of one of its keys ends it.
    static func stillHeld(_ held: ModifierCombo, combo: ModifierCombo) -> Bool {
        !combo.isEmpty && ModifierArming.normalized(held, for: combo).isSuperset(of: combo)
    }

    /// Sends gesture effects to the sink and returns the rest (clicks to
    /// hand back). Call with `lock` held, which keeps the sink's calls in
    /// order; the sink only ever queues work.
    @discardableResult
    private func deliver(_ effects: [MouseFallback.Effect]) -> [MouseFallback.Effect] {
        var clicks: [MouseFallback.Effect] = []
        for effect in effects {
            switch effect {
            case .began(let kind, let point): sink?.pointerGestureBegan(kind, at: point)
            case .changed(let update): sink?.pointerGestureChanged(update)
            case .ended: sink?.pointerGestureEnded()
            case .click: clicks.append(effect)
            }
        }
        return clicks
    }

    // MARK: - Events (tap thread)

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // Origami's own handed-back clicks.
        if event.getIntegerValueField(.eventSourceUserData) == MouseFallbackController.syntheticEventMarker {
            return false
        }
        let held = ModifierCombo(cgFlags: event.flags)
        let input: MouseFallback.Input
        switch type {
        case .flagsChanged:
            modifiersChanged(held: held)
            return false
        case .leftMouseDown: input = .down(.left, at: event.location)
        case .leftMouseDragged: input = .dragged(.left, to: event.location)
        case .leftMouseUp: input = .up(.left)
        case .rightMouseDown: input = .down(.right, at: event.location)
        case .rightMouseDragged: input = .dragged(.right, to: event.location)
        case .rightMouseUp: input = .up(.right)
        default: return false
        }

        let outcome = process(input, held: held)
        for case .click(let button, let point) in outcome.clicks {
            MouseFallbackController.postClick(button, at: point, flags: event.flags)
        }
        return outcome.consume
    }

    /// Delivers the click that a press and release without a drag stood for.
    private static func postClick(_ button: MouseFallback.Button, at point: CGPoint, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let types: [CGEventType] = button == .left ? [.leftMouseDown, .leftMouseUp] : [.rightMouseDown, .rightMouseUp]
        for type in types {
            guard let event = CGEvent(mouseEventSource: source,
                                      mouseType: type,
                                      mouseCursorPosition: point,
                                      mouseButton: button == .left ? .left : .right) else { return }
            event.flags = flags
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            event.post(tap: .cgSessionEventTap)
        }
    }
}
