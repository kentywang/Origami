// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// Turns a stream of raw trackpad frames into window deltas.
///
/// One finger moves the window. Two fingers resize it: the window's left and
/// right edges follow the leftmost and rightmost finger, its top and bottom
/// edges follow the highest and lowest finger, so all four edges can move at
/// once and independently. Two fingers travelling together therefore move the
/// window without resizing it.
///
/// The engine is a pure value type: no AppKit, no clocks, no globals. Feed it
/// frames, apply what it returns.
struct GestureEngine {
    struct Configuration: Equatable {
        /// Screen points of window travel per millimetre of finger travel at
        /// sensitivity 1.
        var pointsPerMillimetre: CGFloat = 14
        var moveSensitivity: CGFloat = 1
        var resizeSensitivity: CGFloat = 1
        /// Touches lighter than this are treated as hovering and ignored.
        var minimumTouchSize: CGFloat = 0.05
        /// A finger that appears to jump further than this fraction of the
        /// surface between two frames is a tracking glitch, not a gesture.
        var maximumNormalizedStep: CGFloat = 0.25
        /// Keep width:height constant while resizing.
        var lockAspectRatio = false
        /// Width divided by height of the window being resized. Only used
        /// when `lockAspectRatio` is on.
        var aspectRatio: CGFloat = 1
        /// Resize along one axis only when the fingers spread or close mainly
        /// along it. Shift (`lockAspectRatio`) takes precedence.
        var axisLock = false
        /// Millimetres the finger spread must change before the engine
        /// decides whether a resize is single-axis. Until then the resize is
        /// free, exactly as with `axisLock` off.
        var axisLockDecisionTravel: CGFloat = 3
        /// How many times larger the change along one axis must be than
        /// along the other for the resize to lock to it.
        var axisLockDominance: CGFloat = 3
        /// Millimetres of spread change across a locked axis that give the
        /// lock up, so a deliberate diagonal pinch is never held back.
        var axisLockReleaseTravel: CGFloat = 8
    }

    /// The direction a single-axis resize is locked to.
    enum ResizeAxis: Equatable {
        /// Width only.
        case horizontal
        /// Height only.
        case vertical
    }

    private enum AxisState: Equatable {
        case undecided
        case free
        case locked(ResizeAxis)
    }

    var configuration: Configuration

    /// The axis the resize in progress is locked to, if any.
    var lockedAxis: ResizeAxis? {
        if case .locked(let axis) = axisState { return axis }
        return nil
    }

    private var previous: [TouchPoint] = []
    private var axisState = AxisState.undecided
    /// Change in finger spread, in millimetres: since the two fingers landed
    /// while undecided, across the locked axis while locked.
    private var spread = CGSize.zero
    /// Sub-point remainders carried between frames so slow, precise motion is
    /// not rounded away.
    private var carry = WindowDelta()

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Forget the current fingers. Call when the modifier keys are released.
    mutating func reset() {
        previous = []
        carry = .zero
        resetAxis()
    }

    /// Returns the change to apply for this frame, or `nil` when there is
    /// nothing to do (no fingers, too many fingers, fingers just landed).
    mutating func process(_ frame: TouchFrame) -> GestureUpdate? {
        let touches = frame.touches
            .filter { $0.size >= configuration.minimumTouchSize }
            .sorted { $0.id < $1.id }

        defer { previous = touches }

        guard touches.count == 1 || touches.count == 2 else {
            carry = .zero
            resetAxis()
            return nil
        }
        // A finger landing or lifting changes which finger is which. Start a
        // fresh baseline instead of interpreting the change as motion.
        guard touches.map(\.id) == previous.map(\.id) else {
            carry = .zero
            resetAxis()
            return nil
        }
        for (now, before) in zip(touches, previous) {
            if abs(now.position.x - before.position.x) > configuration.maximumNormalizedStep
                || abs(now.position.y - before.position.y) > configuration.maximumNormalizedStep {
                carry = .zero
                return nil
            }
        }

        let kind: GestureKind = touches.count == 1 ? .move : .resize
        let raw = kind == .move
            ? moveDelta(now: touches[0], before: previous[0], surface: frame.surfaceSize)
            : resizeDelta(now: touches, before: previous, surface: frame.surfaceSize)

        let delta = wholePoints(of: raw)
        return delta.isZero ? nil : GestureUpdate(kind: kind, delta: delta)
    }

    // MARK: - Maths

    private func moveDelta(now: TouchPoint, before: TouchPoint, surface: CGSize) -> WindowDelta {
        let gain = configuration.pointsPerMillimetre * configuration.moveSensitivity
        return WindowDelta(
            dx: (now.position.x - before.position.x) * surface.width * gain,
            // Trackpad y grows upward, screen y grows downward.
            dy: -(now.position.y - before.position.y) * surface.height * gain
        )
    }

    private mutating func resetAxis() {
        axisState = .undecided
        spread = .zero
    }

    private mutating func resizeDelta(now: [TouchPoint], before: [TouchPoint], surface: CGSize) -> WindowDelta {
        let gain = configuration.pointsPerMillimetre * configuration.resizeSensitivity
        let a = Box(now), b = Box(before)

        let left = (a.minX - b.minX) * surface.width * gain
        let right = (a.maxX - b.maxX) * surface.width * gain
        let top = -(a.maxY - b.maxY) * surface.height * gain
        let bottom = -(a.minY - b.minY) * surface.height * gain

        var delta = WindowDelta(dx: left, dy: top, dw: right - left, dh: bottom - top)

        if configuration.lockAspectRatio, configuration.aspectRatio > 0 {
            // Let the dominant axis lead and derive the other from it, growing
            // or shrinking around the window's centre on the derived axis.
            let ratio = configuration.aspectRatio
            if abs(delta.dw) >= abs(delta.dh * ratio) {
                let dh = delta.dw / ratio
                delta.dy += (delta.dh - dh) / 2
                delta.dh = dh
            } else {
                let dw = delta.dh * ratio
                delta.dx += (delta.dw - dw) / 2
                delta.dw = dw
            }
        } else if configuration.axisLock {
            let widthChange = ((a.maxX - a.minX) - (b.maxX - b.minX)) * surface.width
            let heightChange = ((a.maxY - a.minY) - (b.maxY - b.minY)) * surface.height
            delta = axisLocked(delta, widthChange: widthChange, heightChange: heightChange, gain: gain)
        } else {
            resetAxis()
        }
        return delta
    }

    /// Applies the single-axis rule to one frame of a resize.
    ///
    /// The first few millimetres are let through untouched. If they turn out
    /// to run along one axis, the small change that leaked into the other is
    /// taken back and that axis is held from then on: its size stays put and
    /// only the travel the two fingers share still moves the window.
    private mutating func axisLocked(_ raw: WindowDelta,
                                     widthChange: CGFloat,
                                     heightChange: CGFloat,
                                     gain: CGFloat) -> WindowDelta {
        var delta = raw
        switch axisState {
        case .free:
            break

        case .undecided:
            spread.width += widthChange
            spread.height += heightChange
            let width = abs(spread.width), height = abs(spread.height)
            guard max(width, height) >= configuration.axisLockDecisionTravel else { break }
            if width >= height * configuration.axisLockDominance {
                let leaked = spread.height * gain
                delta.dh -= leaked
                delta.dy += leaked / 2
                axisState = .locked(.horizontal)
            } else if height >= width * configuration.axisLockDominance {
                let leaked = spread.width * gain
                delta.dw -= leaked
                delta.dx += leaked / 2
                axisState = .locked(.vertical)
            } else {
                axisState = .free
            }
            spread = .zero

        case .locked(.horizontal):
            spread.height += heightChange
            if abs(spread.height) >= configuration.axisLockReleaseTravel {
                axisState = .free
            } else {
                delta.dy += delta.dh / 2
                delta.dh = 0
            }

        case .locked(.vertical):
            spread.width += widthChange
            if abs(spread.width) >= configuration.axisLockReleaseTravel {
                axisState = .free
            } else {
                delta.dx += delta.dw / 2
                delta.dw = 0
            }
        }
        return delta
    }

    private mutating func wholePoints(of raw: WindowDelta) -> WindowDelta {
        func split(_ value: CGFloat, _ remainder: inout CGFloat) -> CGFloat {
            let total = value + remainder
            let whole = total.rounded()
            remainder = total - whole
            return whole
        }
        return WindowDelta(dx: split(raw.dx, &carry.dx),
                           dy: split(raw.dy, &carry.dy),
                           dw: split(raw.dw, &carry.dw),
                           dh: split(raw.dh, &carry.dh))
    }

    private struct Box {
        let minX, maxX, minY, maxY: CGFloat
        init(_ touches: [TouchPoint]) {
            let xs = touches.map(\.position.x), ys = touches.map(\.position.y)
            minX = xs.min() ?? 0
            maxX = xs.max() ?? 0
            minY = ys.min() ?? 0
            maxY = ys.max() ?? 0
        }
    }
}

/// Decides which snap zone, if any, a pointer position falls in.
enum SnapDetector {
    /// - Parameters:
    ///   - point: location in the same coordinate space as `screenFrame`.
    ///   - screenFrame: the full frame of the screen the point is on,
    ///     top-left origin.
    ///   - margin: how close to an edge counts as "against" it.
    static func target(for point: CGPoint, in screenFrame: CGRect, margin: CGFloat = 12) -> SnapTarget? {
        let nearLeft = point.x <= screenFrame.minX + margin
        let nearRight = point.x >= screenFrame.maxX - margin
        let nearTop = point.y <= screenFrame.minY + margin
        let nearBottom = point.y >= screenFrame.maxY - margin
        // Corners win over edges; a generous corner reach makes them easy to hit.
        let corner = margin * 8
        let inTopBand = point.y <= screenFrame.minY + corner
        let inBottomBand = point.y >= screenFrame.maxY - corner
        let inLeftBand = point.x <= screenFrame.minX + corner
        let inRightBand = point.x >= screenFrame.maxX - corner

        if (nearLeft && inTopBand) || (nearTop && inLeftBand) { return .topLeft }
        if (nearRight && inTopBand) || (nearTop && inRightBand) { return .topRight }
        if (nearLeft && inBottomBand) || (nearBottom && inLeftBand) { return .bottomLeft }
        if (nearRight && inBottomBand) || (nearBottom && inRightBand) { return .bottomRight }
        if nearLeft { return .leftHalf }
        if nearRight { return .rightHalf }
        if nearTop { return .maximize }
        if nearBottom { return nil }
        return nil
    }
}
