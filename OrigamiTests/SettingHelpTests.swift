// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class SettingHelpTests: XCTestCase {
    private let keys = "\u{2303}\u{21E7}"

    func testEverySettingHasAShortGuide() {
        for topic in SettingHelp.Topic.allCases {
            let help = SettingHelp.content(for: topic, keys: keys)
            XCTAssertEqual(help.topic, topic)
            XCTAssertFalse(help.title.isEmpty, topic.rawValue)
            XCTAssertTrue((2...3).contains(help.steps.count), "\(topic.rawValue) has \(help.steps.count) steps")
            XCTAssertFalse(help.note.isEmpty, topic.rawValue)
            XCTAssertEqual(Set(help.steps).count, help.steps.count, topic.rawValue)
            for step in help.steps {
                XCTAssertFalse(step.isEmpty, topic.rawValue)
            }
        }
    }

    /// The steps name the keys the user has chosen, not the default ones.
    func testGesturesNameTheCurrentKeys() {
        let gestures: [SettingHelp.Topic] = [.speed, .snapToEdges, .singleAxis, .swipes, .mouse,
                                             .indicator, .bringToFront, .haptics, .exactSize]
        for topic in gestures {
            let help = SettingHelp.content(for: topic, keys: keys)
            XCTAssertTrue(help.steps.contains { $0.contains(keys) }, topic.rawValue)
            XCTAssertFalse(help.steps.contains { $0.contains("\u{2325}\u{2318}") }, topic.rawValue)
        }
    }

    func testTheMouseGuideTellsTheButtonsApart() {
        let help = SettingHelp.content(for: .mouse, keys: keys)
        XCTAssertEqual(help.steps.count, 3)
        XCTAssertEqual(help.picture, .mouse(effect: "arrow.up.left.and.arrow.down.right"))
    }

    func testTheIndicatorNoteMentionsTheNotchOnlyWhereThereIsOne() {
        let plain = SettingHelp.content(for: .indicator, keys: keys, hasNotch: false)
        let notched = SettingHelp.content(for: .indicator, keys: keys, hasNotch: true)
        XCTAssertNotEqual(plain.note, notched.note)
        XCTAssertEqual(plain.steps, notched.steps)
    }

    func testTheGuideLinkPointsAtTheWrittenGuide() {
        XCTAssertEqual(OrigamiLinks.guide.absoluteString,
                       "https://github.com/kentywang/Origami/blob/HEAD/docs/GUIDE.md")
    }
}
