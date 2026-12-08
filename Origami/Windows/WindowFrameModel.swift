// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// The three things Origami does to a window. `AXWindow` is the real one;
/// tests use a fake.
protocol WindowHandle: AnyObject {
    /// The window's frame right now, or `nil` if it cannot be read (the app
    /// is hung, the window closed, access was revoked).
    func currentFrame() -> CGRect?
    @discardableResult func setOrigin(_ origin: CGPoint) -> Bool
    @discardableResult func setSize(_ size: CGSize) -> Bool
}

/// Origami's own idea of where the window being gestured should be.
///
/// The frame is tracked here, in floating point, for the whole gesture and
/// written to the window as absolute values. It is never rebuilt from what
/// the window reports, so slow, sub-point motion is not rounded away.
///
/// Windows do not always do as they are told: they have minimum and maximum
/// sizes, some cannot be resized at all, some only accept sizes on a grid
/// (Terminal), and macOS will not let a title bar go under the menu bar. The
/// model handles each case so the window never creeps:
///
///  * A size the window refuses outright becomes a learned limit and that
///    axis is frozen there: neither its size nor its origin changes.
///  * A size the window is merely late to accept (a grid) stays pending, and
///    the origin is held where it belongs for the size actually applied.
///  * A position the window refuses is adopted, so the model does not run
///    away from the window.
///
/// Displays rarely meet along a line a title bar may rest on: between two
/// stacked displays lie a menu bar and often a Dock, and a narrow window
/// cannot keep enough of itself on either of two side-by-side displays while
/// crossing. A window pushed into such a strip is held at its edge, and the
/// distance it has been pushed is remembered (`overshoot`) so that a steady
/// drag carries it over to the next display instead of leaving it stuck.
struct WindowFrameModel {
    /// One dimension of the window: x and width, or y and height.
    struct Axis: Equatable {
        var origin: CGFloat
        var length: CGFloat
        var minLength: CGFloat
        var maxLength = CGFloat.greatestFiniteMagnitude
        /// Size asked for but not (yet) given: wanted minus actual.
        var pendingLength: CGFloat = 0
        /// Correction to the origin while `pendingLength` is outstanding, so
        /// the edge the user is not pushing stays put.
        var pendingOrigin: CGFloat = 0
        /// Share of the last size change that came from the leading (left or
        /// top) edge, 0…1.
        var leadingShare: CGFloat = 0.5

        init(origin: CGFloat, length: CGFloat) {
            self.origin = origin
            self.length = length
            minLength = min(length, WindowFrameModel.smallestLength)
        }

        var targetOrigin: CGFloat { (origin + pendingOrigin).rounded() }
        var targetLength: CGFloat { length.rounded() }

        mutating func propose(originDelta: CGFloat, lengthDelta: CGFloat) {
            let leading = originDelta
            let trailing = originDelta + lengthDelta
            let travel = abs(leading) + abs(trailing)
            let share = travel > 0 ? abs(leading) / travel : 0.5
            if lengthDelta != 0 { leadingShare = share }

            let wanted = length + lengthDelta
            let allowed = min(max(wanted, minLength), maxLength)
            let excess = wanted - allowed
            // Whatever part of the size change is not allowed is taken back
            // out of the origin, in proportion to how much the leading edge
            // contributed. A pinch against the minimum size therefore leaves
            // the origin exactly where it was.
            origin += originDelta + excess * share
            length = allowed

            let accepted = lengthDelta - excess
            if pendingLength != 0, accepted != 0, (accepted > 0) == (pendingLength > 0) {
                // The window is already holding out on this axis. Assume it
                // will keep doing so, which avoids a visible wobble.
                pendingLength += accepted
                pendingOrigin += accepted * share
            }
        }

        mutating func reconcile(writtenOrigin: CGFloat, actualOrigin: CGFloat, actualLength: CGFloat) {
            let error = targetLength - actualLength
            if abs(error) <= 1 {
                // Accepted. A one-point rounding difference is carried so
                // the origin does not step back and forth around it.
                pendingLength = error
                pendingOrigin = error * leadingShare
                if abs(actualOrigin - writtenOrigin) > 1 {
                    // The position was refused (menu bar, a pinned window).
                    // Follow the window so the model cannot run away from it.
                    origin = actualOrigin - pendingOrigin
                }
            } else if abs(error) > WindowFrameModel.softRefusalSlack {
                // A real limit. Remember it and freeze the axis there.
                if error > 0 { maxLength = actualLength } else { minLength = actualLength }
                pendingOrigin += (error - pendingLength) * leadingShare
                origin += pendingOrigin
                length = actualLength
                pendingLength = 0
                pendingOrigin = 0
            } else {
                // Possibly a window that only takes sizes on a grid. Keep
                // asking, and keep the origin matched to the applied size.
                if pendingLength != 0, (error > 0) == (pendingLength > 0) {
                    if abs(error) < abs(pendingLength) {
                        pendingOrigin *= error / pendingLength
                    } else {
                        pendingOrigin += (error - pendingLength) * leadingShare
                    }
                } else {
                    pendingOrigin = error * leadingShare
                }
                pendingLength = error
            }
        }
    }

    /// A refused size within this many points may just be a sizing grid.
    /// Beyond it the refusal is treated as a hard limit.
    static let softRefusalSlack: CGFloat = 24
    /// Origami never shrinks a window below this, unless it started smaller.
    static let smallestLength: CGFloat = 60

    private(set) var x: Axis
    private(set) var y: Axis
    let canMove: Bool
    let canResize: Bool
    /// The frame the window last reported.
    private(set) var actual: CGRect
    /// How far a move has been pushed past the last place the window may
    /// rest. Zero whenever the window is where the fingers put it.
    private(set) var overshoot = CGPoint.zero

    /// The most overshoot that is remembered, per axis. Enough to cross a
    /// tall Dock plus a menu bar, and little enough that a window pressed
    /// against the outer edge of the desktop comes back at once.
    static let maximumOvershoot: CGFloat = 160

    init(frame: CGRect, canMove: Bool = true, canResize: Bool = true) {
        x = Axis(origin: frame.minX, length: frame.width)
        y = Axis(origin: frame.minY, length: frame.height)
        self.canMove = canMove
        self.canResize = canResize
        actual = frame
    }

    /// The integral frame the window should have now.
    var target: CGRect {
        CGRect(x: x.targetOrigin, y: y.targetOrigin, width: x.targetLength, height: y.targetLength)
    }

    /// The part of `delta` this window can honour at all.
    func permitted(_ delta: WindowDelta) -> WindowDelta {
        var result = delta
        if !canResize {
            // A fixed-size window can still be carried by two fingers
            // travelling together, but an edge moving on its own does nothing.
            if result.dw != 0 { result.dx = 0; result.dw = 0 }
            if result.dh != 0 { result.dy = 0; result.dh = 0 }
        }
        if !canMove {
            result.dx = 0
            result.dy = 0
        }
        return result
    }

    /// Moves the model by `delta` and returns the frame to write.
    mutating func propose(_ delta: WindowDelta, screens: ScreenLayout) -> CGRect {
        let allowed = permitted(delta)
        x.propose(originDelta: allowed.dx, lengthDelta: allowed.dw)
        y.propose(originDelta: allowed.dy, lengthDelta: allowed.dh)

        // Only a plain move builds up overshoot. A resize that presses an
        // edge against the menu bar must stay on its display.
        let isMove = allowed.dw == 0 && allowed.dh == 0
        if !isMove { overshoot = .zero }
        let pushX = WindowFrameModel.direction(of: allowed.dx, else: overshoot.x)
        let pushY = WindowFrameModel.direction(of: allowed.dy, else: overshoot.y)
        // Turning back cancels what was pushed, so the window answers at once.
        if overshoot.x * pushX < 0 { overshoot.x = 0 }
        if overshoot.y * pushY < 0 { overshoot.y = 0 }

        let wanted = target
        // Where the fingers have really taken the window.
        let pushed = wanted.offsetBy(dx: overshoot.x, dy: overshoot.y)
        let clamped = screens.clampedOrigin(for: pushed)
        let shiftX = clamped.x - wanted.minX
        let shiftY = clamped.y - wanted.minY
        if shiftX != 0 { x.origin += shiftX }
        if shiftY != 0 {
            y.origin += shiftY
            // Pushing the top edge up into the menu bar must not make the
            // window grow downward instead.
            if allowed.dh != 0, shiftY > 0, y.length - shiftY >= y.minLength {
                y.length -= shiftY
            }
        }
        if isMove {
            // Keep only what points the way the window is being pushed.
            // After a hop to the next display the remainder points back, and
            // carrying it would let the smallest tremor hop the window home.
            let limit = WindowFrameModel.maximumOvershoot
            let restX = pushed.minX - clamped.x
            let restY = pushed.minY - clamped.y
            overshoot.x = restX * pushX > 0 ? min(max(restX, -limit), limit) : 0
            overshoot.y = restY * pushY > 0 ? min(max(restY, -limit), limit) : 0
        }
        return target
    }

    /// -1, 0 or 1: the sign of `value`, or of `fallback` when it is zero.
    private static func direction(of value: CGFloat, else fallback: CGFloat) -> CGFloat {
        let decisive = value != 0 ? value : fallback
        return decisive > 0 ? 1 : (decisive < 0 ? -1 : 0)
    }

    /// Compares what was written with what the window did. Returns a
    /// corrected origin when the window should be repositioned.
    mutating func reconcile(written: CGRect, actual reported: CGRect) -> CGPoint? {
        x.reconcile(writtenOrigin: written.minX, actualOrigin: reported.minX, actualLength: reported.width)
        y.reconcile(writtenOrigin: written.minY, actualOrigin: reported.minY, actualLength: reported.height)
        actual = reported
        let corrected = target.origin
        let changedOurMind = abs(corrected.x - written.minX) >= 1 || abs(corrected.y - written.minY) >= 1
        let windowIsElsewhere = abs(corrected.x - reported.minX) >= 1 || abs(corrected.y - reported.minY) >= 1
        return changedOurMind && windowIsElsewhere ? corrected : nil
    }

    /// Applies `delta` to `window`. Returns the window's frame afterwards, or
    /// `nil` when the window stopped answering and the gesture should end.
    mutating func apply(_ delta: WindowDelta, to window: WindowHandle, screens: ScreenLayout) -> CGRect? {
        guard !permitted(delta).isZero else { return actual }
        let goal = propose(delta, screens: screens)
        let resizing = goal.size != actual.size

        // Size, position, size: the first write lets a window shrink before
        // it moves, the second lets it grow after it has moved away from a
        // screen edge that would have clipped it.
        if resizing { window.setSize(goal.size) }
        if resizing || goal.origin != actual.origin { window.setOrigin(goal.origin) }
        if resizing { window.setSize(goal.size) }

        guard let reported = window.currentFrame() else { return nil }
        if let corrected = reconcile(written: goal, actual: reported) {
            if window.setOrigin(corrected) {
                actual.origin = corrected
            }
        }
        return actual
    }
}
