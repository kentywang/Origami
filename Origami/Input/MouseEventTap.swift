// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// An event tap on the mouse buttons and the modifier keys, for the mouse
/// fallback.
///
/// The tap is an active one: its handler decides, event by event, whether
/// the event goes on to the app under the pointer. Every mouse press in the
/// session waits for that answer, so the tap runs on a thread of its own
/// where nothing else can hold it up, and it only exists while the mouse
/// fallback is switched on.
///
/// macOS switches a tap off if its handler is ever too slow, and whenever
/// secure input starts. The tap switches itself back on and reports the
/// interruption, because events may have been missed in between.
///
/// Creating the tap needs the Accessibility permission Origami already has.
final class MouseEventTap {
    /// Called on the tap's thread for every mouse button event and modifier
    /// change. Return `true` to keep the event from everything else.
    typealias Handler = (CGEventType, CGEvent) -> Bool

    /// Shared with the tap's thread, which keeps it alive until it exits.
    fileprivate final class Context {
        private let lock = NSLock()
        private var handler: Handler?
        private var interruption: (() -> Void)?
        private var port: CFMachPort?
        private var runLoop: CFRunLoop?
        private var stopped = false

        init(handler: @escaping Handler, interruption: @escaping () -> Void) {
            self.handler = handler
            self.interruption = interruption
        }

        func attach(_ port: CFMachPort) {
            lock.lock()
            self.port = port
            lock.unlock()
        }

        /// The tap's thread: serve events until `stop()`.
        func run() {
            lock.lock()
            let port = self.port
            let alreadyStopped = stopped
            if !alreadyStopped { runLoop = CFRunLoopGetCurrent() }
            lock.unlock()
            guard let port, !alreadyStopped else { return }

            // No source if `stop()` got in first and the port is already dead.
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }

        func stop() {
            lock.lock()
            stopped = true
            handler = nil
            interruption = nil
            let port = self.port
            let runLoop = self.runLoop
            self.port = nil
            self.runLoop = nil
            lock.unlock()

            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                // Removes the run loop source too, which lets the thread's
                // run loop finish even if it had not started yet.
                CFMachPortInvalidate(port)
            }
            if let runLoop { CFRunLoopStop(runLoop) }
        }

        /// Returns `true` to swallow the event.
        func dispatch(_ type: CGEventType, _ event: CGEvent) -> Bool {
            lock.lock()
            let handler = self.handler
            let interruption = self.interruption
            let port = self.port
            lock.unlock()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                // Not sent for our own `stop()`: by then `port` is gone.
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
                interruption?()
                return false
            }
            return handler?(type, event) ?? false
        }
    }

    private static let eventTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseDragged, .leftMouseUp,
        .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .flagsChanged,
    ]

    private let handler: Handler
    private let interruption: () -> Void
    private var context: Context?

    /// - Parameters:
    ///   - handler: called on the tap's thread.
    ///   - onInterruption: called on the tap's thread after the tap was
    ///     switched off by macOS and has been switched back on.
    init(handler: @escaping Handler, onInterruption: @escaping () -> Void) {
        self.handler = handler
        interruption = onInterruption
    }

    deinit {
        context?.stop()
    }

    var isRunning: Bool { context != nil }

    /// Main thread. Returns `false` when macOS refuses the tap, which it
    /// does without the Accessibility permission.
    @discardableResult
    func start() -> Bool {
        guard context == nil else { return true }
        let context = Context(handler: handler, interruption: interruption)
        var mask: CGEventMask = 0
        for type in MouseEventTap.eventTypes {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                           place: .headInsertEventTap,
                                           options: .defaultTap,
                                           eventsOfInterest: mask,
                                           callback: mouseEventTapCallback,
                                           userInfo: Unmanaged.passUnretained(context).toOpaque()) else {
            return false
        }
        context.attach(port)
        self.context = context

        let thread = Thread { context.run() }
        thread.name = "app.origami.mouse-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    /// Main thread. No handler is called after this returns, except one
    /// that was already running.
    func stop() {
        context?.stop()
        context = nil
    }
}

private func mouseEventTapCallback(proxy: CGEventTapProxy,
                                   type: CGEventType,
                                   event: CGEvent,
                                   userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    // The thread running this callback holds a strong reference.
    let context = Unmanaged<MouseEventTap.Context>.fromOpaque(userInfo).takeUnretainedValue()
    return context.dispatch(type, event) ? nil : Unmanaged.passUnretained(event)
}
