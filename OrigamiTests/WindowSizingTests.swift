// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class ExactSizeParsingTests: XCTestCase {
    func testOneField() {
        XCTAssertEqual(ExactSize.parseDimension("1280"), 1280)
        XCTAssertEqual(ExactSize.parseDimension("  800 "), 800)
        XCTAssertEqual(ExactSize.parseDimension("1280pt"), 1280)
        XCTAssertEqual(ExactSize.parseDimension("1280 px"), 1280)
        XCTAssertEqual(ExactSize.parseDimension("982.4"), 982)
        XCTAssertEqual(ExactSize.parseDimension("982.5"), 983)
    }

    func testOneFieldRejectsWhatIsNotAPositiveNumber() {
        for text in ["", " ", "abc", "12a", "-200", "+200", "0", "0.2", "1e3", "١٢٨٠", "1,280", "12 80", "99999999"] {
            XCTAssertNil(ExactSize.parseDimension(text), text)
        }
    }

    func testBothNumbersInOnePieceOfText() {
        for text in ["1280x800", "1280X800", "1280 x 800", "1280 × 800", "1280×800", "1280, 800", "1280,800",
                     "1280*800", "1280 800", "  1280   800  ", "1280 by 800", "1280;800", "1280:800"] {
            let parsed = ExactSize.parse(text)
            XCTAssertEqual(parsed?.width, 1280, text)
            XCTAssertEqual(parsed?.height, 800, text)
        }
    }

    func testTextThatIsNotTwoNumbers() {
        for text in ["", "1280", "1280x", "x800", "1280x800x600", "wide x tall", "1280 x tall", "12-80 x 800"] {
            XCTAssertNil(ExactSize.parse(text), text)
        }
    }

    func testLabel() {
        XCTAssertEqual(ExactSize.label(width: 1280, height: 800), "1280 × 800")
        XCTAssertEqual(SizePreset(width: 1280, height: 800).label, "1280 × 800")
        XCTAssertEqual(SizePreset(width: 390, height: 844, name: "iPhone").label, "iPhone (390 × 844)")
        XCTAssertEqual(SizePreset(width: 390, height: 844, name: "  ").label, "390 × 844")
    }
}

final class ExactSizeValidationTests: XCTestCase {
    /// A 1440 × 900 screen with a 25-point menu bar, in Accessibility
    /// coordinates (origin top-left).
    private let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    private func size(_ result: Result<CGSize, ExactSize.Problem>) -> CGSize? {
        if case .success(let size) = result { return size }
        return nil
    }

    private func problem(_ result: Result<CGSize, ExactSize.Problem>) -> ExactSize.Problem? {
        if case .failure(let problem) = result { return problem }
        return nil
    }

    func testFieldsAreChecked() {
        XCTAssertEqual(size(ExactSize.validated(width: "1280", height: "800")), CGSize(width: 1280, height: 800))
        XCTAssertEqual(problem(ExactSize.validated(width: "", height: "800")), .notANumber)
        XCTAssertEqual(problem(ExactSize.validated(width: "wide", height: "800")), .notANumber)
        XCTAssertEqual(problem(ExactSize.validated(width: "1280", height: "-1")), .notANumber)
    }

    func testTheSmallestSizeIs100By60() {
        XCTAssertEqual(ExactSize.minimum, CGSize(width: 100, height: 60))
        XCTAssertEqual(size(ExactSize.validated(width: "100", height: "60")), CGSize(width: 100, height: 60))
        XCTAssertEqual(problem(ExactSize.validated(width: "99", height: "60")), .tooSmall)
        XCTAssertEqual(problem(ExactSize.validated(width: "100", height: "59")), .tooSmall)
    }

    func testASizeIsClampedToTheScreen() {
        XCTAssertEqual(ExactSize.clamped(CGSize(width: 1920, height: 1080), to: visible),
                       CGSize(width: 1440, height: 875))
        XCTAssertEqual(ExactSize.clamped(CGSize(width: 800, height: 600), to: visible),
                       CGSize(width: 800, height: 600))
        XCTAssertEqual(ExactSize.clamped(CGSize(width: 10, height: 10), to: visible), ExactSize.minimum)
        XCTAssertEqual(ExactSize.clamped(CGSize(width: 5000, height: 4000), to: nil),
                       CGSize(width: 5000, height: 4000))
    }

    func testTheTopLeftCornerStaysWhenThereIsRoom() {
        let current = CGRect(x: 100, y: 80, width: 600, height: 400)
        XCTAssertEqual(ExactSize.frame(for: CGSize(width: 800, height: 500), current: current, visible: visible),
                       CGRect(x: 100, y: 80, width: 800, height: 500))
        XCTAssertEqual(ExactSize.frame(for: CGSize(width: 300, height: 200), current: current, visible: visible),
                       CGRect(x: 100, y: 80, width: 300, height: 200))
    }

    func testTheWindowIsMovedBackOnScreenByJustEnough() {
        let current = CGRect(x: 900, y: 500, width: 400, height: 300)
        let frame = ExactSize.frame(for: CGSize(width: 1000, height: 600), current: current, visible: visible)
        XCTAssertEqual(frame, CGRect(x: 440, y: 300, width: 1000, height: 600))
        XCTAssertTrue(visible.contains(frame))
    }

    func testAWindowBiggerThanTheScreenFillsIt() {
        let current = CGRect(x: 300, y: 200, width: 400, height: 300)
        XCTAssertEqual(ExactSize.frame(for: CGSize(width: 3000, height: 2000), current: current, visible: visible),
                       visible)
    }

    func testAWindowPartlyOffScreenIsBroughtIn() {
        let current = CGRect(x: -200, y: 0, width: 400, height: 300)
        let frame = ExactSize.frame(for: CGSize(width: 500, height: 300), current: current, visible: visible)
        XCTAssertEqual(frame.origin, CGPoint(x: 0, y: 25))
    }

    func testWithoutAScreenTheCornerIsSimplyKept() {
        let current = CGRect(x: 100, y: 80, width: 600, height: 400)
        XCTAssertEqual(ExactSize.frame(for: CGSize(width: 9000, height: 500), current: current, visible: nil),
                       CGRect(x: 100, y: 80, width: 9000, height: 500))
    }

    func testAcceptedSizeIsComparedInWholePoints() {
        XCTAssertTrue(ExactSize.matches(CGSize(width: 800.2, height: 599.6), CGSize(width: 800, height: 600)))
        XCTAssertFalse(ExactSize.matches(CGSize(width: 801, height: 600), CGSize(width: 800, height: 600)))
    }

    func testProportions() {
        let reference = CGSize(width: 1600, height: 900)
        XCTAssertEqual(ExactSize.height(forWidth: 800, keeping: reference), 450)
        XCTAssertEqual(ExactSize.width(forHeight: 450, keeping: reference), 800)
        XCTAssertEqual(ExactSize.height(forWidth: 1000, keeping: CGSize(width: 3, height: 2)), 667)
        XCTAssertNil(ExactSize.height(forWidth: 800, keeping: .zero))
        XCTAssertNil(ExactSize.width(forHeight: 800, keeping: CGSize(width: 100, height: 0)))
    }

    func testTheLastTouchedWindowComesFirst() {
        XCTAssertEqual(ExactSize.target(lastTouchedIsUsable: true, frontmostIsUsable: true), .lastTouched)
        XCTAssertEqual(ExactSize.target(lastTouchedIsUsable: true, frontmostIsUsable: false), .lastTouched)
        XCTAssertEqual(ExactSize.target(lastTouchedIsUsable: false, frontmostIsUsable: true), .frontmost)
        XCTAssertNil(ExactSize.target(lastTouchedIsUsable: false, frontmostIsUsable: false))
    }
}

final class SizePresetTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "OrigamiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testDefaultsAreTheDesignerSizes() {
        XCTAssertEqual(SizePreset.defaults.map(\.label),
                       ["1280 × 800", "1440 × 900", "1512 × 982", "1920 × 1080", "1024 × 768",
                        "iPhone (390 × 844)", "iPad (768 × 1024)"])
        XCTAssertEqual(SizePreset.sanitized(SizePreset.defaults), SizePreset.defaults)
    }

    func testANewInstallGetsTheDefaults() {
        XCTAssertEqual(AppSettings(defaults: freshDefaults()).sizePresets, SizePreset.defaults)
    }

    func testChangesPersist() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.sizePresets = [SizePreset(width: 1000, height: 700, name: "Notes"),
                                SizePreset(width: 640, height: 480)]
        XCTAssertEqual(AppSettings(defaults: defaults).sizePresets,
                       [SizePreset(width: 1000, height: 700, name: "Notes"), SizePreset(width: 640, height: 480)])
    }

    func testAnEmptiedListStaysEmpty() {
        let defaults = freshDefaults()
        AppSettings(defaults: defaults).sizePresets = []
        XCTAssertEqual(AppSettings(defaults: defaults).sizePresets, [])
    }

    func testRoundTrip() {
        let presets = [SizePreset(width: 390, height: 844, name: "iPhone"), SizePreset(width: 1280, height: 800)]
        XCTAssertEqual(SizePreset.decode(SizePreset.encode(presets)), presets)
    }

    func testNothingStoredMeansDefaults() {
        XCTAssertNil(SizePreset.decode(nil))
        XCTAssertNil(SizePreset.decode("1280x800"))
        XCTAssertNil(SizePreset.decode(["nonsense", 12]))
        XCTAssertEqual(SizePreset.decode([Any]()), [])
    }

    /// Lists written by hand or by another version still load.
    func testOlderAndHandWrittenFormsAreRead() {
        let stored: [Any] = [
            "1280x800",
            ["w": 1440, "h": 900],
            ["width": "1512", "height": "982", "name": "MacBook"],
            ["width": 1920.0, "height": 1080.0],
            ["width": 10],
            42,
        ]
        XCTAssertEqual(SizePreset.decode(stored),
                       [SizePreset(width: 1280, height: 800),
                        SizePreset(width: 1440, height: 900),
                        SizePreset(width: 1512, height: 982, name: "MacBook"),
                        SizePreset(width: 1920, height: 1080)])
    }

    func testUnusableAndRepeatedSizesAreDropped() {
        let presets = [SizePreset(width: 800, height: 600, name: "First"),
                       SizePreset(width: 800, height: 600, name: "Again"),
                       SizePreset(width: 50, height: 600),
                       SizePreset(width: 800, height: 20),
                       SizePreset(width: 99_999, height: 600),
                       SizePreset(width: 640, height: 480)]
        XCTAssertEqual(SizePreset.sanitized(presets),
                       [SizePreset(width: 800, height: 600, name: "First"), SizePreset(width: 640, height: 480)])
    }

    func testTheListIsCapped() {
        let many = (0..<60).map { SizePreset(width: 400 + $0, height: 300) }
        XCTAssertEqual(SizePreset.sanitized(many).count, SizePreset.limit)
        XCTAssertEqual(SizePreset.sanitized(many).first, many.first)
    }
}

final class ExactSizeModelTests: XCTestCase {
    private var requested: [CGSize] = []
    private var answer: (CGSize) -> CGRect? = { CGRect(origin: .zero, size: $0) }
    private var finished = 0

    override func setUp() {
        super.setUp()
        requested = []
        answer = { CGRect(origin: .zero, size: $0) }
        finished = 0
    }

    private func settings() -> AppSettings {
        let name = "OrigamiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AppSettings(defaults: defaults)
    }

    private func model(_ settings: AppSettings? = nil) -> ExactSizeModel {
        let model = ExactSizeModel(settings: settings ?? self.settings()) { [unowned self] size, completion in
            self.requested.append(size)
            completion(self.answer(size))
        }
        model.onDone = { [unowned self] in self.finished += 1 }
        model.load(ExactSizeTarget(frame: CGRect(x: 10, y: 40, width: 1200, height: 800), visibleFrame: nil))
        return model
    }

    func testTheFieldsStartWithTheWindowsSize() {
        let model = model()
        XCTAssertEqual(model.widthText, "1200")
        XCTAssertEqual(model.heightText, "800")
        XCTAssertTrue(model.hasTarget)
        XCTAssertNil(model.message)
    }

    func testWithoutAWindowNothingIsApplied() {
        let model = model()
        model.load(nil)
        XCTAssertEqual(model.message, .noWindow)
        model.submit()
        XCTAssertTrue(requested.isEmpty)
    }

    func testAValidSizeIsAppliedAndThePanelCloses() {
        let model = model()
        model.widthText = "1000"
        model.heightText = "700"
        model.submit()
        XCTAssertEqual(requested, [CGSize(width: 1000, height: 700)])
        XCTAssertEqual(finished, 1)
        XCTAssertNil(model.message)
    }

    func testNonsenseIsRefusedInline() {
        let model = model()
        model.widthText = "wide"
        model.submit()
        XCTAssertEqual(model.message, .problem(.notANumber))
        XCTAssertNotNil(model.messageText)

        model.widthText = "40"
        model.submit()
        XCTAssertEqual(model.message, .problem(.tooSmall))
        XCTAssertTrue(requested.isEmpty)
        XCTAssertEqual(finished, 0)
    }

    /// The app has a minimum size: the panel stays and shows what it got.
    func testTheSizeTheAppAcceptedIsShown() {
        answer = { _ in CGRect(x: 10, y: 40, width: 480, height: 320) }
        let model = model()
        model.widthText = "200"
        model.heightText = "100"
        model.submit()
        XCTAssertEqual(model.message, .accepted(width: 480, height: 320))
        XCTAssertEqual(model.widthText, "480")
        XCTAssertEqual(model.heightText, "320")
        XCTAssertEqual(finished, 0)
    }

    func testAWindowThatWentAwayIsReported() {
        answer = { _ in nil }
        let model = model()
        model.submit()
        XCTAssertEqual(model.message, .noWindow)
        XCTAssertFalse(model.hasTarget)
        XCTAssertEqual(finished, 0)
    }

    func testTheLockFillsInTheOtherField() {
        let model = model()
        model.keepsProportions = true
        model.proportionsToggled()

        model.widthText = "600"
        model.edited(.width)
        XCTAssertEqual(model.heightText, "400")

        model.heightText = "200"
        model.edited(.height)
        XCTAssertEqual(model.widthText, "300")

        model.widthText = "6x"
        model.edited(.width)
        XCTAssertEqual(model.heightText, "200", "Half-typed text changes nothing")
    }

    func testWithoutTheLockTheFieldsAreIndependent() {
        let model = model()
        model.widthText = "600"
        model.edited(.width)
        XCTAssertEqual(model.heightText, "800")
    }

    func testAPresetIsAppliedAtOnce() {
        let model = model()
        model.choose(SizePreset(width: 390, height: 844, name: "iPhone"))
        XCTAssertEqual(requested, [CGSize(width: 390, height: 844)])
        XCTAssertEqual(finished, 1)
    }

    func testTheCurrentSizeCanBeAddedOnce() {
        let settings = settings()
        let model = model(settings)
        XCTAssertTrue(model.canAddPreset)
        model.addPreset()
        XCTAssertEqual(settings.sizePresets.last, SizePreset(width: 1200, height: 800))
        XCTAssertFalse(model.canAddPreset, "Already in the list")

        model.widthText = "1280"
        XCTAssertFalse(model.canAddPreset, "1280 × 800 is one of the defaults")
        model.widthText = "x"
        XCTAssertFalse(model.canAddPreset)
    }
}

final class ExactSizePanelPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let panel = CGSize(width: 380, height: 170)

    func testThePanelOpensCentredUnderItsAnchor() {
        let anchor = CGRect(x: 600, y: 500, width: 160, height: 40)
        let origin = ExactSizePanelController.origin(panelSize: panel, anchor: anchor, target: nil, screens: [screen])
        XCTAssertEqual(origin, CGPoint(x: 680 - 190, y: 500 - 8 - 170))
    }

    func testThePanelStaysOnTheScreen() {
        let anchor = CGRect(x: 1400, y: 20, width: 160, height: 40)
        let origin = ExactSizePanelController.origin(panelSize: panel, anchor: anchor, target: nil, screens: [screen])
        XCTAssertTrue(screen.contains(CGRect(origin: origin, size: panel)))
    }

    func testWithoutAnAnchorItOpensOverTheWindow() {
        let target = CGRect(x: 200, y: 100, width: 800, height: 600)
        let origin = ExactSizePanelController.origin(panelSize: panel, anchor: nil, target: target, screens: [screen])
        XCTAssertTrue(target.contains(CGRect(origin: origin, size: panel)))
        XCTAssertEqual(origin.x, 600 - 190)
    }

    func testWithNothingToGoByItIsCentred() {
        let origin = ExactSizePanelController.origin(panelSize: panel, anchor: nil, target: nil, screens: [screen])
        XCTAssertEqual(origin, CGPoint(x: 720 - 190, y: 437.5 - 85))
    }

    // MARK: Aspect ratio

    func testUnnamedSizesShowTheirAspectRatio() {
        XCTAssertEqual(SizePreset(width: 1280, height: 800).aspectRatio, "16:10")
        XCTAssertEqual(SizePreset(width: 1440, height: 900).aspectRatio, "16:10")
        XCTAssertEqual(SizePreset(width: 1920, height: 1080).aspectRatio, "16:9")
        XCTAssertEqual(SizePreset(width: 1366, height: 768).aspectRatio, "16:9")
        XCTAssertEqual(SizePreset(width: 1024, height: 768).aspectRatio, "4:3")
        XCTAssertEqual(SizePreset(width: 768, height: 1024).aspectRatio, "3:4")
        XCTAssertEqual(SizePreset(width: 1080, height: 1920).aspectRatio, "9:16")
        XCTAssertEqual(SizePreset(width: 800, height: 800).aspectRatio, "1:1")
        XCTAssertNil(SizePreset(width: 1512, height: 982).aspectRatio, "not close enough to 3:2")
        XCTAssertNil(SizePreset(width: 390, height: 844).aspectRatio)
        XCTAssertNil(SizePreset.aspectRatio(width: 0, height: 100))
    }
}
