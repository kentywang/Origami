// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// The corner of a window that a mouse resize drags. The opposite corner
/// stays where it is.
enum ResizeCorner: String, Equatable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    /// The corner of `frame` closest to `point`. Both are in Accessibility
    /// coordinates (origin top-left, y grows downward).
    static func nearest(to point: CGPoint, in frame: CGRect) -> ResizeCorner {
        let left = point.x < frame.midX
        let top = point.y < frame.midY
        switch (left, top) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    /// The change to a window when this corner is dragged by `(dx, dy)`.
    func delta(dx: CGFloat, dy: CGFloat) -> WindowDelta {
        switch self {
        case .topLeft: return WindowDelta(dx: dx, dy: dy, dw: -dx, dh: -dy)
        case .topRight: return WindowDelta(dx: 0, dy: dy, dw: dx, dh: -dy)
        case .bottomLeft: return WindowDelta(dx: dx, dy: 0, dw: -dx, dh: dy)
        case .bottomRight: return WindowDelta(dx: 0, dy: 0, dw: dx, dh: dy)
        }
    }
}

/// Decides what a stream of mouse button events means while the mouse
/// fallback is on: which events belong to Origami, and what they do to the
/// window.
///
/// With the modifier keys held, dragging with the left button moves the
/// window under the pointer and dragging with the right button resizes it
/// from the corner nearest to where the drag started.
///
/// The rules about which events are swallowed matter as much as the maths,
/// because a swallowed event never reaches the app under the pointer:
///
///  * Nothing is swallowed unless a press arrives while armed and over a
///    window Origami may touch. Every other event passes through untouched.
///  * Once a press has been taken, the drags and the release of that same
///    button are taken too, so the app never sees half a click. That holds
///    even if the modifier keys are let go in the middle of the drag.
///  * A press and release with no drag in between was a click, not a drag.
///    It is handed back (`Effect.click`) so it can be delivered after all.
///  * The other mouse button is never touched while one is in use.
///
/// Pure state machine: no events, no clocks, no globals.
struct MouseFallback {
    enum Button: Equatable {
        case left, right

        /// What dragging with this button does.
        var gesture: GestureKind { self == .left ? .move : .resize }
    }

    /// Positions are in Accessibility coordinates.
    enum Input: Equatable {
        case down(Button, at: CGPoint)
        case dragged(Button, to: CGPoint)
        case up(Button)
    }

    enum Effect: Equatable {
        /// A gesture started on the window under `at`.
        case began(GestureKind, at: CGPoint)
        case changed(GestureUpdate)
        case ended
        /// The press was not a drag after all. Deliver an ordinary click.
        case click(Button, at: CGPoint)
    }

    struct Result: Equatable {
        /// Keep this event from the app under the pointer.
        var consume = false
        var effects: [Effect] = []
    }

    /// How far the pointer must travel with the button down before the press
    /// counts as a drag.
    static let dragSlop: CGFloat = 3

    private enum State: Equatable {
        case idle
        /// Button down, not yet dragged.
        case pressed(Button, origin: CGPoint, corner: ResizeCorner)
        case dragging(Button, last: CGPoint, corner: ResizeCorner)
        /// The gesture is over but the button is still down. Its remaining
        /// events are swallowed.
        case draining(Button)
    }

    private var state = State.idle

    init() {}

    /// A button press has been taken and not yet released.
    var ownsButton: Bool { state != .idle }

    /// A window is being moved or resized.
    var isDragging: Bool {
        if case .dragging = state { return true }
        return false
    }

    /// - Parameters:
    ///   - armed: the modifier keys are held and Origami may act. Only
    ///     consulted for a press.
    ///   - target: the frame of the window under a point, or `nil` when
    ///     there is nothing there Origami may touch. Only called for a press
    ///     while armed.
    mutating func handle(_ input: Input, armed: Bool, target: (CGPoint) -> CGRect?) -> Result {
        switch input {
        case .down(let button, let point):
            var result = Result()
            if owned == button {
                // The release went missing. Close the old press first.
                result.effects = reset()
            }
            guard state == .idle, armed, let frame = target(point) else { return result }
            state = .pressed(button, origin: point, corner: ResizeCorner.nearest(to: point, in: frame))
            result.consume = true
            return result

        case .dragged(let button, let point):
            guard owned == button else { return Result() }
            switch state {
            case .pressed(_, let origin, let corner):
                guard hypot(point.x - origin.x, point.y - origin.y) >= MouseFallback.dragSlop else {
                    return Result(consume: true)
                }
                state = .dragging(button, last: point, corner: corner)
                let update = MouseFallback.update(button, corner: corner, from: origin, to: point)
                return Result(consume: true, effects: [.began(button.gesture, at: origin), .changed(update)])
            case .dragging(_, let last, let corner):
                state = .dragging(button, last: point, corner: corner)
                let update = MouseFallback.update(button, corner: corner, from: last, to: point)
                return Result(consume: true, effects: update.delta.isZero ? [] : [.changed(update)])
            case .draining, .idle:
                return Result(consume: true)
            }

        case .up(let button):
            guard owned == button else { return Result() }
            defer { state = .idle }
            switch state {
            case .pressed(_, let origin, _):
                return Result(consume: true, effects: [.click(button, at: origin)])
            case .dragging:
                return Result(consume: true, effects: [.ended])
            case .draining, .idle:
                return Result(consume: true)
            }
        }
    }

    /// The modifier keys were released, or Origami was paused, with a button
    /// still down. Ends the gesture; the rest of that button's events are
    /// still swallowed.
    mutating func disarm() -> [Effect] {
        switch state {
        case .pressed(let button, _, _):
            state = .draining(button)
            return []
        case .dragging(let button, _, _):
            state = .draining(button)
            return [.ended]
        case .draining, .idle:
            return []
        }
    }

    /// Forget everything, for when events may have been missed.
    mutating func reset() -> [Effect] {
        let wasDragging = isDragging
        state = .idle
        return wasDragging ? [.ended] : []
    }

    // MARK: - Private

    private var owned: Button? {
        switch state {
        case .idle: return nil
        case .pressed(let button, _, _), .dragging(let button, _, _), .draining(let button): return button
        }
    }

    private static func update(_ button: Button, corner: ResizeCorner, from: CGPoint, to: CGPoint) -> GestureUpdate {
        let dx = to.x - from.x, dy = to.y - from.y
        switch button {
        case .left: return GestureUpdate(kind: .move, delta: WindowDelta(dx: dx, dy: dy))
        case .right: return GestureUpdate(kind: .resize, delta: corner.delta(dx: dx, dy: dy))
        }
    }
}
