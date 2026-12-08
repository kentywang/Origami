// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import XCTest
@testable import Origami

final class OrigamiControlTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""
    private var notifications: NotificationCenter!
    private var control: OrigamiControl!
    private var settings: AppSettings!
    private var trusted = true
    private var externalChanges = 0
    private var observer: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        suiteName = "OrigamiControlTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        notifications = NotificationCenter()
        control = OrigamiControl(fallbackDefaults: defaults, notifications: notifications)
        settings = AppSettings(defaults: defaults)
        trusted = true
        externalChanges = 0
        observer = notifications.addObserver(forName: .origamiPauseSetExternally, object: nil, queue: nil) { [unowned self] _ in
            self.externalChanges += 1
        }
    }

    override func tearDown() {
        if let observer { notifications.removeObserver(observer) }
        observer = nil
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func attach() {
        control.attach(settings: settings, isTrusted: { [unowned self] in self.trusted })
    }

    func testPauseAndResumeDriveTheAppSettings() {
        attach()
        XCTAssertEqual(control.status, .active)

        XCTAssertEqual(control.setPaused(true), .paused)
        XCTAssertTrue(settings.isPaused)
        XCTAssertTrue(defaults.bool(forKey: AppSettings.Key.isPaused), "Persisted like a pause from the menu")

        XCTAssertEqual(control.setPaused(false), .active)
        XCTAssertFalse(settings.isPaused)
    }

    func testToggleFlipsTheCurrentState() {
        attach()
        XCTAssertEqual(control.togglePaused(), .paused)
        XCTAssertEqual(control.togglePaused(), .active)
        settings.isPaused = true
        XCTAssertEqual(control.togglePaused(), .active, "Follows a pause made from the menu")
    }

    func testObserversOfTheSettingsHearAboutIt() {
        attach()
        var seen: [Bool] = []
        let subscription = settings.$isPaused.dropFirst().sink { seen.append($0) }
        control.setPaused(true)
        control.setPaused(true)
        control.setPaused(false)
        subscription.cancel()
        XCTAssertEqual(seen, [true, false], "The menu and the gesture pipeline are told once per change")
    }

    func testStatusReportsMissingAccessUnlessPaused() {
        attach()
        trusted = false
        XCTAssertEqual(control.status, .needsAccess)
        XCTAssertEqual(control.setPaused(true), .paused)
        XCTAssertEqual(control.setPaused(false), .needsAccess)
    }

    func testEveryExplicitChangeIsAnnounced() {
        attach()
        control.setPaused(true)
        control.setPaused(true)
        control.togglePaused()
        XCTAssertEqual(externalChanges, 3)
        _ = control.status
        XCTAssertEqual(externalChanges, 3, "Reading the status announces nothing")
    }

    func testBeforeTheAppIsAttachedTheStoredSettingIsUsed() {
        XCTAssertEqual(control.status, .active)
        XCTAssertEqual(control.setPaused(true), .paused)
        XCTAssertTrue(defaults.bool(forKey: AppSettings.Key.isPaused))
        // Settings created afterwards, as at launch, start from that value.
        XCTAssertTrue(AppSettings(defaults: defaults).isPaused)
        XCTAssertEqual(control.togglePaused(), .active)
        XCTAssertFalse(defaults.bool(forKey: AppSettings.Key.isPaused))
    }

    func testSettingsAreNotKeptAlive() {
        var temporary: AppSettings? = AppSettings(defaults: defaults)
        control.attach(settings: temporary!, isTrusted: { true })
        temporary?.isPaused = true
        temporary = nil
        // Falls back to what was stored.
        XCTAssertEqual(control.status, .paused)
    }
}
