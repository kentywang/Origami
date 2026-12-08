// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the modifier keys currently mean for Origami.
struct ModifierSnapshot: Equatable {
    /// The configured combo, and nothing else, is held.
    var isArmed = false
    /// Shift was added after arming: keep the window's proportions.
    var shiftHeld = false
}

/// Decides whether the held modifier keys arm Origami.
///
/// Pure state machine, no AppKit: feed it the held modifiers and key presses,
/// read `snapshot`. The rules are:
///
///  * The held modifiers must equal the configured combo exactly. ⌥⌘ arms,
///    ⌃⌥⌘ and ⇧⌥⌘ pressed together do not.
///  * Caps Lock never counts. Fn only counts when the combo itself uses Fn,
///    because arrow and function keys set that bit on their own.
///  * Pressing any ordinary key while armed (⌥⌘H, ⌥⌘Esc…) disarms, and
///    Origami stays disarmed until the combo is let go.
///  * Shift added while already armed keeps Origami armed and turns on
///    aspect-ratio lock, unless Shift is part of the combo.
struct ModifierArming {
    private(set) var combo: ModifierCombo
    private(set) var snapshot = ModifierSnapshot()
    private var blockedUntilRelease = false
    private var lastHeld: ModifierCombo = []

    init(combo: ModifierCombo = .default) {
        self.combo = combo
    }

    /// The modifiers that take part in matching for `combo`.
    static func normalized(_ held: ModifierCombo, for combo: ModifierCombo) -> ModifierCombo {
        var result = held.intersection([.control, .option, .shift, .command, .function])
        if !combo.contains(.function) { result.remove(.function) }
        return result
    }

    /// Exact match, as a plain function: would `held` arm `combo` from rest?
    static func matches(_ held: ModifierCombo, combo: ModifierCombo) -> Bool {
        !combo.isEmpty && normalized(held, for: combo) == combo
    }

    /// Returns `true` when `snapshot` changed.
    @discardableResult
    mutating func setCombo(_ newCombo: ModifierCombo) -> Bool {
        guard newCombo != combo else { return false }
        combo = newCombo
        blockedUntilRelease = false
        let before = snapshot
        // Never carry an armed state over to a different combo.
        snapshot = ModifierSnapshot()
        update(held: lastHeld)
        return snapshot != before
    }

    /// Call with the modifiers currently held. Returns `true` when
    /// `snapshot` changed.
    @discardableResult
    mutating func update(held raw: ModifierCombo) -> Bool {
        let before = snapshot
        lastHeld = raw
        let held = ModifierArming.normalized(raw, for: combo)

        if !held.isSuperset(of: combo) { blockedUntilRelease = false }

        if combo.isEmpty || blockedUntilRelease {
            snapshot = ModifierSnapshot()
        } else if held == combo {
            snapshot = ModifierSnapshot(isArmed: true, shiftHeld: false)
        } else if before.isArmed, !combo.contains(.shift), held == combo.union(.shift) {
            snapshot = ModifierSnapshot(isArmed: true, shiftHeld: true)
        } else {
            snapshot = ModifierSnapshot()
        }
        return snapshot != before
    }

    /// Call for every non-modifier key press. Returns `true` when `snapshot`
    /// changed.
    @discardableResult
    mutating func keyDown() -> Bool {
        guard snapshot.isArmed else { return false }
        blockedUntilRelease = true
        snapshot = ModifierSnapshot()
        return true
    }
}
