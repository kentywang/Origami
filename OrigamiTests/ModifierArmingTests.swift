// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class ModifierArmingTests: XCTestCase {
    // MARK: Exact matching as a pure function

    func testExactComboMatches() {
        XCTAssertTrue(ModifierArming.matches([.option, .command], combo: [.option, .command]))
    }

    func testPartialComboDoesNotMatch() {
        XCTAssertFalse(ModifierArming.matches([.command], combo: [.option, .command]))
        XCTAssertFalse(ModifierArming.matches([.option], combo: [.option, .command]))
        XCTAssertFalse(ModifierArming.matches([], combo: [.option, .command]))
    }

    func testExtraModifiersDoNotMatch() {
        XCTAssertFalse(ModifierArming.matches([.shift, .option, .command], combo: [.option, .command]))
        XCTAssertFalse(ModifierArming.matches([.control, .option, .command], combo: [.option, .command]))
    }

    func testFunctionBitIsIgnoredUnlessTheComboUsesIt() {
        // Arrow and function keys set the Fn bit on their own.
        XCTAssertTrue(ModifierArming.matches([.function, .option, .command], combo: [.option, .command]))
        XCTAssertTrue(ModifierArming.matches([.function, .control], combo: [.function, .control]))
        XCTAssertFalse(ModifierArming.matches([.control], combo: [.function, .control]))
    }

    func testUnknownBitsAreMasked() {
        // Caps Lock and other device-dependent bits never reach the combo.
        let noisy = ModifierCombo(rawValue: ModifierCombo.option.rawValue | ModifierCombo.command.rawValue | 1 << 10)
        XCTAssertTrue(ModifierArming.matches(noisy, combo: [.option, .command]))
    }

    func testEmptyComboNeverMatches() {
        XCTAssertFalse(ModifierArming.matches([], combo: []))
    }

    func testEveryPresetMatchesOnlyItself() {
        for combo in ModifierCombo.presets {
            for held in ModifierCombo.presets {
                let expected = ModifierArming.normalized(held, for: combo) == combo
                XCTAssertEqual(ModifierArming.matches(held, combo: combo), expected, "\(held) vs \(combo)")
            }
            XCTAssertTrue(ModifierArming.matches(combo, combo: combo))
        }
    }

    // MARK: State machine

    func testArmsAndDisarmsWithTheKeys() {
        var arming = ModifierArming(combo: [.option, .command])
        XCTAssertFalse(arming.update(held: [.option]))
        XCTAssertFalse(arming.snapshot.isArmed)
        XCTAssertTrue(arming.update(held: [.option, .command]))
        XCTAssertTrue(arming.snapshot.isArmed)
        XCTAssertFalse(arming.update(held: [.option, .command]), "No change, no report")
        XCTAssertTrue(arming.update(held: [.command]))
        XCTAssertFalse(arming.snapshot.isArmed)
    }

    func testAnotherChordDoesNotArm() {
        var arming = ModifierArming(combo: [.option, .command])
        arming.update(held: [.control, .option, .command])
        XCTAssertFalse(arming.snapshot.isArmed)
        arming.update(held: [.shift, .option, .command])
        XCTAssertFalse(arming.snapshot.isArmed, "Shift pressed together with the combo is a different chord")
    }

    func testKeyPressDisarmsUntilTheComboIsReleased() {
        var arming = ModifierArming(combo: [.option, .command])
        arming.update(held: [.option, .command])
        XCTAssertTrue(arming.keyDown(), "⌥⌘H must not leave Origami armed")
        XCTAssertFalse(arming.snapshot.isArmed)

        // Still holding the keys: stays off, however often it is checked.
        arming.update(held: [.option, .command])
        XCTAssertFalse(arming.snapshot.isArmed)

        // Letting go of part of the combo clears the block.
        arming.update(held: [.option])
        arming.update(held: [.option, .command])
        XCTAssertTrue(arming.snapshot.isArmed)
    }

    func testKeyPressWhileNotArmedChangesNothing() {
        var arming = ModifierArming(combo: [.option, .command])
        XCTAssertFalse(arming.keyDown())
        arming.update(held: [.option, .command])
        XCTAssertTrue(arming.snapshot.isArmed)
    }

    func testShiftAfterArmingLocksAspectRatio() {
        var arming = ModifierArming(combo: [.option, .command])
        arming.update(held: [.option, .command])
        XCTAssertTrue(arming.update(held: [.shift, .option, .command]))
        XCTAssertEqual(arming.snapshot, ModifierSnapshot(isArmed: true, shiftHeld: true))
        arming.update(held: [.option, .command])
        XCTAssertEqual(arming.snapshot, ModifierSnapshot(isArmed: true, shiftHeld: false))
    }

    func testCustomComboIsHonoured() {
        var arming = ModifierArming(combo: [.control, .option])
        arming.update(held: [.option, .command])
        XCTAssertFalse(arming.snapshot.isArmed)
        arming.update(held: [.control, .option])
        XCTAssertTrue(arming.snapshot.isArmed)
    }

    func testChangingTheComboReevaluatesWhatIsHeld() {
        var arming = ModifierArming(combo: [.option, .command])
        arming.update(held: [.option, .command])
        XCTAssertTrue(arming.setCombo([.control, .option]))
        XCTAssertFalse(arming.snapshot.isArmed)
        XCTAssertTrue(arming.setCombo([.option, .command]))
        XCTAssertTrue(arming.snapshot.isArmed)
        XCTAssertFalse(arming.setCombo([.option, .command]))
    }

    func testReleasingEverythingAlwaysDisarms() {
        var arming = ModifierArming(combo: [.option, .command])
        arming.update(held: [.option, .command])
        arming.update(held: [.shift, .option, .command])
        arming.update(held: [])
        XCTAssertEqual(arming.snapshot, ModifierSnapshot())
    }
}
