// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// What a three-finger swipe asks of the window under the pointer.
enum WindowSnap: Equatable {
    /// Fill part of the window's display.
    case target(SnapTarget)
    /// Put the window back where it was before it was last snapped.
    case restore
}

extension SwipeDirection {
    /// Left and right fill that half of the display, up fills it, down puts
    /// the window back.
    var snap: WindowSnap {
        switch self {
        case .left: return .target(.leftHalf)
        case .right: return .target(.rightHalf)
        case .up: return .target(.maximize)
        case .down: return .restore
        }
    }
}

/// Remembers where windows were before they were snapped, so a later swipe
/// can put them back.
///
/// A window that is snapped again while it still sits where the last snap
/// left it (left half, then right half) keeps its original frame. A window
/// that has been moved or resized since is no longer "snapped": its entry is
/// dropped and there is nothing to restore.
///
/// Pure value type. `Key` identifies a window; it only needs to be
/// comparable, because the list is short.
struct SnapMemory<Key: Equatable> {
    private struct Entry {
        var key: Key
        /// Where the window was before the first snap.
        var original: CGRect
        /// Where the window actually ended up, which may not be exactly
        /// where it was asked to go.
        var landed: CGRect
    }

    /// Two frames this close on every edge are the same frame.
    static var tolerance: CGFloat { 2 }

    /// How many windows are remembered. The oldest is forgotten first.
    let capacity: Int
    private var entries: [Entry] = []

    init(capacity: Int = 32) {
        self.capacity = max(1, capacity)
    }

    var count: Int { entries.count }

    /// Record a snap: the window was at `previous` and is now at `landed`.
    mutating func remember(_ key: Key, from previous: CGRect, landed: CGRect) {
        var original = previous
        if let index = entries.firstIndex(where: { $0.key == key }) {
            let entry = entries.remove(at: index)
            if SnapMemory.matches(previous, entry.landed) { original = entry.original }
        }
        entries.append(Entry(key: key, original: original, landed: landed))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    /// The frame to put the window back to, given where it is now. Forgets
    /// the window either way; returns `nil` when it was never snapped or has
    /// been moved since.
    mutating func takeOriginal(for key: Key, current: CGRect) -> CGRect? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        return SnapMemory.matches(current, entry.landed) ? entry.original : nil
    }

    static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }
}
