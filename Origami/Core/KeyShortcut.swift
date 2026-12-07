// SPDX-License-Identifier: GPL-3.0-or-later
//
// A keyboard shortcut the user records: one key and the modifiers held with
// it. What is valid, what macOS already uses and how a shortcut is written
// are decided here, without AppKit or Carbon, so they can be tested.

import Foundation

/// Virtual key codes (`kVK_…`): positions on the keyboard, not characters.
enum KeyCode {
    static let s = 1
    static let h = 4
    static let q = 12
    static let w = 13
    static let m = 46
    static let returnKey = 36
    static let tab = 48
    static let space = 49
    static let grave = 50
    static let delete = 51
    static let escape = 53
    static let keypadEnter = 76
    static let home = 115
    static let pageUp = 116
    static let forwardDelete = 117
    static let end = 119
    static let pageDown = 121
    static let leftArrow = 123
    static let rightArrow = 124
    static let downArrow = 125
    static let upArrow = 126

    /// F1 to F20, in order.
    static let functionKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
                               103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    /// The modifier keys themselves, which are never the key of a shortcut.
    static let modifierKeys: Set<Int> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    /// The characters of a US keyboard, for when the current layout cannot
    /// be read.
    static let usCharacters: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        50: "`", 65: ".", 67: "*", 69: "+", 75: "/", 78: "-", 81: "=", 82: "0", 83: "1",
        84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
    ]
}

/// A key and the modifiers held with it.
struct KeyShortcut: Codable, Hashable {
    let keyCode: Int
    let modifiers: ModifierCombo

    /// The modifiers a shortcut can have. Fn is not one: macOS does not
    /// deliver it with a global shortcut.
    static let allowedModifiers: ModifierCombo = [.control, .option, .shift, .command]
    /// At least one of these is required. A bare key, or a key with only
    /// Shift, is something people type.
    static let requiredModifiers: ModifierCombo = [.control, .option, .command]

    /// Offered in Settings with one click. Nothing is set until the user
    /// chooses to.
    static let suggested = KeyShortcut(keyCode: KeyCode.s, modifiers: [.control, .option, .command])

    init(keyCode: Int, modifiers: ModifierCombo) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(KeyShortcut.allowedModifiers)
    }

    enum Problem: Equatable {
        /// No Control, Option or Command.
        case needsModifier
        /// Not a key a shortcut can use.
        case notAKey
    }

    static func problem(keyCode: Int, modifiers: ModifierCombo) -> Problem? {
        guard (0...127).contains(keyCode), !KeyCode.modifierKeys.contains(keyCode) else { return .notAKey }
        guard !modifiers.intersection(requiredModifiers).isEmpty else { return .needsModifier }
        return nil
    }

    var isValid: Bool {
        KeyShortcut.problem(keyCode: keyCode, modifiers: modifiers) == nil
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(keyCode: try container.decode(Int.self, forKey: .keyCode),
                  modifiers: ModifierCombo(rawValue: try container.decode(Int.self, forKey: .modifiers)))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(modifiers.rawValue, forKey: .modifiers)
    }

    /// What is written to `UserDefaults`.
    func stored() -> Data? {
        try? JSONEncoder().encode(self)
    }

    /// Reads what `stored` wrote. Anything else (nothing, another type,
    /// fields a later version changed, a shortcut that is no longer valid)
    /// is no shortcut, never an error.
    static func decode(_ stored: Any?) -> KeyShortcut? {
        guard let data = stored as? Data,
              let shortcut = try? JSONDecoder().decode(KeyShortcut.self, from: data),
              shortcut.isValid else { return nil }
        return shortcut
    }

    // MARK: Writing it out

    /// Gives the character a key produces in the current keyboard layout.
    typealias KeyTranslator = (Int) -> String?

    /// The glyphs Apple uses for keys that have no character.
    private static let glyphs: [Int: String] = [
        KeyCode.returnKey: "↩", KeyCode.tab: "⇥", KeyCode.delete: "⌫", KeyCode.forwardDelete: "⌦",
        KeyCode.escape: "⎋", KeyCode.keypadEnter: "⌅", KeyCode.leftArrow: "←", KeyCode.rightArrow: "→",
        KeyCode.upArrow: "↑", KeyCode.downArrow: "↓", KeyCode.home: "↖", KeyCode.end: "↘",
        KeyCode.pageUp: "⇞", KeyCode.pageDown: "⇟",
    ]

    /// How the key is written: "S", "←", "F5", "Space".
    static func keyName(for keyCode: Int, translator: KeyTranslator) -> String {
        if keyCode == KeyCode.space { return String(localized: "Space") }
        if let glyph = glyphs[keyCode] { return glyph }
        if let index = KeyCode.functionKeys.firstIndex(of: keyCode) { return "F\(index + 1)" }
        if let character = printable(translator(keyCode)) { return character.uppercased() }
        return KeyCode.usCharacters[keyCode] ?? "#\(keyCode)"
    }

    private static func printable(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return text
    }

    /// "⌃⌥⌘S": the modifiers in Apple's order, then the key.
    func displayString(translator: KeyTranslator) -> String {
        let key = KeyShortcut.keyName(for: keyCode, translator: translator)
        // A word, unlike a glyph, is set off from the modifiers.
        return modifiers.symbols + (keyCode == KeyCode.space ? " " : "") + key
    }

    /// "Control + Option + Command + S", for VoiceOver.
    func spokenName(translator: KeyTranslator) -> String {
        let key: String
        switch keyCode {
        case KeyCode.returnKey, KeyCode.keypadEnter: key = String(localized: "Return")
        case KeyCode.tab: key = String(localized: "Tab")
        case KeyCode.delete: key = String(localized: "Delete")
        case KeyCode.forwardDelete: key = String(localized: "Forward Delete")
        case KeyCode.escape: key = String(localized: "Escape")
        case KeyCode.leftArrow: key = String(localized: "Left Arrow")
        case KeyCode.rightArrow: key = String(localized: "Right Arrow")
        case KeyCode.upArrow: key = String(localized: "Up Arrow")
        case KeyCode.downArrow: key = String(localized: "Down Arrow")
        case KeyCode.home: key = String(localized: "Home")
        case KeyCode.end: key = String(localized: "End")
        case KeyCode.pageUp: key = String(localized: "Page Up")
        case KeyCode.pageDown: key = String(localized: "Page Down")
        default: key = KeyShortcut.keyName(for: keyCode, translator: translator)
        }
        return modifiers.isEmpty ? key : modifiers.spokenName + " + " + key
    }

    /// The character a menu item needs to show this shortcut beside its
    /// title, or `nil` for a key a menu cannot show.
    func menuKeyEquivalent(translator: KeyTranslator) -> String? {
        func scalar(_ value: Int) -> String? {
            Unicode.Scalar(value).map { String(Character($0)) }
        }
        switch keyCode {
        case KeyCode.returnKey: return "\r"
        case KeyCode.keypadEnter: return scalar(0x03)
        case KeyCode.tab: return "\t"
        case KeyCode.space: return " "
        case KeyCode.delete: return scalar(0x08)
        case KeyCode.forwardDelete: return scalar(0x7F)
        case KeyCode.escape: return scalar(0x1B)
        case KeyCode.upArrow: return scalar(0xF700)
        case KeyCode.downArrow: return scalar(0xF701)
        case KeyCode.leftArrow: return scalar(0xF702)
        case KeyCode.rightArrow: return scalar(0xF703)
        case KeyCode.home: return scalar(0xF729)
        case KeyCode.end: return scalar(0xF72B)
        case KeyCode.pageUp: return scalar(0xF72C)
        case KeyCode.pageDown: return scalar(0xF72D)
        default: break
        }
        if let index = KeyCode.functionKeys.firstIndex(of: keyCode) { return scalar(0xF704 + index) }
        guard let character = KeyShortcut.printable(translator(keyCode)) ?? KeyCode.usCharacters[keyCode],
              character.count == 1 else { return nil }
        return character.lowercased()
    }

    // MARK: Shortcuts that are taken

    /// Shortcuts macOS, or nearly every app, already uses. Recording one is
    /// allowed, with a warning: as a global shortcut it would stop doing
    /// what people expect of it everywhere.
    static let commonlyReserved: Set<KeyShortcut> = {
        var set: Set<KeyShortcut> = []
        func add(_ keyCode: Int, _ modifiers: ModifierCombo...) {
            for combo in modifiers { set.insert(KeyShortcut(keyCode: keyCode, modifiers: combo)) }
        }
        add(KeyCode.q, [.command], [.shift, .command], [.control, .command], [.option, .shift, .command])
        add(KeyCode.w, [.command], [.shift, .command], [.option, .command])
        add(KeyCode.h, [.command], [.option, .command])
        add(KeyCode.m, [.command], [.option, .command])
        add(KeyCode.tab, [.command], [.shift, .command], [.control], [.control, .shift])
        add(KeyCode.grave, [.command], [.shift, .command])
        add(KeyCode.space, [.command], [.option, .command], [.control], [.control, .command], [.control, .option])
        add(KeyCode.escape, [.option, .command])
        for arrow in [KeyCode.leftArrow, KeyCode.rightArrow, KeyCode.upArrow, KeyCode.downArrow] {
            add(arrow, [.control])
        }
        add(KeyCode.leftArrow, [.command])
        add(KeyCode.rightArrow, [.command])
        add(KeyCode.upArrow, [.command])
        add(KeyCode.downArrow, [.command])
        // Screenshots: ⇧⌘3, ⇧⌘4, ⇧⌘5.
        add(20, [.shift, .command])
        add(21, [.shift, .command])
        add(23, [.shift, .command])
        // Full screen, the Dock, and what every app does with ⌘ and a letter.
        add(3, [.command], [.control, .command])
        add(2, [.option, .command])
        for letter in [0, KeyCode.s, 6, 7, 8, 9, 15, 17, 31, 35, 43, 45] {
            add(letter, [.command])
        }
        add(6, [.shift, .command])
        return set
    }()

    var isCommonlyReserved: Bool {
        KeyShortcut.commonlyReserved.contains(self)
    }
}

/// What the recorder in Settings does with what is pressed while it is
/// recording.
enum ShortcutRecording {
    enum Refusal: Equatable {
        /// A key with no Control, Option or Command.
        case needsModifier
        /// The keys that start Origami's gestures, with no key added.
        case activationKeysAlone
    }

    enum Outcome: Equatable {
        /// Keep recording.
        case pending
        /// Stop, and keep the shortcut there was.
        case cancelled
        /// Stop, and remove the shortcut.
        case cleared
        case recorded(KeyShortcut)
        /// Keep recording, and say why that was not taken.
        case refused(Refusal)
    }

    /// A key went down with `modifiers` held.
    static func keyPressed(_ keyCode: Int, modifiers: ModifierCombo) -> Outcome {
        let held = modifiers.intersection(KeyShortcut.allowedModifiers)
        if held.intersection(KeyShortcut.requiredModifiers).isEmpty {
            switch keyCode {
            case KeyCode.escape:
                return .cancelled
            // Tab leaves the control, as it does everywhere else.
            case KeyCode.tab:
                return .cancelled
            case KeyCode.delete, KeyCode.forwardDelete:
                return held.isEmpty ? .cleared : .refused(.needsModifier)
            default:
                break
            }
        }
        switch KeyShortcut.problem(keyCode: keyCode, modifiers: held) {
        case .none:
            return .recorded(KeyShortcut(keyCode: keyCode, modifiers: held))
        case .some(.needsModifier):
            return .refused(.needsModifier)
        case .some(.notAKey):
            return .pending
        }
    }

    /// The modifiers held changed and no key is down. The combination that
    /// starts the gestures is not a shortcut by itself: it needs a key.
    static func modifiersChanged(_ modifiers: ModifierCombo, activation: ModifierCombo) -> Outcome {
        !modifiers.isEmpty && modifiers == activation ? .refused(.activationKeysAlone) : .pending
    }
}

/// What pressing the shortcut does.
enum SizeShortcut {
    enum Response: Equatable {
        /// The panel is open: pressing again puts it away.
        case closePanel
        /// Open the panel for the window `ExactSize.shortcutTarget` chooses.
        case openPanel
        /// Open the panel only to say why nothing can be resized.
        case explain(Obstacle)
    }

    enum Obstacle: Equatable {
        case needsAccess
        case paused
    }

    static func response(panelIsOpen: Bool, isTrusted: Bool, isPaused: Bool) -> Response {
        if panelIsOpen { return .closePanel }
        if !isTrusted { return .explain(.needsAccess) }
        if isPaused { return .explain(.paused) }
        return .openPanel
    }
}
