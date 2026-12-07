// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import ServiceManagement

/// Chooses how Origami is opened at login on this version of macOS.
enum LoginItem {
    /// `SMAppService` on macOS 13 and later, a per-user launch agent before
    /// that. Only one of the two is ever left switched on.
    static func make() -> LoginItemControlling {
        let agent = LaunchAgentLoginItem()
        if #available(macOS 13.0, *) {
            return ServiceLoginItem(service: MainAppLoginService(), legacy: agent)
        }
        return agent
    }
}

/// What the system says about a login item.
enum LoginServiceState: Equatable {
    case off
    case enabled
    /// Registered, but waiting for the user to allow it in System Settings ›
    /// General › Login Items.
    case requiresApproval
}

/// The part of `SMAppService` the login item uses, so the logic around it
/// can be tested without registering anything with macOS.
protocol LoginService: AnyObject {
    var state: LoginServiceState { get }
    func register() throws
    func unregister() throws
    func openApprovalSettings()
}

@available(macOS 13.0, *)
final class MainAppLoginService: LoginService {
    private let service = SMAppService.mainApp

    var state: LoginServiceState {
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .off
        }
    }

    func register() throws { try service.register() }
    func unregister() throws { try service.unregister() }
    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Launch at login through `SMAppService`, which needs no helper app. The
/// state is always read back from the system, never from a stored
/// preference, so it stays right when the user changes it in System Settings.
final class ServiceLoginItem: LoginItemControlling {
    private let service: LoginService
    /// The launch agent an earlier macOS would have used. It is taken over
    /// and removed here, so the app is never opened twice at login.
    private let legacy: LoginItemControlling?

    init(service: LoginService, legacy: LoginItemControlling? = nil) {
        self.service = service
        self.legacy = legacy
        adoptLegacyAgent()
    }

    var isEnabled: Bool {
        // A launch agent that could not be handed over still opens the app.
        service.state == .enabled || legacy?.isEnabled == true
    }

    var requiresApproval: Bool {
        service.state == .requiresApproval
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) throws -> Bool {
        if enabled {
            if service.state != .enabled {
                try service.register()
            }
            if service.state == .requiresApproval {
                // Only the user can approve it. Take them to the switch.
                service.openApprovalSettings()
            }
        } else if service.state != .off {
            try service.unregister()
        }
        // Whichever way the switch went, the old mechanism must be off.
        try legacy?.setEnabled(false)
        return isEnabled
    }

    /// After an upgrade from macOS 12 the launch agent is still in place.
    /// Carry the choice over to `SMAppService` and delete the agent. If
    /// macOS refuses the registration the agent is kept, so the app still
    /// opens at login and the setting still reads as on.
    private func adoptLegacyAgent() {
        guard let legacy, legacy.isEnabled else { return }
        if service.state != .enabled {
            do {
                try service.register()
            } catch {
                return
            }
        }
        _ = try? legacy.setEnabled(false)
    }
}

/// The contents and location of the launch agent used before macOS 13.
/// Everything here is pure, so it can be tested without touching the disk.
enum LaunchAgentPlist {
    static let label = "com.kentywang.Origami.login"

    static var fileName: String { label + ".plist" }

    /// `~/Library/LaunchAgents` for the given home folder.
    static func directory(home: URL) -> URL {
        home.appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
    }

    /// A job that starts the app once when the user logs in to the desktop
    /// and does not restart it when it quits.
    static func propertyList(executablePath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
    }

    static func data(executablePath: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: propertyList(executablePath: executablePath),
                                           format: .xml,
                                           options: 0)
    }

    /// The program a stored agent would start, or `nil` if the data is not
    /// an agent written by Origami.
    static func executablePath(in data: Data) -> String? {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = object as? [String: Any],
              plist["Label"] as? String == label,
              plist["RunAtLoad"] as? Bool == true,
              let arguments = plist["ProgramArguments"] as? [String] else { return nil }
        return arguments.first
    }
}

/// Launch at login on macOS 12, which has no `SMAppService`: a launch agent
/// in the user's own Library. Origami is not sandboxed, so it can write one.
///
/// The file is only read by macOS at login. It is never loaded into or
/// removed from the running session, because doing either would start a
/// second copy of the app or stop this one.
final class LaunchAgentLoginItem: LoginItemControlling {
    private let directory: URL
    private let executablePath: String
    private let fileManager: FileManager

    init(directory: URL = LaunchAgentPlist.directory(home: FileManager.default.homeDirectoryForCurrentUser),
         executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments[0],
         fileManager: FileManager = .default) {
        self.directory = directory
        self.executablePath = executablePath
        self.fileManager = fileManager
        refreshIfMoved()
    }

    var fileURL: URL {
        directory.appendingPathComponent(LaunchAgentPlist.fileName, isDirectory: false)
    }

    /// The program the agent on disk starts, if there is an agent.
    private var storedExecutablePath: String? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return LaunchAgentPlist.executablePath(in: data)
    }

    var isEnabled: Bool {
        storedExecutablePath != nil
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) throws -> Bool {
        if enabled {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try LaunchAgentPlist.data(executablePath: executablePath).write(to: fileURL, options: .atomic)
        } else if fileManager.fileExists(atPath: fileURL.path) {
            try fileManager.removeItem(at: fileURL)
        }
        return isEnabled
    }

    /// The agent names the app by path. If the app has been moved since the
    /// agent was written, point it at where the app is now.
    private func refreshIfMoved() {
        guard let stored = storedExecutablePath, stored != executablePath else { return }
        _ = try? setEnabled(true)
    }
}
