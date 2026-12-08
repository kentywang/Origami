// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation

/// The modifier keys that arm Origami. Stored as a small bit set so it
/// survives in `UserDefaults` and does not depend on AppKit.
struct ModifierCombo: OptionSet, Codable, Hashable {
    let rawValue: Int

    static let control = ModifierCombo(rawValue: 1 << 0)
    static let option = ModifierCombo(rawValue: 1 << 1)
    static let shift = ModifierCombo(rawValue: 1 << 2)
    static let command = ModifierCombo(rawValue: 1 << 3)
    static let function = ModifierCombo(rawValue: 1 << 4)

    static let `default`: ModifierCombo = [.option, .command]

    /// Combos offered in Settings. A single modifier is deliberately not
    /// offered: it would fire during ordinary typing and clicking.
    static let presets: [ModifierCombo] = [
        [.option, .command],
        [.control, .option],
        [.control, .command],
        [.control, .option, .command],
        [.function, .control],
        [.function, .option],
    ]

    /// The combos to choose from where only a short list fits (the practice
    /// step of onboarding): the presets, led by the current combo when it is
    /// one built key by key in Settings, so the selection is always shown.
    static func choices(including current: ModifierCombo) -> [ModifierCombo] {
        presets.contains(current) || current.isEmpty ? presets : [current] + presets
    }

    /// Glyphs in the order Apple writes them: fn ⌃ ⌥ ⇧ ⌘.
    var symbols: String {
        var out = ""
        if contains(.function) { out += "fn " }
        if contains(.control) { out += "⌃" }
        if contains(.option) { out += "⌥" }
        if contains(.shift) { out += "⇧" }
        if contains(.command) { out += "⌘" }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Spoken name, for VoiceOver and menus.
    var spokenName: String {
        var parts: [String] = []
        if contains(.function) { parts.append(String(localized: "Function")) }
        if contains(.control) { parts.append(String(localized: "Control")) }
        if contains(.option) { parts.append(String(localized: "Option")) }
        if contains(.shift) { parts.append(String(localized: "Shift")) }
        if contains(.command) { parts.append(String(localized: "Command")) }
        return parts.joined(separator: " + ")
    }
}

/// User preferences. One instance lives for the whole app; views observe it
/// and every change is written straight through to `UserDefaults`.
final class AppSettings: ObservableObject {
    enum Key {
        static let modifiers = "modifiers"
        static let moveSensitivity = "moveSensitivity"
        static let resizeSensitivity = "resizeSensitivity"
        static let bringToFront = "bringToFront"
        static let showHUD = "showHUD"
        static let hudStyle = "hudStyle"
        static let hapticFeedback = "hapticFeedback"
        static let snapToEdges = "snapToEdges"
        static let singleAxisResize = "singleAxisResize"
        static let threeFingerSwipes = "threeFingerSwipes"
        static let mouseFallback = "mouseFallback"
        static let excludedBundleIDs = "excludedBundleIDs"
        static let sizePresets = "sizePresets"
        static let sizeShortcut = "sizeShortcut"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let isPaused = "isPaused"
        static let lastSeenVersion = "lastSeenVersion"
    }

    static let sensitivityRange: ClosedRange<Double> = 0.25...3.0

    private let defaults: UserDefaults

    @Published var modifiers: ModifierCombo { didSet { defaults.set(modifiers.rawValue, forKey: Key.modifiers) } }
    /// Multiplier on finger travel when moving a window. 1 is the default feel.
    @Published var moveSensitivity: Double { didSet { defaults.set(moveSensitivity, forKey: Key.moveSensitivity) } }
    /// Multiplier on finger spread when resizing a window.
    @Published var resizeSensitivity: Double { didSet { defaults.set(resizeSensitivity, forKey: Key.resizeSensitivity) } }
    /// Raise the window being moved or resized. Off leaves background windows in the background.
    @Published var bringToFront: Bool { didSet { defaults.set(bringToFront, forKey: Key.bringToFront) } }
    /// Where the gesture indicator appears: in the notch when there is one,
    /// as the floating label only, or nowhere. The older `showHUD` boolean is
    /// written alongside it so a version from before the style existed still
    /// reads the user's choice.
    @Published var hudStyle: HUDStyle {
        didSet {
            defaults.set(hudStyle.rawValue, forKey: Key.hudStyle)
            defaults.set(hudStyle != .off, forKey: Key.showHUD)
        }
    }
    /// Show the small on-screen overlay while a gesture is active. A view
    /// onto `hudStyle`: switching it on from off chooses the automatic style,
    /// and setting it to what it already is changes nothing.
    var showHUD: Bool {
        get { hudStyle != .off }
        set {
            guard newValue != showHUD else { return }
            hudStyle = newValue ? .automatic : .off
        }
    }
    @Published var hapticFeedback: Bool { didSet { defaults.set(hapticFeedback, forKey: Key.hapticFeedback) } }
    /// Dropping a window against a screen edge fills that half or corner.
    @Published var snapToEdges: Bool { didSet { defaults.set(snapToEdges, forKey: Key.snapToEdges) } }
    /// A pinch that runs mainly left-right or up-down changes only the
    /// width or only the height.
    @Published var singleAxisResize: Bool { didSet { defaults.set(singleAxisResize, forKey: Key.singleAxisResize) } }
    /// A three-finger swipe while armed snaps the window under the pointer:
    /// left or right to a half, up to fill the screen, down to put it back.
    @Published var threeFingerSwipes: Bool { didSet { defaults.set(threeFingerSwipes, forKey: Key.threeFingerSwipes) } }
    /// Holding the modifier keys and dragging with a mouse button moves
    /// (left button) or resizes (right button) the window under the pointer.
    @Published var mouseFallback: Bool { didSet { defaults.set(mouseFallback, forKey: Key.mouseFallback) } }
    /// Apps Origami never touches, by bundle identifier.
    @Published var excludedBundleIDs: [String] { didSet { defaults.set(excludedBundleIDs, forKey: Key.excludedBundleIDs) } }
    /// Sizes offered by name in "Set exact size" and in the menu. Stored as
    /// written by `SizePreset.encode`; until the user changes the list it is
    /// `SizePreset.defaults` and nothing is stored.
    @Published var sizePresets: [SizePreset] {
        didSet { defaults.set(SizePreset.encode(sizePresets), forKey: Key.sizePresets) }
    }
    /// The keyboard shortcut that opens "Set exact size", if the user has
    /// recorded one. There is none by default, and then nothing is stored.
    @Published var sizeShortcut: KeyShortcut? {
        didSet {
            if let data = sizeShortcut?.stored() {
                defaults.set(data, forKey: Key.sizeShortcut)
            } else {
                defaults.removeObject(forKey: Key.sizeShortcut)
            }
        }
    }
    @Published var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.hasCompletedOnboarding) } }
    @Published var isPaused: Bool { didSet { defaults.set(isPaused, forKey: Key.isPaused) } }
    /// The version whose "what's new" note the user has already seen.
    @Published var lastSeenVersion: String { didSet { defaults.set(lastSeenVersion, forKey: Key.lastSeenVersion) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.modifiers: ModifierCombo.default.rawValue,
            Key.moveSensitivity: 1.0,
            Key.resizeSensitivity: 1.0,
            Key.bringToFront: true,
            Key.showHUD: true,
            Key.hapticFeedback: true,
            Key.snapToEdges: false,
            Key.singleAxisResize: false,
            Key.threeFingerSwipes: false,
            Key.mouseFallback: false,
        ])
        let storedModifiers = ModifierCombo(rawValue: defaults.integer(forKey: Key.modifiers))
        modifiers = storedModifiers.isEmpty ? .default : storedModifiers
        moveSensitivity = AppSettings.clamp(defaults.double(forKey: Key.moveSensitivity))
        resizeSensitivity = AppSettings.clamp(defaults.double(forKey: Key.resizeSensitivity))
        bringToFront = defaults.bool(forKey: Key.bringToFront)
        hudStyle = AppSettings.storedHUDStyle(in: defaults)
        hapticFeedback = defaults.bool(forKey: Key.hapticFeedback)
        snapToEdges = defaults.bool(forKey: Key.snapToEdges)
        singleAxisResize = defaults.bool(forKey: Key.singleAxisResize)
        threeFingerSwipes = defaults.bool(forKey: Key.threeFingerSwipes)
        mouseFallback = defaults.bool(forKey: Key.mouseFallback)
        excludedBundleIDs = defaults.stringArray(forKey: Key.excludedBundleIDs) ?? []
        sizePresets = SizePreset.decode(defaults.object(forKey: Key.sizePresets)) ?? SizePreset.defaults
        sizeShortcut = KeyShortcut.decode(defaults.object(forKey: Key.sizeShortcut))
        hasCompletedOnboarding = defaults.bool(forKey: Key.hasCompletedOnboarding)
        isPaused = defaults.bool(forKey: Key.isPaused)
        lastSeenVersion = defaults.string(forKey: Key.lastSeenVersion) ?? ""
    }

    func resetGestureTuning() {
        moveSensitivity = 1.0
        resizeSensitivity = 1.0
    }

    /// Settings saved before the style existed hold only the `showHUD`
    /// boolean: off stays off and on becomes automatic. The two keys are
    /// always written together, so when they disagree the boolean was changed
    /// by an older version and is the more recent choice.
    private static func storedHUDStyle(in defaults: UserDefaults) -> HUDStyle {
        let shown = defaults.bool(forKey: Key.showHUD)
        guard let raw = defaults.string(forKey: Key.hudStyle),
              let style = HUDStyle(rawValue: raw),
              (style != .off) == shown else {
            return shown ? .automatic : .off
        }
        return style
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1.0 }
        return min(max(value, sensitivityRange.lowerBound), sensitivityRange.upperBound)
    }
}
