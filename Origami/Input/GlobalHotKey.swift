// SPDX-License-Identifier: GPL-3.0-or-later
//
// A system-wide keyboard shortcut, through Carbon's hot keys: the one API
// for this that needs no permission and no event tap. macOS delivers the
// key to Origami instead of to the app in front.

import Carbon
import Foundation

/// One registered shortcut. It is registered for as long as the object
/// lives: letting go of it, or calling `unregister`, gives the keys back.
///
/// Use on the main thread.
final class GlobalHotKey {
    enum Failure: Error, Equatable {
        /// macOS refused: another shortcut already has these keys.
        case unavailable(OSStatus)
    }

    /// Shared by every hot key of this app: "Orig".
    private static let signature: OSType = 0x4F72_6967
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handler: EventHandlerRef?

    private let id: UInt32
    private var reference: EventHotKeyRef?

    /// Registers `keyCode` with `carbonModifiers` (`cmdKey`, `optionKey`…).
    /// `action` runs on the main thread each time the shortcut is pressed.
    init(keyCode: Int, carbonModifiers: UInt32, action: @escaping () -> Void) throws {
        GlobalHotKey.installHandler()
        id = GlobalHotKey.nextID
        GlobalHotKey.nextID += 1

        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode),
                                         carbonModifiers,
                                         EventHotKeyID(signature: GlobalHotKey.signature, id: id),
                                         GetEventDispatcherTarget(),
                                         0,
                                         &reference)
        guard status == noErr, let reference else {
            throw Failure.unavailable(status)
        }
        self.reference = reference
        GlobalHotKey.actions[id] = action
    }

    deinit {
        unregister()
    }

    func unregister() {
        GlobalHotKey.actions[id] = nil
        if let reference {
            UnregisterEventHotKey(reference)
            self.reference = nil
        }
    }

    /// One handler for the whole app, installed the first time a shortcut is
    /// registered and kept: it costs nothing while no hot key exists.
    private static func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let status = GetEventParameter(event,
                                           EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID),
                                           nil,
                                           MemoryLayout<EventHotKeyID>.size,
                                           nil,
                                           &pressed)
            guard status == noErr, pressed.signature == GlobalHotKey.signature,
                  let action = GlobalHotKey.actions[pressed.id] else {
                return OSStatus(eventNotHandledErr)
            }
            action()
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

extension KeyShortcut {
    /// The modifiers as Carbon's hot keys want them.
    var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }

    /// Whether one of the system's own shortcuts (Mission Control, Spotlight,
    /// screenshots…: the ones listed in System Settings › Keyboard) has
    /// these keys and is switched on.
    var isUsedBySystem: Bool {
        var copied: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&copied) == noErr, let array = copied?.takeRetainedValue(),
              let list = (array as NSArray) as? [[String: Any]] else { return false }
        let relevant = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        return list.contains { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let held = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return false }
            return code == keyCode && UInt32(truncatingIfNeeded: held) & relevant == carbonModifiers
        }
    }
}

/// Reads the current keyboard layout, so a shortcut is shown with the
/// character printed on the user's own keys.
enum KeyboardLayout {
    /// The character the key with `keyCode` produces by itself, or `nil`
    /// when the layout cannot say (some input methods have no key table).
    static func character(forKeyCode keyCode: Int) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status: OSStatus = data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(layout,
                                  UInt16(truncatingIfNeeded: keyCode),
                                  UInt16(kUCKeyActionDisplay),
                                  0,
                                  UInt32(LMGetKbdType()),
                                  OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                                  &deadKeys,
                                  characters.count,
                                  &length,
                                  &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
