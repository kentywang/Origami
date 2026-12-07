// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// Where the gesture indicator is allowed to appear.
enum HUDStyle: String, CaseIterable, Equatable {
    /// In the notch when the gesture is on a display that has one, otherwise
    /// the floating label.
    case automatic
    /// Always the floating label.
    case floating
    /// No indicator at all.
    case off
}

/// One display, described with plain values so the layout decisions below can
/// be tested without a screen. Rectangles are in AppKit's global space
/// (origin bottom-left, y up).
struct DisplayGeometry: Equatable {
    var frame: CGRect
    /// `NSScreen.safeAreaInsets.top`: the height hidden by a camera housing,
    /// zero on every display without one.
    var safeAreaTop: CGFloat
    /// `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea`: the usable
    /// strips either side of the housing. `nil` on displays without one.
    var auxiliaryTopLeft: CGRect?
    var auxiliaryTopRight: CGRect?

    init(frame: CGRect,
         safeAreaTop: CGFloat = 0,
         auxiliaryTopLeft: CGRect? = nil,
         auxiliaryTopRight: CGRect? = nil) {
        self.frame = frame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryTopLeft = auxiliaryTopLeft
        self.auxiliaryTopRight = auxiliaryTopRight
    }
}

/// What to show for a gesture, and where.
enum HUDPlacement: Equatable {
    case hidden
    case floating
    /// The pill in the notch of `displays[displayIndex]`.
    case notch(displayIndex: Int)
}

/// Every geometry decision behind the notch indicator: which display has a
/// notch, whether a gesture belongs in it, and the frames of the pill and of
/// the panel that hosts it.
enum NotchLayout {
    /// Height of the strip that drops below the notch to carry the label.
    static let lipHeight: CGFloat = 28
    /// How far the pill reaches past each side of the notch at the least.
    static let minimumSideGrowth: CGFloat = 12
    /// Space between the label and the pill's edge.
    static let horizontalPadding: CGFloat = 14
    /// Radius of the concave shoulders where the notch meets the top edge.
    static let shoulderRadius: CGFloat = 6
    /// Radius of the notch's two bottom corners.
    static let bottomCornerRadius: CGFloat = 10
    /// The widest the pill may get, so a long label never spans the menu bar.
    static let maximumPillWidth: CGFloat = 420
    /// Room below the pill for the spring to overshoot without clipping.
    static let overshootAllowance: CGFloat = 10

    // MARK: Finding the notch

    /// The rectangle hidden by the camera housing, or `nil` when the display
    /// has none.
    ///
    /// Only the widths of the auxiliary areas are used, measured in from the
    /// display's own edges, so the result is right whether the system reports
    /// those areas in global or in display-local coordinates.
    static func notchRect(of display: DisplayGeometry) -> CGRect? {
        guard display.safeAreaTop > 0,
              let left = display.auxiliaryTopLeft,
              let right = display.auxiliaryTopRight,
              left.width > 0, right.width > 0 else { return nil }
        let width = display.frame.width - left.width - right.width
        // A housing is a small part of the top edge; anything else is not a
        // notch we know how to draw around.
        guard width > 0, width < display.frame.width / 2 else { return nil }
        return CGRect(x: display.frame.minX + left.width,
                      y: display.frame.maxY - display.safeAreaTop,
                      width: width,
                      height: display.safeAreaTop)
    }

    /// Index of the first display with a notch.
    static func notchDisplayIndex(in displays: [DisplayGeometry]) -> Int? {
        displays.firstIndex { notchRect(of: $0) != nil }
    }

    /// Index of the display a window belongs to: the one holding its centre,
    /// or, when the centre is off every display, the one it overlaps most.
    static func displayIndex(containing rect: CGRect, in displays: [DisplayGeometry]) -> Int? {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = displays.firstIndex(where: { $0.frame.contains(centre) }) {
            return hit
        }
        var best: Int?
        var bestArea: CGFloat = 0
        for (index, display) in displays.enumerated() {
            let overlap = display.frame.intersection(rect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                best = index
            }
        }
        return best
    }

    // MARK: Choosing a placement

    /// Where the indicator for a gesture on `windowFrame` goes.
    ///
    /// - Parameter isFullScreen: a full-screen space is in front. The menu
    ///   bar is hidden there and the strip beside the notch is not ours to
    ///   draw in, so the floating label is used.
    static func gesturePlacement(style: HUDStyle,
                                 windowFrame: CGRect,
                                 displays: [DisplayGeometry],
                                 isFullScreen: Bool) -> HUDPlacement {
        switch style {
        case .off:
            return .hidden
        case .floating:
            return .floating
        case .automatic:
            guard !isFullScreen,
                  let index = displayIndex(containing: windowFrame, in: displays),
                  notchRect(of: displays[index]) != nil else { return .floating }
            return .notch(displayIndex: index)
        }
    }

    /// Where a short confirmation that belongs to no window ("Paused",
    /// "Resumed") goes. It is only ever shown in a notch; without one the
    /// menu-bar icon already carries the state.
    static func statusPlacement(style: HUDStyle,
                                displays: [DisplayGeometry],
                                isFullScreen: Bool) -> HUDPlacement {
        guard style == .automatic, !isFullScreen,
              let index = notchDisplayIndex(in: displays) else { return .hidden }
        return .notch(displayIndex: index)
    }

    // MARK: Frames

    /// Size of the opened pill for a label `contentWidth` wide, not counting
    /// the shoulders.
    static func pillSize(notch: CGRect, contentWidth: CGFloat, displayWidth: CGFloat) -> CGSize {
        let wanted = max(notch.width + 2 * minimumSideGrowth,
                         contentWidth + 2 * horizontalPadding)
        let limit = max(notch.width, min(maximumPillWidth, displayWidth - 2 * shoulderRadius))
        return CGSize(width: min(wanted, limit).rounded(.up),
                      height: notch.height + lipHeight)
    }

    /// The opened pill: centred on the notch, hanging from the top edge of
    /// the display.
    static func pillFrame(notch: CGRect, contentWidth: CGFloat, display: DisplayGeometry) -> CGRect {
        let size = pillSize(notch: notch, contentWidth: contentWidth, displayWidth: display.frame.width)
        return CGRect(x: notch.midX - size.width / 2,
                      y: display.frame.maxY - size.height,
                      width: size.width,
                      height: size.height)
    }

    /// The fixed frame of the panel the pill is drawn in: large enough for
    /// the widest pill, on whole points, inside the display, flush with its
    /// top edge. The pill is positioned inside it with `anchorX`.
    static func panelFrame(notch: CGRect, display: DisplayGeometry) -> CGRect {
        let frame = display.frame
        let widest = pillSize(notch: notch, contentWidth: .greatestFiniteMagnitude, displayWidth: frame.width)
        let width = min(frame.width, (widest.width + 2 * shoulderRadius + 2).rounded(.up))
        let height = (notch.height + lipHeight + overshootAllowance).rounded(.up)
        var x = (notch.midX - width / 2).rounded(.down)
        x = min(max(x, frame.minX), frame.maxX - width)
        return CGRect(x: x, y: frame.maxY - height, width: width, height: height)
    }

    /// Horizontal centre of the notch inside the panel, from its left edge.
    static func anchorX(notch: CGRect, panel: CGRect) -> CGFloat {
        notch.midX - panel.minX
    }
}
