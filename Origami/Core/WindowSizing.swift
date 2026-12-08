// SPDX-License-Identifier: GPL-3.0-or-later
//
// "Set exact size": giving a window a size typed as numbers. Everything in
// this file is plain arithmetic and text handling, so it can be tested
// without a window.

import CoreGraphics
import Foundation

/// A size the user can pick by name instead of typing it.
struct SizePreset: Equatable, Hashable, Identifiable {
    var width: Int
    var height: Int
    /// Optional: "iPhone", "iPad". Empty for a size known only by its numbers.
    var name: String

    init(width: Int, height: Int, name: String = "") {
        self.width = width
        self.height = height
        self.name = name
    }

    /// Two presets of the same size are the same preset, whatever their names.
    var id: String { "\(width)x\(height)" }

    var size: CGSize { CGSize(width: width, height: height) }

    /// "1280 × 800", or "iPhone (390 × 844)" for a named one.
    var label: String {
        let numbers = ExactSize.label(width: width, height: height)
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? numbers : "\(trimmed) (\(numbers))"
    }

    /// The common aspect ratio of the size, such as "16:10" or "9:16", or
    /// `nil` when it is not close to one. Shown in place of a name.
    var aspectRatio: String? {
        SizePreset.aspectRatio(width: width, height: height)
    }

    /// Ratios worth naming, landscape; portrait ones are these turned round.
    static let commonRatios: [(Int, Int)] = [(16, 10), (16, 9), (4, 3), (3, 2), (5, 4), (21, 9), (32, 9), (1, 1)]

    static func aspectRatio(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        let value = Double(width) / Double(height)
        for (long, short) in commonRatios {
            for (w, h) in [(long, short), (short, long)] {
                let ratio = Double(w) / Double(h)
                // Within half a percent: 1366 x 768 is 16:9, 1512 x 982 is not 3:2.
                if abs(value - ratio) / ratio < 0.005 { return "\(w):\(h)" }
            }
        }
        return nil
    }

    /// The sizes offered until the user changes the list: common laptop and
    /// desktop sizes, and the two device sizes designers ask for most.
    static let defaults: [SizePreset] = [
        SizePreset(width: 1280, height: 800),
        SizePreset(width: 1440, height: 900),
        SizePreset(width: 1512, height: 982),
        SizePreset(width: 1920, height: 1080),
        SizePreset(width: 1024, height: 768),
        SizePreset(width: 390, height: 844, name: "iPhone"),
        SizePreset(width: 768, height: 1024, name: "iPad"),
    ]

    /// The most presets kept, so the menu stays a menu.
    static let limit = 24
    /// The largest dimension accepted for a preset.
    static let largestDimension = 16_384

    private var isUsable: Bool {
        width >= Int(ExactSize.minimum.width) && height >= Int(ExactSize.minimum.height)
            && width <= SizePreset.largestDimension && height <= SizePreset.largestDimension
    }

    /// Drops sizes that could not be applied and repeats of the same size,
    /// keeping the first of each, and keeps at most `limit`.
    static func sanitized(_ presets: [SizePreset]) -> [SizePreset] {
        var seen = Set<String>()
        var result: [SizePreset] = []
        for preset in presets where preset.isUsable && !seen.contains(preset.id) {
            seen.insert(preset.id)
            result.append(preset)
            if result.count == limit { break }
        }
        return result
    }

    // MARK: Storage

    /// What goes into `UserDefaults`: one small dictionary per preset.
    static func encode(_ presets: [SizePreset]) -> [[String: Any]] {
        sanitized(presets).map { ["width": $0.width, "height": $0.height, "name": $0.name] }
    }

    /// Reads the stored list. `nil` when nothing usable was ever stored, so
    /// the caller falls back to `defaults`; an empty list the user made by
    /// removing every preset stays empty.
    ///
    /// Entries are read leniently, so a list written by hand with
    /// `defaults write` or by another version still loads: a dictionary with
    /// `width`/`height` (or `w`/`h`) and an optional `name`, or a string such
    /// as "1280x800". Anything else is skipped.
    static func decode(_ stored: Any?) -> [SizePreset]? {
        guard let list = stored as? [Any] else { return nil }
        var presets: [SizePreset] = []
        for item in list {
            if let entry = item as? [String: Any] {
                guard let width = integer(entry["width"] ?? entry["w"]),
                      let height = integer(entry["height"] ?? entry["h"]) else { continue }
                presets.append(SizePreset(width: width, height: height, name: (entry["name"] as? String) ?? ""))
            } else if let text = item as? String, let size = ExactSize.parse(text) {
                presets.append(SizePreset(width: size.width, height: size.height))
            }
        }
        if presets.isEmpty, !list.isEmpty { return nil }
        return sanitized(presets)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return ExactSize.parseDimension(text) }
        return nil
    }
}

/// Parsing, checking and placing a typed size.
enum ExactSize {
    /// Nothing smaller is applied: below this most windows are unusable and
    /// many apps refuse anyway.
    static let minimum = CGSize(width: 100, height: 60)

    enum Problem: Error, Equatable {
        /// A field is empty or is not a number.
        case notANumber
        /// Below `minimum`.
        case tooSmall
    }

    /// "1280 × 800". The multiplication sign is used in every language.
    static func label(width: Int, height: Int) -> String {
        "\(width) × \(height)"
    }

    /// One field: "1280", " 1280 ", "1280pt", "1280.4". `nil` for anything
    /// that is not a positive number.
    static func parseDimension(_ text: String) -> Int? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for unit in ["pt", "px"] where trimmed.hasSuffix(unit) {
            trimmed = String(trimmed.dropLast(unit.count)).trimmingCharacters(in: .whitespaces)
        }
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let value = Double(trimmed), value.isFinite, value >= 1, value <= 1_000_000 else { return nil }
        return Int(value.rounded())
    }

    /// Both numbers in one piece of text: "1280x800", "1280 × 800",
    /// "1280, 800", "1280*800", "1280 800", "1280 by 800".
    static func parse(_ text: String) -> (width: Int, height: Int)? {
        let separators = CharacterSet(charactersIn: "xX×*,;:").union(.whitespacesAndNewlines)
        let parts = text
            .replacingOccurrences(of: " by ", with: " x ", options: .caseInsensitive)
            .components(separatedBy: separators)
            .filter { !$0.isEmpty }
        guard parts.count == 2,
              let width = parseDimension(parts[0]),
              let height = parseDimension(parts[1]) else { return nil }
        return (width, height)
    }

    /// The two fields of the panel, checked.
    static func validated(width: String, height: String) -> Result<CGSize, Problem> {
        guard let width = parseDimension(width), let height = parseDimension(height) else {
            return .failure(.notANumber)
        }
        guard CGFloat(width) >= minimum.width, CGFloat(height) >= minimum.height else {
            return .failure(.tooSmall)
        }
        return .success(CGSize(width: width, height: height))
    }

    /// `size` made to fit the usable area of the window's screen. Never
    /// below `minimum`, even on an absurdly small screen.
    static func clamped(_ size: CGSize, to visible: CGRect?) -> CGSize {
        var result = CGSize(width: max(size.width, minimum.width), height: max(size.height, minimum.height))
        if let visible, !visible.isEmpty {
            result.width = max(minimum.width, min(result.width, visible.width))
            result.height = max(minimum.height, min(result.height, visible.height))
        }
        return result
    }

    /// Where the window goes for `size`: its top-left corner stays where it
    /// is, unless the new size would then run off the usable area of the
    /// screen, in which case the window is moved back in by just enough.
    ///
    /// All rectangles are in Accessibility coordinates (origin top-left, y
    /// grows downward), so "top-left" is simply the origin.
    static func frame(for size: CGSize, current: CGRect, visible: CGRect?) -> CGRect {
        let fitted = clamped(size, to: visible)
        return CGRect(origin: origin(keeping: current.origin, size: fitted, visible: visible), size: fitted)
    }

    /// The origin for a window of `size` whose corner should stay at `corner`.
    static func origin(keeping corner: CGPoint, size: CGSize, visible: CGRect?) -> CGPoint {
        guard let visible, !visible.isEmpty else { return corner }
        var origin = corner
        origin.x = min(origin.x, visible.maxX - size.width)
        origin.y = min(origin.y, visible.maxY - size.height)
        origin.x = max(origin.x, visible.minX)
        origin.y = max(origin.y, visible.minY)
        return origin
    }

    /// Whether the app gave the window the size that was asked for. Sizes
    /// are compared as whole points, as they are shown.
    static func matches(_ actual: CGSize, _ requested: CGSize) -> Bool {
        Int(actual.width.rounded()) == Int(requested.width.rounded())
            && Int(actual.height.rounded()) == Int(requested.height.rounded())
    }

    // MARK: Proportions

    /// The height that keeps the proportions of `reference` at `width`.
    static func height(forWidth width: Int, keeping reference: CGSize) -> Int? {
        guard reference.width > 0, reference.height > 0 else { return nil }
        return max(1, Int((CGFloat(width) * reference.height / reference.width).rounded()))
    }

    /// The width that keeps the proportions of `reference` at `height`.
    static func width(forHeight height: Int, keeping reference: CGSize) -> Int? {
        guard reference.width > 0, reference.height > 0 else { return nil }
        return max(1, Int((CGFloat(height) * reference.width / reference.height).rounded()))
    }

    // MARK: Target

    /// Which window a size is applied to.
    enum Target: Equatable {
        /// The window Origami last moved, resized or snapped.
        case lastTouched
        /// The front window of the app the user was last in.
        case frontmost
    }

    /// The last window Origami touched, as long as it still exists;
    /// otherwise the frontmost app's front window; otherwise nothing.
    static func target(lastTouchedIsUsable: Bool, frontmostIsUsable: Bool) -> Target? {
        if lastTouchedIsUsable { return .lastTouched }
        if frontmostIsUsable { return .frontmost }
        return nil
    }

    /// Which window the keyboard shortcut opens the panel for.
    enum ShortcutTarget: Equatable {
        /// The window the pointer is over, as for a gesture.
        case underPointer
        /// The front window of the app the user is in.
        case frontmost
    }

    /// The window under the pointer when Origami may act on it (not the
    /// desktop, a full-screen window or an ignored app); otherwise the
    /// frontmost app's front window; otherwise nothing.
    static func shortcutTarget(pointerIsUsable: Bool, frontmostIsUsable: Bool) -> ShortcutTarget? {
        if pointerIsUsable { return .underPointer }
        if frontmostIsUsable { return .frontmost }
        return nil
    }
}
