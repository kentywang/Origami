// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Origami

final class LaunchAgentPlistTests: XCTestCase {
    private let path = "/Applications/Origami.app/Contents/MacOS/Origami"

    func testStartsTheAppOnceAtLoginAndNeverRestartsIt() {
        let plist = LaunchAgentPlist.propertyList(executablePath: path)
        XCTAssertEqual(plist["Label"] as? String, "com.kentywang.Origami.login")
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [path])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["KeepAlive"] as? Bool, false, "Quitting Origami must leave it quit")
        XCTAssertEqual(plist["LimitLoadToSessionType"] as? String, "Aqua", "Only in a desktop session")
        XCTAssertEqual(plist["ProcessType"] as? String, "Interactive")
    }

    func testFileIsNamedAfterItsLabel() {
        XCTAssertEqual(LaunchAgentPlist.fileName, "com.kentywang.Origami.login.plist")
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        XCTAssertEqual(LaunchAgentPlist.directory(home: home).path, "/Users/someone/Library/LaunchAgents")
    }

    func testSerialisesAsAnXMLPropertyListThatReadsBack() throws {
        let data = try LaunchAgentPlist.data(executablePath: path)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasPrefix("<?xml"))
        XCTAssertEqual(LaunchAgentPlist.executablePath(in: data), path)
    }

    func testPathsWithSpacesAndNonASCIISurvive() throws {
        let odd = "/Users/zoë/My Apps/Origami.app/Contents/MacOS/Origami"
        XCTAssertEqual(LaunchAgentPlist.executablePath(in: try LaunchAgentPlist.data(executablePath: odd)), odd)
    }

    func testIgnoresFilesItDidNotWrite() throws {
        XCTAssertNil(LaunchAgentPlist.executablePath(in: Data("not a plist".utf8)))

        var other = LaunchAgentPlist.propertyList(executablePath: path)
        other["Label"] = "com.example.other"
        XCTAssertNil(LaunchAgentPlist.executablePath(in: try serialise(other)))

        var disabled = LaunchAgentPlist.propertyList(executablePath: path)
        disabled["RunAtLoad"] = false
        XCTAssertNil(LaunchAgentPlist.executablePath(in: try serialise(disabled)))

        var noProgram = LaunchAgentPlist.propertyList(executablePath: path)
        noProgram["ProgramArguments"] = [String]()
        XCTAssertNil(LaunchAgentPlist.executablePath(in: try serialise(noProgram)))
    }

    private func serialise(_ plist: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }
}

final class LaunchAgentLoginItemTests: XCTestCase {
    private var root: URL!
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrigamiLoginItemTests.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Not created: a new user account has no LaunchAgents folder.
        directory = root.appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeItem(at path: String = "/Applications/Origami.app/Contents/MacOS/Origami") -> LaunchAgentLoginItem {
        LaunchAgentLoginItem(directory: directory, executablePath: path)
    }

    func testStartsOffAndWritesNothing() {
        let item = makeItem()
        XCTAssertFalse(item.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testTurningOnWritesTheAgentAndTurningOffRemovesIt() throws {
        let item = makeItem()
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertTrue(item.isEnabled)
        let data = try Data(contentsOf: item.fileURL)
        XCTAssertEqual(LaunchAgentPlist.executablePath(in: data), "/Applications/Origami.app/Contents/MacOS/Origami")
        XCTAssertEqual(item.fileURL.lastPathComponent, LaunchAgentPlist.fileName)

        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertFalse(item.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.fileURL.path))
    }

    func testRepeatingEitherChangeIsHarmless() throws {
        let item = makeItem()
        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertFalse(try item.setEnabled(false))
    }

    func testTheStateIsReadFromDiskNotRemembered() throws {
        let first = makeItem()
        try first.setEnabled(true)
        XCTAssertTrue(makeItem().isEnabled, "A later launch sees the agent")
        try FileManager.default.removeItem(at: first.fileURL)
        XCTAssertFalse(first.isEnabled, "Deleting the file by hand turns it off")
    }

    func testAMovedAppRepointsItsAgent() throws {
        try makeItem(at: "/Users/someone/Downloads/Origami.app/Contents/MacOS/Origami").setEnabled(true)
        let moved = makeItem(at: "/Applications/Origami.app/Contents/MacOS/Origami")
        XCTAssertTrue(moved.isEnabled)
        let data = try Data(contentsOf: moved.fileURL)
        XCTAssertEqual(LaunchAgentPlist.executablePath(in: data), "/Applications/Origami.app/Contents/MacOS/Origami")
    }

    func testAMovedAppDoesNotTurnItselfOn() {
        _ = makeItem(at: "/Users/someone/Downloads/Origami.app/Contents/MacOS/Origami")
        XCTAssertFalse(makeItem(at: "/Applications/Origami.app/Contents/MacOS/Origami").isEnabled)
    }

    func testSomeoneElsesFileUnderTheSameNameDoesNotCountAsOn() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = makeItem()
        try Data("garbage".utf8).write(to: item.fileURL)
        XCTAssertFalse(item.isEnabled)
        XCTAssertTrue(try item.setEnabled(true), "Turning it on replaces the file")
    }

    func testFailureToWriteIsReported() throws {
        // A file where the folder should be.
        try Data().write(to: directory)
        XCTAssertThrowsError(try makeItem().setEnabled(true))
    }
}

/// The macOS 13 and later path, with the system service replaced by a fake.
final class ServiceLoginItemTests: XCTestCase {
    private final class FakeService: LoginService {
        var state: LoginServiceState = .off
        var stateAfterRegister: LoginServiceState = .enabled
        var registerError: Error?
        var registerCalls = 0
        var unregisterCalls = 0
        var approvalPrompts = 0

        func register() throws {
            registerCalls += 1
            if let registerError { throw registerError }
            state = stateAfterRegister
        }

        func unregister() throws {
            unregisterCalls += 1
            state = .off
        }

        func openApprovalSettings() { approvalPrompts += 1 }
    }

    private final class FakeAgent: LoginItemControlling {
        var isEnabled: Bool
        init(enabled: Bool) { isEnabled = enabled }

        @discardableResult
        func setEnabled(_ enabled: Bool) throws -> Bool {
            isEnabled = enabled
            return isEnabled
        }
    }

    private struct Refused: Error {}

    func testTurnsOnAndOffThroughTheService() throws {
        let service = FakeService()
        let item = ServiceLoginItem(service: service)
        XCTAssertFalse(item.isEnabled)
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertEqual(service.registerCalls, 1)
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertEqual(service.registerCalls, 1, "Already on: nothing to register")
        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertEqual(service.unregisterCalls, 1)
        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertEqual(service.unregisterCalls, 1, "Already off: nothing to remove")
    }

    func testAnItemWaitingForApprovalSendsTheUserToSystemSettings() throws {
        let service = FakeService()
        service.stateAfterRegister = .requiresApproval
        let item = ServiceLoginItem(service: service)
        XCTAssertFalse(try item.setEnabled(true), "Not on until the user allows it")
        XCTAssertTrue(item.requiresApproval)
        XCTAssertEqual(service.approvalPrompts, 1)
        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertEqual(service.unregisterCalls, 1, "A pending item is withdrawn")
    }

    func testARefusalIsThrown() {
        let service = FakeService()
        service.registerError = Refused()
        let item = ServiceLoginItem(service: service)
        XCTAssertThrowsError(try item.setEnabled(true))
        XCTAssertFalse(item.isEnabled)
    }

    func testAnAgentLeftByMacOS12IsTakenOverAtLaunch() {
        let service = FakeService()
        let agent = FakeAgent(enabled: true)
        let item = ServiceLoginItem(service: service, legacy: agent)
        XCTAssertEqual(service.state, .enabled, "The choice carries over")
        XCTAssertFalse(agent.isEnabled, "Only one mechanism stays on")
        XCTAssertTrue(item.isEnabled)
    }

    func testNoAgentMeansNothingIsRegisteredAtLaunch() {
        let service = FakeService()
        let item = ServiceLoginItem(service: service, legacy: FakeAgent(enabled: false))
        XCTAssertEqual(service.registerCalls, 0)
        XCTAssertFalse(item.isEnabled)
    }

    func testAnAgentBesideAnEnabledServiceIsJustRemoved() {
        let service = FakeService()
        service.state = .enabled
        let agent = FakeAgent(enabled: true)
        _ = ServiceLoginItem(service: service, legacy: agent)
        XCTAssertEqual(service.registerCalls, 0)
        XCTAssertFalse(agent.isEnabled)
    }

    func testIfTheTakeoverIsRefusedTheAgentKeepsWorkingAndCanBeTurnedOff() throws {
        let service = FakeService()
        service.registerError = Refused()
        let agent = FakeAgent(enabled: true)
        let item = ServiceLoginItem(service: service, legacy: agent)
        XCTAssertTrue(agent.isEnabled, "Origami still opens at login")
        XCTAssertTrue(item.isEnabled, "And the setting says so")

        XCTAssertFalse(try item.setEnabled(false))
        XCTAssertFalse(agent.isEnabled)
        XCTAssertEqual(service.state, .off)
    }

    func testTurningOnAlwaysClearsTheAgent() throws {
        let service = FakeService()
        let agent = FakeAgent(enabled: false)
        let item = ServiceLoginItem(service: service, legacy: agent)
        agent.isEnabled = true
        XCTAssertTrue(try item.setEnabled(true))
        XCTAssertFalse(agent.isEnabled)
        XCTAssertEqual(service.state, .enabled)
    }
}
