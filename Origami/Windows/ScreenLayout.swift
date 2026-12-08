// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// A snapshot of the attached displays in Accessibility coordinates: origin
/// at the top-left corner of the primary display, y growing downward. That
/// is the space window frames and the pointer location are reported in.
///
/// A value type so it can be handed to background queues; `NSScreen` itself
/// is only read on the main thread.
struct ScreenLayout: Equatable {
    struct Screen: Equatable {
        /// The whole display.
        var frame: CGRect
        /// The display minus the menu bar and the Dock.
        var visibleFrame: CGRect
    }

    /// Height of the strip at the top of a window that must stay reachable.
    static let titleBarHeight: CGFloat = 28
    /// How much of that strip must stay on screen horizontally.
    static let minimumReach: CGFloat = 80

    var screens: [Screen]

    init(screens: [Screen] = []) {
        self.screens = screens
    }

    /// Builds a layout from AppKit-style rectangles (origin bottom-left of
    /// the primary display, y growing upward). The first entry must be the
    /// primary display, as in `NSScreen.screens`.
    init(cocoaScreens: [(frame: CGRect, visibleFrame: CGRect)]) {
        let primaryHeight = cocoaScreens.first?.frame.height ?? 0
        screens = cocoaScreens.map {
            Screen(frame: ScreenLayout.flip($0.frame, primaryHeight: primaryHeight),
                   visibleFrame: ScreenLayout.flip($0.visibleFrame, primaryHeight: primaryHeight))
        }
    }

    /// Converts between AppKit and Accessibility coordinates. The conversion
    /// is its own inverse.
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func flip(_ point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    func screen(containing point: CGPoint) -> Screen? {
        screens.first { $0.frame.contains(point) }
    }

    /// The display a window belongs to: the one holding its centre, else
    /// the one it overlaps most. Same rule as the HUD's snap preview.
    func screen(forWindow frame: CGRect) -> Screen? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if let hit = screen(containing: centre) { return hit }
        var best: Screen?
        var bestArea: CGFloat = 0
        for candidate in screens {
            let overlap = candidate.frame.intersection(frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                best = candidate
            }
        }
        return best ?? screens.first
    }

    // MARK: - Snapping

    /// The snap zone under `point`, and the frame a window dropped there
    /// should take. The zone is judged against the display the pointer is
    /// on; the window lands on the display it is on (`windowFrame`), which
    /// is where the HUD draws the preview. Edges shared with a neighbouring
    /// display do not snap: the pointer crosses those on its way to the
    /// other screen.
    func snap(at point: CGPoint,
              windowFrame: CGRect? = nil,
              margin: CGFloat = 12) -> (target: SnapTarget, frame: CGRect)? {
        guard let screen = screen(containing: point) else { return nil }
        let reach = margin + 2
        let far: CGFloat = 100_000
        var edges = screen.frame
        func isOnAnotherScreen(_ probe: CGPoint) -> Bool {
            screens.contains { $0 != screen && $0.frame.contains(probe) }
        }
        // Push shared edges far away so the detector never sees the pointer
        // as being against them.
        if isOnAnotherScreen(CGPoint(x: screen.frame.minX - reach, y: point.y)) {
            edges.origin.x -= far
            edges.size.width += far
        }
        if isOnAnotherScreen(CGPoint(x: screen.frame.maxX + reach, y: point.y)) {
            edges.size.width += far
        }
        if isOnAnotherScreen(CGPoint(x: point.x, y: screen.frame.minY - reach)) {
            edges.origin.y -= far
            edges.size.height += far
        }
        if isOnAnotherScreen(CGPoint(x: point.x, y: screen.frame.maxY + reach)) {
            edges.size.height += far
        }
        guard let target = SnapDetector.target(for: point, in: edges, margin: margin) else { return nil }
        let destination = windowFrame.flatMap { self.screen(forWindow: $0) } ?? screen
        return (target, target.frame(in: destination.visibleFrame))
    }

    // MARK: - Keeping windows reachable

    /// The origin closest to `frame.origin` that keeps part of the window's
    /// title bar inside the visible area of some display, so a window can
    /// never be dragged to where it cannot be grabbed again.
    func clampedOrigin(for frame: CGRect) -> CGPoint {
        var best: CGPoint?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for screen in screens {
            let visible = screen.visibleFrame
            guard visible.width > 0, visible.height > 0 else { continue }
            let reach = min(frame.width, ScreenLayout.minimumReach)
            let minX = visible.minX - frame.width + reach
            let maxX = max(minX, visible.maxX - reach)
            let minY = visible.minY
            let maxY = max(minY, visible.maxY - ScreenLayout.titleBarHeight)
            let candidate = CGPoint(x: min(max(frame.minX, minX), maxX),
                                    y: min(max(frame.minY, minY), maxY))
            let distance = hypot(candidate.x - frame.minX, candidate.y - frame.minY)
            if distance < bestDistance {
                bestDistance = distance
                best = candidate
            }
        }
        return best ?? frame.origin
    }
}

#if canImport(AppKit)
extension ScreenLayout {
    /// The displays as they are right now. Main thread only.
    static func current() -> ScreenLayout {
        ScreenLayout(cocoaScreens: NSScreen.screens.map { (frame: $0.frame, visibleFrame: $0.visibleFrame) })
    }
}
#endif
