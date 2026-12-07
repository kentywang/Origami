// SPDX-License-Identifier: GPL-3.0-or-later
//
// Finding the window under the pointer by walking up the accessibility tree
// follows the approach of Keith Smiley's ModMove (MIT, see ModMoveLicense).

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Thin, leak-free wrappers over the C Accessibility API. Every value is
/// read into a Swift-managed reference or a stack variable; nothing is
/// allocated by hand.
enum AX {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        (attribute(element, name) as? NSNumber)?.boolValue
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let value = attribute(element, name), CFGetTypeID(value) == CFArrayGetTypeID() else {
            return []
        }
        let array = value as! CFArray
        var result: [AXUIElement] = []
        for index in 0..<CFArrayGetCount(array) {
            guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
            let item = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
            if CFGetTypeID(item) == AXUIElementGetTypeID() {
                result.append(item as! AXUIElement)
            }
        }
        return result
    }

    static func point(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let value = axValue(element, name, type: .cgPoint) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    static func size(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let value = axValue(element, name, type: .cgSize) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    private static func axValue(_ element: AXUIElement, _ name: String, type: AXValueType) -> AXValue? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let typed = value as! AXValue
        return AXValueGetType(typed) == type ? typed : nil
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ name: String, point: CGPoint) -> AXError {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return .failure }
        return AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ name: String, size: CGSize) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ name: String, bool: Bool) -> AXError {
        let value: CFBoolean = bool ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else {
            return false
        }
        return settable.boolValue
    }

    static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
}

/// A window in another app that Origami may move and resize.
final class AXWindow: WindowHandle {
    /// How long one call to the target app may take before it is abandoned.
    /// Keeps a hung app from holding up the gesture.
    static let messagingTimeout: Float = 0.25

    static let fullScreenAttribute = "AXFullScreen"
    static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"

    /// Apps whose "windows" are system furniture, not things to rearrange.
    static let systemBundleIDs: Set<String> = [
        "com.apple.dock",
        "com.apple.WindowManager",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver",
        "com.apple.Spotlight",
        "com.apple.loginwindow",
        "com.apple.screencaptureui",
        "com.apple.ScreenSaver.Engine",
    ]

    let element: AXUIElement
    let application: AXUIElement
    let pid: pid_t
    let bundleID: String?
    let canMove: Bool
    let canResize: Bool

    private var restoreEnhancedUserInterface = false

    private init(element: AXUIElement, pid: pid_t, bundleID: String?) {
        self.element = element
        self.pid = pid
        self.bundleID = bundleID
        application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, AXWindow.messagingTimeout)
        AXUIElementSetMessagingTimeout(element, AXWindow.messagingTimeout)
        canMove = AX.isSettable(element, kAXPositionAttribute)
        canResize = AX.isSettable(element, kAXSizeAttribute)
    }

    // MARK: - Lookup

    private static let systemWide: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        // Bounds the hit test, which is answered by whichever app is under
        // the pointer.
        AXUIElementSetMessagingTimeout(element, 0.5)
        return element
    }()

    /// The window under `point` (Accessibility coordinates), or `nil` when
    /// there is nothing there Origami should touch: the desktop, the Dock,
    /// the menu bar, a full-screen window, one of Origami's own windows, or
    /// an app the user has excluded.
    static func window(at point: CGPoint, excluding excludedBundleIDs: Set<String>) -> AXWindow? {
        window(at: point, excluding: excludedBundleIDs, screens: ScreenLayout(), stage: StageManagerState())
    }

    /// As above, and also leaves the Stage Manager strip alone.
    ///
    /// The thumbnails in the strip belong to the WindowManager process,
    /// which is one of `systemBundleIDs`, so a hit test that lands on one is
    /// already turned away below. The extra check here covers the fallback
    /// lookup, which works from window bounds and could otherwise pick up a
    /// window lying behind the strip. It is a heuristic (see
    /// `StageManagerState.stripZone`), applied only where the accessibility
    /// hit test found nothing.
    static func window(at point: CGPoint,
                       excluding excludedBundleIDs: Set<String>,
                       screens: ScreenLayout,
                       stage: StageManagerState) -> AXWindow? {
        var found = windowElement(at: point)
        if found == nil, !stage.isOverStrip(point, screens: screens) {
            found = fallbackWindowElement(at: point)
        }
        guard let element = found else { return nil }
        guard let pid = AX.pid(of: element), pid != ProcessInfo.processInfo.processIdentifier else { return nil }

        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        if let bundleID {
            if systemBundleIDs.contains(bundleID) || excludedBundleIDs.contains(bundleID) { return nil }
        }
        guard isOrdinaryWindow(element) else { return nil }
        if AX.bool(element, fullScreenAttribute) == true { return nil }

        let window = AXWindow(element: element, pid: pid, bundleID: bundleID)
        guard window.canMove || window.canResize else { return nil }
        return window
    }

    /// The front window of the app with `pid`, for "Set exact size" when
    /// there is no window Origami has just touched: the focused window, or
    /// failing that the main one. `nil` for Origami itself, system apps,
    /// excluded apps, full-screen windows and windows that cannot be resized.
    static func frontWindow(ofApplication pid: pid_t, excluding excludedBundleIDs: Set<String>) -> AXWindow? {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        if let bundleID {
            if systemBundleIDs.contains(bundleID) || excludedBundleIDs.contains(bundleID) { return nil }
        }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        guard let element = AX.element(application, kAXFocusedWindowAttribute)
                ?? AX.element(application, kAXMainWindowAttribute) else { return nil }
        guard isOrdinaryWindow(element) else { return nil }
        if AX.bool(element, fullScreenAttribute) == true { return nil }
        let window = AXWindow(element: element, pid: pid, bundleID: bundleID)
        return window.canResize ? window : nil
    }

    /// Whether the window can still be given a size: it exists, answers, and
    /// is not full screen or minimised.
    var isUsableForSizing: Bool {
        guard canResize, currentFrame() != nil else { return false }
        if AX.bool(element, AXWindow.fullScreenAttribute) == true { return false }
        if AX.bool(element, kAXMinimizedAttribute) == true { return false }
        return true
    }

    private static func windowElement(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              let start = hit else { return nil }
        if AX.string(start, kAXRoleAttribute) == kAXWindowRole { return start }
        // Most elements name their window directly.
        if let window = AX.element(start, kAXWindowAttribute),
           AX.string(window, kAXRoleAttribute) == kAXWindowRole {
            return window
        }
        // Otherwise walk up. Bounded, in case an app reports a cycle.
        var current = start
        for _ in 0..<64 {
            guard let parent = AX.element(current, kAXParentAttribute) else { return nil }
            if AX.string(parent, kAXRoleAttribute) == kAXWindowRole { return parent }
            current = parent
        }
        return nil
    }

    /// For apps whose content does not answer accessibility hit tests: find
    /// the topmost ordinary window under the point from the window server's
    /// list, then match it to one of the owning app's accessibility windows
    /// by frame.
    private static func fallbackWindowElement(at point: CGPoint) -> AXUIElement? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard let boundsValue = info[kCGWindowBounds as String],
                  let bounds = CGRect(dictionaryRepresentation: boundsValue as! CFDictionary),
                  bounds.contains(point) else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            // The first window under the point decides. If it is not an
            // ordinary one (menu bar, Dock, an overlay), there is no target.
            guard layer == 0, let pidNumber = info[kCGWindowOwnerPID as String] as? NSNumber else { return nil }
            let application = AXUIElementCreateApplication(pidNumber.int32Value)
            AXUIElementSetMessagingTimeout(application, messagingTimeout)
            return AX.elements(application, kAXWindowsAttribute).first { candidate in
                guard let origin = AX.point(candidate, kAXPositionAttribute),
                      let size = AX.size(candidate, kAXSizeAttribute) else { return false }
                return abs(origin.x - bounds.minX) <= 2 && abs(origin.y - bounds.minY) <= 2
                    && abs(size.width - bounds.width) <= 2 && abs(size.height - bounds.height) <= 2
            }
        }
        return nil
    }

    private static func isOrdinaryWindow(_ element: AXUIElement) -> Bool {
        guard AX.string(element, kAXRoleAttribute) == kAXWindowRole else { return false }
        guard let subrole = AX.string(element, kAXSubroleAttribute) else {
            // Some apps leave the subrole out. Accept those as windows.
            return true
        }
        let accepted: Set<String> = [
            kAXStandardWindowSubrole,
            kAXDialogSubrole,
            kAXFloatingWindowSubrole,
            kAXUnknownSubrole,
        ]
        return accepted.contains(subrole)
    }

    // MARK: - WindowHandle

    func currentFrame() -> CGRect? {
        guard let origin = AX.point(element, kAXPositionAttribute),
              let size = AX.size(element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    @discardableResult
    func setOrigin(_ origin: CGPoint) -> Bool {
        let result = AX.set(element, kAXPositionAttribute, point: origin)
        if result != .success { Diagnostics.log(.accessibilityError(.move, code: result.rawValue)) }
        return result == .success
    }

    @discardableResult
    func setSize(_ size: CGSize) -> Bool {
        let result = AX.set(element, kAXSizeAttribute, size: size)
        if result != .success { Diagnostics.log(.accessibilityError(.resize, code: result.rawValue)) }
        return result == .success
    }

    // MARK: - Gesture lifecycle

    /// Apps with "enhanced user interface" on (set by VoiceOver and by some
    /// Chromium and Electron apps) animate every frame change, which makes a
    /// live gesture lag badly. Turn it off for the length of the gesture.
    func suspendEnhancedUserInterface() {
        guard AX.bool(application, AXWindow.enhancedUserInterfaceAttribute) == true else { return }
        if AX.set(application, AXWindow.enhancedUserInterfaceAttribute, bool: false) == .success {
            restoreEnhancedUserInterface = true
        }
    }

    func resumeEnhancedUserInterface() {
        guard restoreEnhancedUserInterface else { return }
        restoreEnhancedUserInterface = false
        AX.set(application, AXWindow.enhancedUserInterfaceAttribute, bool: true)
    }

    /// Brings the window, and its app, to the front. Call once per gesture.
    func raise() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AX.set(element, kAXMainAttribute, bool: true)
        let pid = self.pid
        DispatchQueue.main.async {
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isActive else { return }
            app.activate(options: [])
        }
    }
}
