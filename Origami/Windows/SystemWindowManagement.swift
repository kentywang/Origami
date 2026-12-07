// SPDX-License-Identifier: GPL-3.0-or-later
//
// What Origami can work out about Stage Manager and about windows that macOS
// (or another tool) has tiled.
//
// Neither has a public API. Everything in this file is therefore a heuristic,
// and each one says so where it is defined. The rules they feed are chosen so
// that a wrong guess costs little: a snapped window a little narrower than it
// could be, or a gesture that needs a few more millimetres before it takes.
// None of them has been checked on hardware; see the notes on each.

import CoreGraphics
import Foundation

// MARK: - Stage Manager

/// Whether Stage Manager is on, and where it keeps its strip of recent apps.
///
/// Heuristic. Read from two preference domains that are not documented:
///
///  * `com.apple.WindowManager`, `GloballyEnabled`: Stage Manager is on.
///  * `com.apple.WindowManager`, `AutoHide`: "Show recent apps in Stage
///    Manager" is off, so the strip stays hidden until the pointer reaches
///    the screen edge.
///  * `com.apple.dock`, `orientation`: with the Dock on the left the strip
///    moves to the right edge.
///
/// These keys have been stable since Stage Manager arrived in macOS 13 and
/// other window managers read the same ones, but Apple may change them in
/// any release. A missing or unreadable key counts as "off", which leaves
/// Origami behaving exactly as it does without Stage Manager.
struct StageManagerState: Equatable {
    enum StripEdge: Equatable {
        case left
        case right
    }

    /// Width set aside for the strip, in points.
    ///
    /// Heuristic. macOS does not publish the strip's size and it varies a
    /// little with the display. This is a round figure meant to clear the
    /// thumbnails; it has not been measured on hardware.
    static let stripWidth: CGFloat = 190
    /// The strip never takes more than this share of a display, so a small
    /// or portrait display keeps a usable area.
    static let largestStripShare: CGFloat = 0.25

    static let windowManagerDomain = "com.apple.WindowManager"
    static let dockDomain = "com.apple.dock"

    var isEnabled = false
    /// The strip of recent apps is shown beside the windows, not hidden.
    var showsRecentApps = false
    var stripEdge = StripEdge.left

    init(isEnabled: Bool = false, showsRecentApps: Bool = false, stripEdge: StripEdge = .left) {
        self.isEnabled = isEnabled
        self.showsRecentApps = showsRecentApps
        self.stripEdge = stripEdge
    }

    /// Builds the state from the raw preference values, as read from the two
    /// domains. Anything of an unexpected type counts as absent.
    init(windowManager: [String: Any], dock: [String: Any]) {
        isEnabled = (windowManager["GloballyEnabled"] as? Bool) ?? false
        let autoHide = (windowManager["AutoHide"] as? Bool) ?? false
        showsRecentApps = isEnabled && !autoHide
        stripEdge = (dock["orientation"] as? String) == "left" ? .right : .left
    }

    /// Origami should keep clear of the strip.
    var reservesStrip: Bool {
        isEnabled && showsRecentApps
    }

    /// The part of `visibleFrame` the strip is taken to occupy, or `nil`
    /// when there is no strip to keep clear of.
    ///
    /// Heuristic: a full-height band at one edge. The real strip is shorter
    /// than the display and macOS hides it when a window covers it.
    func stripZone(in visibleFrame: CGRect) -> CGRect? {
        guard reservesStrip, visibleFrame.width > 0, visibleFrame.height > 0 else { return nil }
        let width = min(StageManagerState.stripWidth,
                        (visibleFrame.width * StageManagerState.largestStripShare).rounded(.down))
        guard width > 0 else { return nil }
        let x = stripEdge == .left ? visibleFrame.minX : visibleFrame.maxX - width
        return CGRect(x: x, y: visibleFrame.minY, width: width, height: visibleFrame.height)
    }

    /// `visibleFrame` without the strip: the area a snapped window should
    /// fill, so that snapping does not bury the strip.
    func snapArea(in visibleFrame: CGRect) -> CGRect {
        guard let strip = stripZone(in: visibleFrame) else { return visibleFrame }
        var area = visibleFrame
        area.size.width -= strip.width
        if stripEdge == .left { area.origin.x += strip.width }
        return area
    }

    /// Moves a snap frame that was worked out for the whole of
    /// `visibleFrame` into the area beside the strip, keeping its
    /// proportions: a left half stays the left half of what is left.
    /// Returns `frame` unchanged when there is no strip.
    func fit(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect {
        let area = snapArea(in: visibleFrame)
        guard area != visibleFrame, visibleFrame.width > 0 else { return frame }
        let scale = area.width / visibleFrame.width
        return CGRect(x: area.minX + (frame.minX - visibleFrame.minX) * scale,
                      y: frame.minY,
                      width: frame.width * scale,
                      height: frame.height)
    }

    /// As above, for a snap frame anywhere on the desktop: it is fitted
    /// beside the strip of the display it lies on.
    func fit(_ frame: CGRect, screens: ScreenLayout) -> CGRect {
        guard reservesStrip, let screen = screens.screen(forWindow: frame) else { return frame }
        return fit(frame, in: screen.visibleFrame)
    }

    /// Whether `point` is over the strip of the display it is on.
    func isOverStrip(_ point: CGPoint, screens: ScreenLayout) -> Bool {
        guard reservesStrip, let screen = screens.screen(containing: point) else { return false }
        return stripZone(in: screen.visibleFrame)?.contains(point) ?? false
    }
}

#if os(macOS)
extension StageManagerState {
    private static let cacheLock = NSLock()
    private static var cached: (state: StageManagerState, time: TimeInterval)?
    /// How long a reading is reused. Long enough that the HUD can ask on
    /// every frame, short enough that switching Stage Manager on or off is
    /// picked up by the next gesture.
    private static let cacheLifetime: TimeInterval = 1

    /// The state right now. Safe to call from any thread.
    static func current() -> StageManagerState {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached, now - cached.time < cacheLifetime { return cached.state }
        let state = StageManagerState(
            windowManager: values(["GloballyEnabled", "AutoHide"], in: windowManagerDomain),
            dock: values(["orientation"], in: dockDomain))
        cached = (state, now)
        return state
    }

    private static func values(_ keys: [String], in domain: String) -> [String: Any] {
        let id = domain as CFString
        // Preferences are cached per process; ask for what is on disk now.
        CFPreferencesAppSynchronize(id)
        var result: [String: Any] = [:]
        for key in keys {
            if let value = CFPreferencesCopyAppValue(key as CFString, id) {
                result[key] = value
            }
        }
        return result
    }
}
#endif

// MARK: - Tiled windows

/// Recognising a window that has been tiled: placed to fill a half, a
/// quarter or the whole of a display by macOS (15 and later), by Origami's
/// own snapping, or by another window manager.
///
/// Heuristic, and purely geometric. macOS does not say whether a window is
/// tiled, so a window is taken to be tiled when its frame matches one of the
/// tile shapes. A window the user happened to size that way by hand is
/// indistinguishable, and is treated the same, which is harmless for the one
/// rule that depends on this (see `TileBreakaway`).
enum WindowTiling {
    /// How far each edge may be from the exact tile and still count. macOS
    /// can leave a margin around tiled windows ("Tiled windows have
    /// margins"); its width is not published, and this allowance is a guess
    /// meant to cover it.
    static let tolerance: CGFloat = 12

    /// The tile `frame` fills in `visibleFrame`, if any. When more than one
    /// shape is within tolerance the closest wins.
    static func tile(of frame: CGRect, in visibleFrame: CGRect, tolerance: CGFloat = tolerance) -> SnapTarget? {
        guard visibleFrame.width > 0, visibleFrame.height > 0, frame.width > 0, frame.height > 0 else {
            return nil
        }
        var best: SnapTarget?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for target in SnapTarget.allCases {
            let shape = target.frame(in: visibleFrame)
            let edges = [abs(frame.minX - shape.minX), abs(frame.maxX - shape.maxX),
                         abs(frame.minY - shape.minY), abs(frame.maxY - shape.maxY)]
            guard let worst = edges.max(), worst <= tolerance else { continue }
            let distance = edges.reduce(0, +)
            if distance < bestDistance {
                bestDistance = distance
                best = target
            }
        }
        return best
    }

    /// The tile `frame` fills on the display it is on. With Stage Manager
    /// showing its strip, a tile may fill either the whole visible area or
    /// the area beside the strip.
    static func tile(of frame: CGRect, screens: ScreenLayout, stage: StageManagerState) -> SnapTarget? {
        guard let screen = screens.screen(forWindow: frame) else { return nil }
        if let found = tile(of: frame, in: screen.visibleFrame) { return found }
        let area = stage.snapArea(in: screen.visibleFrame)
        return area == screen.visibleFrame ? nil : tile(of: frame, in: area)
    }
}

/// Holds a gesture back until it is clearly meant.
///
/// Moving or resizing a tiled window takes it out of its tile, and with
/// system tiling there is no way to put it back exactly short of tiling it
/// again. So a tiled window does not follow the first few points of a
/// gesture: a brush of the trackpad with the modifier keys held leaves the
/// tile as it was, and a deliberate movement breaks it free. What was held
/// back is then applied in one step, so nothing of the gesture is lost.
///
/// This is Origami's own rule. It does not depend on how macOS treats tiled
/// windows, which has not been verified on hardware.
struct TileBreakaway: Equatable {
    /// Travel, in points, before a tiled window lets go.
    static let distance: CGFloat = 12

    private(set) var isHolding: Bool
    private var held = WindowDelta.zero
    private let threshold: CGFloat

    /// - Parameter isTiled: only a tiled window is held; any other window
    ///   follows the gesture from its first point.
    init(isTiled: Bool, threshold: CGFloat = TileBreakaway.distance) {
        isHolding = isTiled && threshold > 0
        self.threshold = threshold
    }

    /// Takes the next delta of the gesture. Returns what to apply now: nil
    /// while the window is still held, then everything held so far, then
    /// each delta as it comes.
    mutating func pass(_ delta: WindowDelta) -> WindowDelta? {
        guard isHolding else { return delta }
        held = WindowDelta(dx: held.dx + delta.dx, dy: held.dy + delta.dy,
                           dw: held.dw + delta.dw, dh: held.dh + delta.dh)
        // The larger of how far the window has been carried and how far any
        // one edge has been pushed.
        let moved = max(abs(held.dx), abs(held.dy))
        let stretched = max(abs(held.dx + held.dw), abs(held.dy + held.dh))
        guard max(moved, stretched) >= threshold else { return nil }
        isHolding = false
        let released = held
        held = .zero
        return released
    }
}
