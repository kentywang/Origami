// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import Foundation

/// Reports whether the modifier combo is held. Abstracted so the gesture
/// coordinator can be tested without a keyboard.
protocol ModifierMonitoring: AnyObject {
    var combo: ModifierCombo { get set }
    /// Safe to read from any thread.
    var snapshot: ModifierSnapshot { get }
    /// Called, on an unspecified thread, after `snapshot` changed. Read
    /// `snapshot` for the current value.
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
    /// Re-reads the keyboard state from the system. Safe from any thread.
    func reconcile()
}

extension ModifierCombo {
    init(cgFlags: CGEventFlags) {
        var combo: ModifierCombo = []
        if cgFlags.contains(.maskControl) { combo.insert(.control) }
        if cgFlags.contains(.maskAlternate) { combo.insert(.option) }
        if cgFlags.contains(.maskShift) { combo.insert(.shift) }
        if cgFlags.contains(.maskCommand) { combo.insert(.command) }
        if cgFlags.contains(.maskSecondaryFn) { combo.insert(.function) }
        self = combo
    }
}

/// Watches the modifier keys.
///
/// Three inputs feed one `ModifierArming` state machine:
///
///  * global and local `flagsChanged` / `keyDown` monitors, for immediate
///    response (the global one needs Accessibility access);
///  * `reconcile()`, which reads the real keyboard state and needs no
///    permission. The coordinator calls it for every touch frame, and this
///    class calls it on wake, on space and app switches, and four times a
///    second for as long as it believes the combo is held.
///
/// The second input is what guarantees the armed state can never stick, even
/// if a key-up event is lost while another app or a secure field has focus.
final class ModifierMonitor: ModifierMonitoring {
    private let lock = NSLock()
    private var arming: ModifierArming
    private var handler: (() -> Void)?

    // Main thread only.
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var isRunning = false

    init(combo: ModifierCombo = .default) {
        arming = ModifierArming(combo: combo)
    }

    deinit {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        pollTimer?.invalidate()
    }

    var combo: ModifierCombo {
        get { locked { arming.combo } }
        set { mutate { $0.setCombo(newValue) } }
    }

    var snapshot: ModifierSnapshot {
        locked { arming.snapshot }
    }

    var onChange: (() -> Void)? {
        get { locked { handler } }
        set { locked { handler = newValue } }
    }

    /// Main thread.
    func start() {
        guard !isRunning else { return }
        isRunning = true

        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
            return event
        }

        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.reconcile()
            }
            workspaceObservers.append(token)
        }
        reconcile()
    }

    /// Main thread.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers = []
        pollTimer?.invalidate()
        pollTimer = nil
        mutate { $0.update(held: []) }
    }

    func reconcile() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held = ModifierCombo(cgFlags: flags)
        mutate { $0.update(held: held) }
    }

    // MARK: - Private

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let held = ModifierCombo(eventFlags: event.modifierFlags)
            mutate { $0.update(held: held) }
        case .keyDown:
            mutate { $0.keyDown() }
        default:
            break
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Runs `change` on the state machine and tells the listener if the
    /// outcome changed. The listener is called outside the lock.
    private func mutate(_ change: (inout ModifierArming) -> Bool) {
        lock.lock()
        let changed = change(&arming)
        let armed = arming.snapshot.isArmed
        let callback = changed ? handler : nil
        lock.unlock()

        if changed {
            if Thread.isMainThread {
                updatePolling(armed: armed)
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.updatePolling(armed: self.snapshot.isArmed)
                }
            }
        }
        callback?()
    }

    /// While armed, keep checking the real keyboard state so a missed
    /// key-up can only ever cost a quarter of a second. Main thread.
    private func updatePolling(armed: Bool) {
        if armed, isRunning {
            guard pollTimer == nil else { return }
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.reconcile()
            }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        } else {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }
}
