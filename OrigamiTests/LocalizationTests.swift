// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import XCTest
@testable import Origami

/// Checks the translations: every string is translated into every
/// language, nothing is empty, and no translation drops, adds or retypes a
/// placeholder. `scripts/check-strings.py` makes the same checks without a
/// Mac.
final class LocalizationTests: XCTestCase {
    static let languages = ["de", "fr", "es", "it", "ja", "zh-Hans", "tr", "fa", "ar"]

    /// One string of a catalog: its key and its values in each language.
    struct Entry {
        let key: String
        let values: [String: [String]]
        let states: [String: String]
    }

    // MARK: Loading

    /// The catalogs are read from the source tree, next to this file, so
    /// the test sees what is committed and not what the build made of it.
    static func catalogURL(_ name: String, file: String = #filePath) -> URL {
        URL(fileURLWithPath: file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Origami/Resources/\(name).xcstrings")
    }

    static func load(_ name: String) throws -> [Entry] {
        let data = try Data(contentsOf: catalogURL(name))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["sourceLanguage"] as? String, "en")
        let strings = try XCTUnwrap(root["strings"] as? [String: [String: Any]])
        return strings.map { key, entry in
            var values: [String: [String]] = [:]
            var states: [String: String] = [:]
            let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
            for (language, localization) in localizations {
                if let unit = localization["stringUnit"] as? [String: Any] {
                    values[language] = [unit["value"] as? String ?? ""]
                    states[language] = unit["state"] as? String
                } else if let set = localization["stringSet"] as? [String: Any] {
                    values[language] = set["values"] as? [String] ?? []
                    states[language] = set["state"] as? String
                }
            }
            return Entry(key: key, values: values, states: states)
        }
        .sorted { $0.key < $1.key }
    }

    // MARK: Placeholders

    /// The placeholders of a string as a multiset of "position:type", so
    /// `%2$@ %1$lld` equals `%lld %@`. `${name}` tokens of App Shortcuts
    /// phrases count too.
    static func placeholders(in text: String) -> [String: Int] {
        var found: [String: Int] = [:]
        let pattern = "%(?:(\\d+)\\$)?([-+ 0#]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|q|z|t|j)?[@dDiuUxXoOfFeEgGcCsSaAp])|%%|\\$\\{[A-Za-z_][A-Za-z0-9_]*\\}"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return found }
        let string = text as NSString
        var next = 1
        for match in regex.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let whole = string.substring(with: match.range)
            if whole == "%%" { continue }
            if whole.hasPrefix("$") {
                found[whole, default: 0] += 1
                continue
            }
            let position: Int
            if match.range(at: 1).location != NSNotFound {
                position = Int(string.substring(with: match.range(at: 1))) ?? 0
            } else {
                position = next
                next += 1
            }
            found["\(position):\(string.substring(with: match.range(at: 2)))", default: 0] += 1
        }
        return found
    }

    func testPlaceholderParsing() {
        XCTAssertEqual(Self.placeholders(in: "Step %lld of %lld: %@"), ["1:lld": 1, "2:lld": 1, "3:@": 1])
        XCTAssertEqual(Self.placeholders(in: "%3$@ — %1$lld/%2$lld"), ["1:lld": 1, "2:lld": 1, "3:@": 1])
        XCTAssertEqual(Self.placeholders(in: "%.2f times, 100%%"), ["1:.2f": 1])
        XCTAssertEqual(Self.placeholders(in: "Pause ${applicationName}"), ["${applicationName}": 1])
        XCTAssertNotEqual(Self.placeholders(in: "%@ and %@"), Self.placeholders(in: "%@"))
        XCTAssertNotEqual(Self.placeholders(in: "%lld"), Self.placeholders(in: "%@"))
    }

    // MARK: The catalogs

    private func checkCatalog(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let entries = try Self.load(name)
        XCTAssertFalse(entries.isEmpty, "\(name) has no strings", file: file, line: line)
        for entry in entries {
            let source = entry.values["en"] ?? [entry.key]
            let expected = Self.placeholders(in: source.first ?? entry.key)
            for value in source {
                XCTAssertEqual(Self.placeholders(in: value), expected,
                               "\(name): “\(entry.key)”: English values disagree on placeholders",
                               file: file, line: line)
            }
            for language in Self.languages {
                let label = "\(name): “\(entry.key)” [\(language)]"
                guard let values = entry.values[language], !values.isEmpty else {
                    XCTFail("\(label) is missing", file: file, line: line)
                    continue
                }
                XCTAssertEqual(entry.states[language], "translated", "\(label) is not marked translated",
                               file: file, line: line)
                for value in values {
                    XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                   "\(label) is empty", file: file, line: line)
                    XCTAssertEqual(Self.placeholders(in: value), expected,
                                   "\(label) has different placeholders: \(value)", file: file, line: line)
                }
            }
            let known = Set(Self.languages + ["en"])
            XCTAssertTrue(Set(entry.values.keys).isSubset(of: known),
                          "\(name): “\(entry.key)” has a language the tests do not know",
                          file: file, line: line)
        }
    }

    func testEveryStringIsTranslatedIntoEveryLanguage() throws {
        try checkCatalog("Localizable")
    }

    /// The phrases that run the Shortcuts actions are in old-style
    /// AppShortcuts.strings files, one per language: a String Catalog for
    /// them needs macOS 14. Their keys are the English phrases in
    /// OrigamiShortcuts.swift.
    func testEveryShortcutPhraseIsTranslatedIntoEveryLanguage() throws {
        let phrases = ["Pause ${applicationName}", "Resume ${applicationName}", "Toggle ${applicationName}",
                       "Get ${applicationName} status", "Is ${applicationName} on"]
        let resources = Self.catalogURL("Localizable").deletingLastPathComponent()
        for language in Self.languages {
            let url = resources.appendingPathComponent("\(language).lproj/AppShortcuts.strings")
            let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String],
                                      "\(language).lproj/AppShortcuts.strings is missing or malformed")
            XCTAssertEqual(Set(table.keys), Set(phrases), "[\(language)] phrases differ from the source's")
            for phrase in phrases {
                let value = table[phrase] ?? ""
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "“\(phrase)” [\(language)] is empty")
                XCTAssertEqual(Self.placeholders(in: value), Self.placeholders(in: phrase),
                               "“\(phrase)” [\(language)] has different placeholders")
            }
        }
    }

    /// Persian and Arabic wrap key glyphs and version numbers in isolate
    /// marks, so ⌥⌘ and 2.0.0 are not reordered inside right-to-left text.
    func testRightToLeftTranslationsIsolateTheirTextPlaceholders() throws {
        for entry in try Self.load("Localizable") {
            for language in ["fa", "ar"] {
                for value in entry.values[language] ?? [] where value.contains("%@") {
                    let isolated = value.components(separatedBy: "\u{2066}%@\u{2069}").count
                        + value.components(separatedBy: "\u{2068}%@\u{2069}").count - 2
                    XCTAssertEqual(isolated, value.components(separatedBy: "%@").count - 1,
                                   "“\(entry.key)” [\(language)] has a %@ without isolate marks")
                }
            }
        }
    }

    // MARK: The keys the compiler sees

    /// Keys with interpolations are written by hand in the catalog. These
    /// are the same literals the app uses; the key each one produces must
    /// be in the catalog, or the string would silently stay in English.
    func testInterpolatedKeysMatchTheCatalog() throws {
        guard #available(macOS 13.0, *) else {
            throw XCTSkip("LocalizedStringResource, used to read the keys, needs macOS 13")
        }
        let keys = Set(try Self.load("Localizable").map(\.key))
        let text = "x"
        let count = 3
        let resources: [LocalizedStringResource] = [
            "Hold \(text) and touch the trackpad",
            "Hold \(text) and touch the trackpad.",
            "Origami will ask for access again the first time you hold \(text). Until then it stays out of the way.",
            "Hold \(text) over any window and drag or pinch. Pause it or change the keys from the menu bar icon.",
            "Step \(count) of \(count)",
            "Step \(count + 1) of \(count): \(text)",
            "Hold \(text), then drag with one finger to move or two fingers to resize.",
            "Keys to hold: \(text)",
            "Version \(text)",
            "Version \(text) (\(text))",
            "Couldn't change this setting. \(text)",
            "Hold \(text) and swipe: left or right for half the screen, up to fill it, down to put the window back.",
            "Hold \(text), then drag with the left button to move a window or with the right button to resize it.",
            "How \(text) works",
            "Hold \(text) and resize a window, then click the size that stays on screen for a moment.",
            "The smallest size is \(count) × \(count).",
            "The window is now \(count) × \(count).",
            "Hold \(text) over the test area to try the new speed.",
            "Hold \(text) and move a window with one finger.",
            "Hold \(text) and put two fingers on the trackpad.",
            "Hold \(text) with the pointer over a window.",
            "Hold \(text).",
            "Hold \(text) and move or resize a window.",
            "Hold \(text) over a window that is behind others.",
            "Hold \(text) and touch the trackpad over a window.",
            "Hold \(text) here to test.",
            "Origami is on — hold \(text)",
            "Turn Off in “\(text)”",
            "Turn Back On in “\(text)”",
            "Origami \(text) is available",
            "What's New in Origami \(text)",
            "Downloading Origami \(text)…",
            "Crash reports: \(count)",
            "Use \(text)",
            "\(text) alone starts Origami's gestures. Add a key.",
            "macOS did not accept \(text), usually because another app uses it. Choose another shortcut.",
            "\(text) already does something in macOS or in most apps. As this shortcut it would stop doing that.",
            "Press \(text) in any app to type a size for the window under the pointer.",
            "Click to type a size, or press \(text) at any time.",
        ]
        for resource in resources {
            XCTAssertTrue(keys.contains(resource.key), "No catalog entry for the key “\(resource.key)”")
        }
    }

    /// The speed sliders' spoken value is the one key built with a format
    /// specifier, which only SwiftUI's own key type accepts.
    func testSpecifierKeyMatchesTheCatalog() throws {
        let keys = Set(try Self.load("Localizable").map(\.key))
        let value = 1.25
        let localized: LocalizedStringKey = "\(value, specifier: "%.2f") times"
        let key = Mirror(reflecting: localized).children.first { $0.label == "key" }?.value as? String
        XCTAssertTrue(keys.contains(try XCTUnwrap(key, "LocalizedStringKey no longer exposes its key")),
                      "No catalog entry for the key “\(key ?? "")”")
    }

    // MARK: The built app

    /// The catalog is compiled into the app: each language has its own
    /// table and every string comes back translated from it.
    func testTheBuiltAppCarriesEveryTranslation() throws {
        let app = Bundle(for: AppDelegate.self)
        let entries = try Self.load("Localizable")
        for language in Self.languages {
            XCTAssertTrue(app.localizations.contains(language), "The app has no \(language) localisation")
            let path = try XCTUnwrap(app.path(forResource: language, ofType: "lproj"),
                                     "The app has no \(language).lproj")
            let table = try XCTUnwrap(Bundle(path: path))
            for entry in entries {
                let expected = try XCTUnwrap(entry.values[language]?.first)
                XCTAssertEqual(table.localizedString(forKey: entry.key, value: nil, table: nil), expected,
                               "“\(entry.key)” [\(language)] is not what the catalog says")
            }
        }
    }

    func testInfoPlistDeclaresEveryLanguage() {
        let declared = Bundle(for: AppDelegate.self).object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String]
        XCTAssertEqual(Set(declared ?? []), Set(Self.languages + ["en"]))
    }

    // MARK: System Settings or System Preferences

    func testSystemSettingsNameFollowsTheMacOSVersion() {
        if #available(macOS 13.0, *) {
            XCTAssertEqual(SystemSettingsName.open, String(localized: "Open System Settings"))
            XCTAssertEqual(SystemSettingsName.openEllipsis, String(localized: "Open System Settings…"))
            XCTAssertEqual(SystemSettingsName.turnOn, String(localized: "Turn On in System Settings…"))
        } else {
            XCTAssertEqual(SystemSettingsName.open, String(localized: "Open System Preferences"))
            XCTAssertEqual(SystemSettingsName.openEllipsis, String(localized: "Open System Preferences…"))
            XCTAssertEqual(SystemSettingsName.turnOn, String(localized: "Turn On in System Preferences…"))
        }
    }
}
