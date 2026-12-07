// SPDX-License-Identifier: GPL-3.0-or-later
//
// Shared value types that flow between the touch input layer, the gesture
// engine and the UI. Everything in this file is pure Foundation/CoreGraphics
// so it can be unit tested without a trackpad.

import CoreGraphics
import Foundation

/// A single finger on the trackpad.
struct TouchPoint: Equatable, Identifiable {
    /// Stable for the lifetime of the touch on one device.
    let id: Int
    /// Normalized position, `(0,0)` bottom-left to `(1,1)` top-right.
    var position: CGPoint
    /// Contact area reported by the device. Resting palms are large,
    /// hovering fingers are close to zero.
    var size: CGFloat

    init(id: Int, position: CGPoint, size: CGFloat = 1) {
        self.id = id
        self.position = position
        self.size = size
    }
}

/// Everything the trackpad reported at one instant.
struct TouchFrame: Equatable {
    var deviceID: Int
    var timestamp: TimeInterval
    var touches: [TouchPoint]
    /// Physical size of the touch surface in millimetres, when the device
    /// reports it. Used so a centimetre of finger travel means the same
    /// thing on a MacBook trackpad and a Magic Trackpad.
    var surfaceSize: CGSize

    static let defaultSurfaceSize = CGSize(width: 130, height: 81)

    init(deviceID: Int = 0,
         timestamp: TimeInterval,
         touches: [TouchPoint],
         surfaceSize: CGSize = TouchFrame.defaultSurfaceSize) {
        self.deviceID = deviceID
        self.timestamp = timestamp
        self.touches = touches
        self.surfaceSize = surfaceSize
    }
}

enum GestureKind: String, Equatable {
    case move
    case resize
}

/// A change to apply to a window frame, in screen points using the
/// Accessibility coordinate space (origin top-left, y grows downward).
struct WindowDelta: Equatable {
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var dw: CGFloat = 0
    var dh: CGFloat = 0

    static let zero = WindowDelta()

    var isZero: Bool { dx == 0 && dy == 0 && dw == 0 && dh == 0 }

    func applied(to frame: CGRect) -> CGRect {
        CGRect(x: frame.origin.x + dx,
               y: frame.origin.y + dy,
               width: frame.width + dw,
               height: frame.height + dh)
    }
}

/// What the gesture engine concluded from the latest frame.
struct GestureUpdate: Equatable {
    var kind: GestureKind
    var delta: WindowDelta
}

/// Where a window lands when a gesture ends against a screen edge.
enum SnapTarget: String, CaseIterable, Equatable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize

    /// The frame for this target inside `visibleFrame`.
    func frame(in visibleFrame: CGRect) -> CGRect {
        let halfW = visibleFrame.width / 2
        let halfH = visibleFrame.height / 2
        let minX = visibleFrame.minX, minY = visibleFrame.minY
        switch self {
        case .leftHalf: return CGRect(x: minX, y: minY, width: halfW, height: visibleFrame.height)
        case .rightHalf: return CGRect(x: minX + halfW, y: minY, width: halfW, height: visibleFrame.height)
        case .topHalf: return CGRect(x: minX, y: minY, width: visibleFrame.width, height: halfH)
        case .bottomHalf: return CGRect(x: minX, y: minY + halfH, width: visibleFrame.width, height: halfH)
        case .topLeft: return CGRect(x: minX, y: minY, width: halfW, height: halfH)
        case .topRight: return CGRect(x: minX + halfW, y: minY, width: halfW, height: halfH)
        case .bottomLeft: return CGRect(x: minX, y: minY + halfH, width: halfW, height: halfH)
        case .bottomRight: return CGRect(x: minX + halfW, y: minY + halfH, width: halfW, height: halfH)
        case .maximize: return visibleFrame
        }
    }
}

/// A source of raw trackpad frames. Frames may be delivered on any thread.
protocol TouchSource: AnyObject {
    var onFrame: ((TouchFrame) -> Void)? { get set }
    /// `false` when no multitouch device is present (for example a Mac mini
    /// with only a mouse attached).
    var isAvailable: Bool { get }
    func start()
    func stop()
}
