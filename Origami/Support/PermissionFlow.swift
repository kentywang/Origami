// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// How the user gets Origami into the list of apps allowed to control
/// others, which depends on the macOS release.
///
/// Everything known about the newer flow comes from the macOS 27.3 betas and
/// from developers' reports about them, some of which contradict each other.
/// None of it could be checked on a Mac running 27.3 while this was written.
/// Each assumption is marked UNVERIFIED where it is made, and the flow is
/// built so that a wrong one costs a redundant click, not a dead end: both
/// flows make the same system calls, the grant is detected the same way, and
/// only the instructions on screen differ.
enum PermissionFlow: String, Equatable {
    /// macOS 13 to 27.2. Asking for access shows the system's own sheet and
    /// adds Origami to the Accessibility list, switched off. The user flips
    /// one switch.
    case systemPrompt
    /// macOS 27.3 and later. UNVERIFIED, from beta reports: the system sheet
    /// no longer appears, Origami is not added to any list, and the deep
    /// link into System Settings may do nothing. The user adds Origami by
    /// hand, so Origami shows the steps itself.
    case manualSteps

    /// The first release with the manual flow.
    static let firstManualVersion = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    /// Launch argument that forces a flow, for screenshots and for trying
    /// the manual steps on an older macOS:
    ///
    ///     -OrigamiPermissionFlow manualSteps
    static let overrideKey = "OrigamiPermissionFlow"

    /// The flow for a given macOS version. The one place the version is
    /// compared; everything else asks this.
    static func flow(for version: OperatingSystemVersion, override: String? = nil) -> PermissionFlow {
        if let override, let forced = PermissionFlow(rawValue: override) { return forced }
        let first = firstManualVersion
        if version.majorVersion != first.majorVersion {
            return version.majorVersion > first.majorVersion ? .manualSteps : .systemPrompt
        }
        return version.minorVersion >= first.minorVersion ? .manualSteps : .systemPrompt
    }

    /// The flow on this Mac.
    static var current: PermissionFlow {
        flow(for: ProcessInfo.processInfo.operatingSystemVersion,
             override: UserDefaults.standard.string(forKey: overrideKey))
    }
}
