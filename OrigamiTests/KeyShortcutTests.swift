// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class KeyShortcutStorageTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "KeyShortcutTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testAShortcutSurvivesEncodingAndDecoding() throws {
        let shortcut = KeyShortcut(keyCode: KeyCode.s, modifiers: [.control, .option, .command])
        let data = try XCTUnwrap(shortcut.stored())
        XCTAssertEqual(KeyShortcut.decode(data), shortcut)
        XCTAssertEqual(try JSONDecoder().decode(KeyShortcut.self, from: JSONEncoder().encode(shortcut)), shortcut)
    }

    func testTheStoredFormIsTwoPlainNumbers() throws {
        let data = try XCTUnwrap(KeyShortcut(keyCode: 1, modifiers: [.control, .command]).stored())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Int])
        XCTAssertEqual(object, ["keyCode": 1, "modifiers": 9])
    }

    func testAnythingElseInStorageIsNoShortcut() {
        XCTAssertNil(KeyShortcut.decode(nil))
        XCTAssertNil(KeyShortcut.decode("⌘S"))
        XCTAssertNil(KeyShortcut.decode(42))
        XCTAssertNil(KeyShortcut.decode(Data("not json".utf8)))
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":"S","modifiers":8}"#.utf8)))
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":1}"#.utf8)))
        // Stored, but not something that may be a shortcut.
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":1,"modifiers":0}"#.utf8)), "a bare key")
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":1,"modifiers":4}"#.utf8)), "Shift only")
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":900,"modifiers":8}"#.utf8)), "no such key")
        XCTAssertNil(KeyShortcut.decode(Data(#"{"keyCode":55,"modifiers":8}"#.utf8)), "a modifier key")
    }

    func testFieldsALaterVersionAddsAreIgnored() {
        let data = Data(#"{"keyCode":1,"modifiers":8,"action":"exactSize","version":2}"#.utf8)
        XCTAssertEqual(KeyShortcut.decode(data), KeyShortcut(keyCode: 1, modifiers: [.command]))
    }

    func testFunctionIsNeverPartOfAShortcut() {
        let shortcut = KeyShortcut(keyCode: KeyCode.leftArrow, modifiers: [.function, .control])
        XCTAssertEqual(shortcut.modifiers, [.control])
        XCTAssertEqual(KeyShortcut.decode(Data(#"{"keyCode":123,"modifiers":17}"#.utf8)), shortcut)
    }

    func testThereIsNoShortcutUntilTheUserSetsOne() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.sizeShortcut)
        XCTAssertNil(defaults.object(forKey: AppSettings.Key.sizeShortcut), "Nothing is written for existing users")
    }

    func testSettingsKeepTheShortcutAndForgetItWhenCleared() {
        let shortcut = KeyShortcut(keyCode: 17, modifiers: [.option, .shift, .command])
        AppSettings(defaults: defaults).sizeShortcut = shortcut
        XCTAssertEqual(AppSettings(defaults: defaults).sizeShortcut, shortcut)

        AppSettings(defaults: defaults).sizeShortcut = nil
        XCTAssertNil(defaults.object(forKey: AppSettings.Key.sizeShortcut))
        XCTAssertNil(AppSettings(defaults: defaults).sizeShortcut)
    }

    func testSettingsSurviveSomethingElseStoredUnderTheKey() {
        defaults.set("⌃⌥⌘S", forKey: AppSettings.Key.sizeShortcut)
        XCTAssertNil(AppSettings(defaults: defaults).sizeShortcut)
    }
}

final class KeyShortcutRulesTests: XCTestCase {
    func testAShortcutNeedsControlOptionOrCommand() {
        XCTAssertEqual(KeyShortcut.problem(keyCode: KeyCode.s, modifiers: []), .needsModifier)
        XCTAssertEqual(KeyShortcut.problem(keyCode: KeyCode.s, modifiers: [.shift]), .needsModifier)
        XCTAssertEqual(KeyShortcut.problem(keyCode: KeyCode.s, modifiers: [.function]), .needsModifier)
        for combo: ModifierCombo in [[.control], [.option], [.command], [.shift, .command], [.control, .option, .command]] {
            XCTAssertNil(KeyShortcut.problem(keyCode: KeyCode.s, modifiers: combo), combo.symbols)
        }
    }

    func testModifierKeysAndUnknownCodesAreNotKeys() {
        XCTAssertEqual(KeyShortcut.problem(keyCode: 55, modifiers: [.command]), .notAKey)
        XCTAssertEqual(KeyShortcut.problem(keyCode: 58, modifiers: [.option]), .notAKey)
        XCTAssertEqual(KeyShortcut.problem(keyCode: -1, modifiers: [.command]), .notAKey)
        XCTAssertEqual(KeyShortcut.problem(keyCode: 128, modifiers: [.command]), .notAKey)
    }

    func testTheSuggestionIsValidAndFree() {
        XCTAssertTrue(KeyShortcut.suggested.isValid)
        XCTAssertFalse(KeyShortcut.suggested.isCommonlyReserved)
        XCTAssertEqual(KeyShortcut.suggested.displayString(translator: { _ in nil }), "⌃⌥⌘S")
    }

    // MARK: Recording

    func testRecordingTakesAKeyWithModifiers() {
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.s, modifiers: [.control, .option, .command]),
                       .recorded(KeyShortcut.suggested))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.q, modifiers: [.command]),
                       .recorded(KeyShortcut(keyCode: KeyCode.q, modifiers: [.command])))
        // Arrow keys arrive with Fn set; it is dropped.
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.leftArrow, modifiers: [.function, .control]),
                       .recorded(KeyShortcut(keyCode: KeyCode.leftArrow, modifiers: [.control])))
    }

    func testRecordingRefusesBareAndShiftOnlyKeys() {
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.s, modifiers: []), .refused(.needsModifier))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.s, modifiers: [.shift]), .refused(.needsModifier))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.space, modifiers: []), .refused(.needsModifier))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.returnKey, modifiers: []), .refused(.needsModifier))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.delete, modifiers: [.shift]), .refused(.needsModifier))
    }

    func testEscapeCancelsAndDeleteClears() {
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.escape, modifiers: []), .cancelled)
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.tab, modifiers: []), .cancelled)
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.tab, modifiers: [.shift]), .cancelled)
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.delete, modifiers: []), .cleared)
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.forwardDelete, modifiers: [.function]), .cleared)
        // With a modifier they are keys like any other.
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.escape, modifiers: [.option, .command]),
                       .recorded(KeyShortcut(keyCode: KeyCode.escape, modifiers: [.option, .command])))
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.delete, modifiers: [.command]),
                       .recorded(KeyShortcut(keyCode: KeyCode.delete, modifiers: [.command])))
    }

    func testTheActivationKeysAloneAreNotAShortcut() {
        let activation: ModifierCombo = [.option, .command]
        XCTAssertEqual(ShortcutRecording.modifiersChanged([.option, .command], activation: activation),
                       .refused(.activationKeysAlone))
        XCTAssertEqual(ShortcutRecording.modifiersChanged([.option], activation: activation), .pending)
        XCTAssertEqual(ShortcutRecording.modifiersChanged([.control, .option, .command], activation: activation), .pending)
        XCTAssertEqual(ShortcutRecording.modifiersChanged([], activation: activation), .pending)
        XCTAssertEqual(ShortcutRecording.modifiersChanged([], activation: []), .pending)
        // With a key added, the same modifiers are fine.
        XCTAssertEqual(ShortcutRecording.keyPressed(KeyCode.s, modifiers: activation),
                       .recorded(KeyShortcut(keyCode: KeyCode.s, modifiers: activation)))
    }

    // MARK: Reserved

    func testShortcutsMacOSUsesAreKnown() {
        let reserved: [(Int, ModifierCombo)] = [
            (KeyCode.q, [.command]), (KeyCode.w, [.command]), (KeyCode.tab, [.command]),
            (KeyCode.space, [.command]), (KeyCode.h, [.command]), (KeyCode.m, [.command]),
            (KeyCode.grave, [.command]), (KeyCode.leftArrow, [.control]), (KeyCode.rightArrow, [.control]),
            (KeyCode.upArrow, [.control]), (KeyCode.downArrow, [.control]), (KeyCode.escape, [.option, .command]),
            (KeyCode.q, [.control, .command]), (KeyCode.space, [.control]), (21, [.shift, .command]),
            (8, [.command]), (9, [.command]),
        ]
        for (keyCode, modifiers) in reserved {
            let shortcut = KeyShortcut(keyCode: keyCode, modifiers: modifiers)
            XCTAssertTrue(shortcut.isCommonlyReserved, shortcut.displayString(translator: { _ in nil }))
        }
    }

    func testOrdinaryCombinationsAreNotReserved() {
        let free: [(Int, ModifierCombo)] = [
            (KeyCode.s, [.control, .option, .command]), (KeyCode.s, [.control, .option]),
            (KeyCode.q, [.control, .option]), (KeyCode.leftArrow, [.control, .option, .command]),
            (KeyCode.functionKeys[5], [.control]), (KeyCode.space, [.control, .option, .command]),
        ]
        for (keyCode, modifiers) in free {
            let shortcut = KeyShortcut(keyCode: keyCode, modifiers: modifiers)
            XCTAssertFalse(shortcut.isCommonlyReserved, shortcut.displayString(translator: { _ in nil }))
        }
    }

    func testEveryReservedShortcutIsAValidOne() {
        XCTAssertGreaterThan(KeyShortcut.commonlyReserved.count, 30)
        for shortcut in KeyShortcut.commonlyReserved {
            XCTAssertTrue(shortcut.isValid, shortcut.displayString(translator: { _ in nil }))
        }
    }
}

final class KeyShortcutDisplayTests: XCTestCase {
    /// A German keyboard, as far as these tests go: Y and Z change places
    /// and the key right of L is ö.
    private let german: KeyShortcut.KeyTranslator = { keyCode in
        switch keyCode {
        case 6: return "y"
        case 16: return "z"
        case 41: return "ö"
        case 1: return "s"
        default: return nil
        }
    }
    private let none: KeyShortcut.KeyTranslator = { _ in nil }

    private func display(_ keyCode: Int, _ modifiers: ModifierCombo, _ translator: KeyShortcut.KeyTranslator? = nil) -> String {
        KeyShortcut(keyCode: keyCode, modifiers: modifiers).displayString(translator: translator ?? none)
    }

    func testModifiersComeFirstInApplesOrder() {
        XCTAssertEqual(display(KeyCode.s, [.command, .shift, .option, .control]), "⌃⌥⇧⌘S")
        XCTAssertEqual(display(KeyCode.s, [.command]), "⌘S")
        XCTAssertEqual(display(KeyCode.s, [.option, .control]), "⌃⌥S")
    }

    func testTheKeyIsNamedByTheCurrentLayout() {
        XCTAssertEqual(display(6, [.command], german), "⌘Y")
        XCTAssertEqual(display(16, [.command], german), "⌘Z")
        XCTAssertEqual(display(41, [.control, .option], german), "⌃⌥Ö")
    }

    func testWithoutALayoutTheUSKeyboardIsUsed() {
        XCTAssertEqual(display(6, [.command]), "⌘Z")
        XCTAssertEqual(display(41, [.command]), "⌘;")
        XCTAssertEqual(display(18, [.control]), "⌃1")
        XCTAssertEqual(display(KeyCode.grave, [.command]), "⌘`")
        // A layout that answers with nothing usable is treated the same.
        XCTAssertEqual(display(6, [.command], { _ in "" }), "⌘Z")
        XCTAssertEqual(display(6, [.command], { _ in "\u{10}" }), "⌘Z")
        XCTAssertEqual(display(110, [.command]), "⌘#110")
    }

    func testKeysWithoutACharacterHaveTheirGlyphs() {
        XCTAssertEqual(display(KeyCode.leftArrow, [.control]), "⌃←")
        XCTAssertEqual(display(KeyCode.rightArrow, [.control]), "⌃→")
        XCTAssertEqual(display(KeyCode.upArrow, [.option, .command]), "⌥⌘↑")
        XCTAssertEqual(display(KeyCode.downArrow, [.option, .command]), "⌥⌘↓")
        XCTAssertEqual(display(KeyCode.returnKey, [.command]), "⌘↩")
        XCTAssertEqual(display(KeyCode.tab, [.command]), "⌘⇥")
        XCTAssertEqual(display(KeyCode.delete, [.command]), "⌘⌫")
        XCTAssertEqual(display(KeyCode.forwardDelete, [.command]), "⌘⌦")
        XCTAssertEqual(display(KeyCode.escape, [.option, .command]), "⌥⌘⎋")
        // The layout is not asked about these.
        XCTAssertEqual(display(KeyCode.returnKey, [.command], { _ in "\r" }), "⌘↩")
    }

    func testSpaceIsAWordSetOffFromTheModifiers() {
        XCTAssertEqual(display(KeyCode.space, [.control, .option], { _ in " " }),
                       "⌃⌥ " + String(localized: "Space"))
    }

    func testFunctionKeysAreNumbered() {
        XCTAssertEqual(display(122, [.control]), "⌃F1")
        XCTAssertEqual(display(96, [.control]), "⌃F5")
        XCTAssertEqual(display(111, [.shift, .command]), "⇧⌘F12")
        XCTAssertEqual(display(90, [.command]), "⌘F20")
        XCTAssertEqual(KeyCode.functionKeys.count, 20)
        XCTAssertEqual(Set(KeyCode.functionKeys).count, 20)
    }

    func testTheSpokenNameSpellsEverythingOut() {
        let shortcut = KeyShortcut(keyCode: KeyCode.s, modifiers: [.control, .option, .command])
        XCTAssertEqual(shortcut.spokenName(translator: german),
                       [String(localized: "Control"), String(localized: "Option"), String(localized: "Command"), "S"]
                        .joined(separator: " + "))
        let arrow = KeyShortcut(keyCode: KeyCode.leftArrow, modifiers: [.control])
        XCTAssertEqual(arrow.spokenName(translator: none),
                       String(localized: "Control") + " + " + String(localized: "Left Arrow"))
    }

    func testTheMenuShowsTheSameKey() {
        func key(_ keyCode: Int, _ translator: KeyShortcut.KeyTranslator? = nil) -> String? {
            KeyShortcut(keyCode: keyCode, modifiers: [.command]).menuKeyEquivalent(translator: translator ?? none)
        }
        XCTAssertEqual(key(KeyCode.s), "s")
        XCTAssertEqual(key(6, german), "y")
        XCTAssertEqual(key(KeyCode.space), " ")
        XCTAssertEqual(key(KeyCode.returnKey), "\r")
        XCTAssertEqual(key(KeyCode.leftArrow), "\u{F702}")
        XCTAssertEqual(key(KeyCode.upArrow), "\u{F700}")
        XCTAssertEqual(key(122), "\u{F704}")
        XCTAssertEqual(key(111), "\u{F70F}")
        XCTAssertNil(key(110), "a key with no character has no place in a menu")
    }
}

final class SizeShortcutTriggerTests: XCTestCase {
    func testPressingAgainClosesThePanelWhateverElseIsTrue() {
        for trusted in [true, false] {
            for paused in [true, false] {
                XCTAssertEqual(SizeShortcut.response(panelIsOpen: true, isTrusted: trusted, isPaused: paused),
                               .closePanel)
            }
        }
    }

    func testWithoutAccessThePanelSaysSo() {
        XCTAssertEqual(SizeShortcut.response(panelIsOpen: false, isTrusted: false, isPaused: false),
                       .explain(.needsAccess))
        // Access is the first thing to put right.
        XCTAssertEqual(SizeShortcut.response(panelIsOpen: false, isTrusted: false, isPaused: true),
                       .explain(.needsAccess))
    }

    func testWhilePausedThePanelSaysSo() {
        XCTAssertEqual(SizeShortcut.response(panelIsOpen: false, isTrusted: true, isPaused: true),
                       .explain(.paused))
    }

    func testOtherwiseThePanelOpens() {
        XCTAssertEqual(SizeShortcut.response(panelIsOpen: false, isTrusted: true, isPaused: false), .openPanel)
    }

    func testTheWindowUnderThePointerComesFirst() {
        XCTAssertEqual(ExactSize.shortcutTarget(pointerIsUsable: true, frontmostIsUsable: true), .underPointer)
        XCTAssertEqual(ExactSize.shortcutTarget(pointerIsUsable: true, frontmostIsUsable: false), .underPointer)
    }

    /// The pointer is over the desktop, an ignored app or a full-screen
    /// window: none of those is "usable".
    func testOtherwiseTheFrontWindowOfTheAppInFront() {
        XCTAssertEqual(ExactSize.shortcutTarget(pointerIsUsable: false, frontmostIsUsable: true), .frontmost)
    }

    func testWithNeitherThereIsNoTarget() {
        XCTAssertNil(ExactSize.shortcutTarget(pointerIsUsable: false, frontmostIsUsable: false))
    }

    // MARK: The panel

    private func makeModel(applied: @escaping (CGSize) -> Void = { _ in }) -> ExactSizeModel {
        let name = "SizeShortcutTriggerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return ExactSizeModel(settings: AppSettings(defaults: defaults)) { size, completion in
            applied(size)
            completion(CGRect(origin: .zero, size: size))
        }
    }

    func testThePanelOpensWithTheTargetsSize() {
        let model = makeModel()
        model.load(ExactSizeTarget(frame: CGRect(x: 40, y: 60, width: 1024.4, height: 767.6), visibleFrame: nil))
        XCTAssertEqual(model.widthText, "1024")
        XCTAssertEqual(model.heightText, "768")
        XCTAssertTrue(model.hasTarget)
        XCTAssertNil(model.message)
    }

    func testAnObstacleIsExplainedAndNothingIsApplied() {
        var applied: [CGSize] = []
        let model = makeModel { applied.append($0) }
        for obstacle in [SizeShortcut.Obstacle.paused, .needsAccess] {
            model.load(nil)
            model.explain(obstacle)
            XCTAssertEqual(model.message, .obstacle(obstacle))
            XCTAssertFalse(model.hasTarget)
            XCTAssertTrue(model.messageIsCalm)
            XCTAssertFalse(model.messageText?.isEmpty ?? true)
            model.widthText = "800"
            model.heightText = "600"
            model.submit()
        }
        XCTAssertTrue(applied.isEmpty)
    }

    func testTheSizeHintNamesTheShortcutWhenThereIsOne() {
        let plain = HUDController.sizeHint(shortcut: nil)
        let named = HUDController.sizeHint(shortcut: KeyShortcut(keyCode: KeyCode.returnKey, modifiers: [.control, .option]))
        XCTAssertFalse(plain.isEmpty)
        XCTAssertTrue(named.contains("⌃⌥↩"), named)
        XCTAssertFalse(plain.contains("⌃"))
    }
}

final class SetWindowSizeControlTests: XCTestCase {
    private var control: OrigamiControl!
    private var trusted = true
    private var asked: [CGSize] = []
    private var window: CGRect? = CGRect(x: 10, y: 20, width: 640, height: 480)

    override func setUp() {
        super.setUp()
        let name = "SetWindowSizeControlTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        control = OrigamiControl(fallbackDefaults: defaults, notifications: NotificationCenter())
        let settings = AppSettings(defaults: defaults)
        trusted = true
        asked = []
        window = CGRect(x: 10, y: 20, width: 640, height: 480)
        control.attach(settings: settings, isTrusted: { [unowned self] in self.trusted })
        control.attach(resize: { [unowned self] size, completion in
            self.asked.append(size)
            completion(self.window.map { CGRect(origin: $0.origin, size: size) })
        })
    }

    private func setSize(_ width: Int, _ height: Int) -> Result<CGSize, OrigamiControl.SizeFailure>? {
        var result: Result<CGSize, OrigamiControl.SizeFailure>?
        control.setWindowSize(width: width, height: height) { result = $0 }
        return result
    }

    func testASizeIsPassedOnAndTheResultReported() {
        XCTAssertEqual(setSize(1280, 800), .success(CGSize(width: 1280, height: 800)))
        XCTAssertEqual(asked, [CGSize(width: 1280, height: 800)])
    }

    func testWithoutAccessNothingIsAsked() {
        trusted = false
        XCTAssertEqual(setSize(1280, 800), .failure(.needsAccess))
        XCTAssertTrue(asked.isEmpty)
    }

    func testASizeBelowTheMinimumIsRefused() {
        XCTAssertEqual(setSize(99, 800), .failure(.tooSmall))
        XCTAssertEqual(setSize(800, 0), .failure(.tooSmall))
        XCTAssertEqual(setSize(-5, -5), .failure(.tooSmall))
        XCTAssertTrue(asked.isEmpty)
    }

    func testNoWindowIsReported() {
        window = nil
        XCTAssertEqual(setSize(1280, 800), .failure(.noWindow))
    }

    func testBeforeTheAppIsConnectedThereIsNoWindow() {
        let lone = OrigamiControl(fallbackDefaults: UserDefaults(suiteName: "SetWindowSizeControlTests.lone")!,
                                  notifications: NotificationCenter())
        var result: Result<CGSize, OrigamiControl.SizeFailure>?
        lone.setWindowSize(width: 800, height: 600) { result = $0 }
        XCTAssertEqual(result, .failure(.noWindow))
    }
}
