// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// A quick answer to "is there a window here that Origami may touch, and
/// where is it?", from the window server's own list.
///
/// The mouse fallback asks this for a button press, on the thread that
/// delivers mouse events to the whole system, so it must not wait on another
/// app the way an Accessibility hit test does. The answer decides whether
/// the press is taken; the window itself is still found through
/// Accessibility when the gesture begins.
enum WindowProbe {
    /// One window as the window server describes it.
    struct Entry: Equatable {
        /// Global display coordinates, origin top-left: the same space as
        /// Accessibility frames.
        var bounds: CGRect
        /// Zero for ordinary windows. The menu bar, the Dock, overlays and
        /// Origami's own indicator sit on other layers.
        var layer: Int
        var pid: Int32
        var alpha: CGFloat = 1
    }

    /// The frame of the frontmost ordinary window under `point`.
    ///
    /// Only ordinary windows are looked at: system furniture and overlays on
    /// other layers are often transparent and screen-sized, and say nothing
    /// about what is under the pointer. Returns `nil` when the frontmost
    /// ordinary window is one of Origami's own or belongs to an app that
    /// `isExcluded`, and when there is no window at all.
    ///
    /// - Parameter entries: front to back, as the window server lists them.
    static func target(at point: CGPoint,
                       in entries: [Entry],
                       ownPID: Int32,
                       isExcluded: (Int32) -> Bool) -> CGRect? {
        for entry in entries where entry.layer == 0 && entry.alpha > 0 && entry.bounds.contains(point) {
            if entry.pid == ownPID || isExcluded(entry.pid) { return nil }
            return entry.bounds
        }
        return nil
    }
}

#if canImport(AppKit)
extension WindowProbe {
    /// The windows on screen right now, front to back. Safe from any thread.
    static func onScreenEntries() -> [Entry] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { info in
            guard let boundsValue = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsValue as CFDictionary),
                  let pid = info[kCGWindowOwnerPID as String] as? NSNumber else { return nil }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            return Entry(bounds: bounds, layer: layer, pid: pid.int32Value, alpha: CGFloat(alpha))
        }
    }

    /// The frame of the window under `point` (Accessibility coordinates)
    /// that a gesture would act on, or `nil`. Safe from any thread.
    static func target(at point: CGPoint, excluding excludedBundleIDs: Set<String>) -> CGRect? {
        target(at: point,
               in: onScreenEntries(),
               ownPID: ProcessInfo.processInfo.processIdentifier,
               isExcluded: { pid in
                   guard let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else {
                       return false
                   }
                   return AXWindow.systemBundleIDs.contains(bundleID) || excludedBundleIDs.contains(bundleID)
               })
    }
}
#endif
