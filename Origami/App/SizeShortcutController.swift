// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation

/// Keeps the keyboard shortcut for "Set exact size" registered with macOS:
/// registers the one in Settings, registers again when it changes, lets go
/// of it when it is cleared and while Settings is recording a new one.
///
/// Use on the main thread.
final class SizeShortcutController {
    private let state: AppState
    private let onPress: () -> Void
    private var hotKey: GlobalHotKey?
    private var cancellable: AnyCancellable?

    init(settings: AppSettings, state: AppState, onPress: @escaping () -> Void) {
        self.state = state
        self.onPress = onPress
        cancellable = settings.$sizeShortcut
            .combineLatest(state.$isRecordingShortcut)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] shortcut, isRecording in
                self?.register(shortcut, suspended: isRecording)
            }
    }

    private func register(_ shortcut: KeyShortcut?, suspended: Bool) {
        // Gives the previous keys back before asking for the new ones.
        hotKey = nil
        guard let shortcut else {
            report(unavailable: false)
            return
        }
        guard !suspended else { return }
        do {
            let press = onPress
            hotKey = try GlobalHotKey(keyCode: shortcut.keyCode, carbonModifiers: shortcut.carbonModifiers) {
                // Out of the system's event handler before anything opens.
                DispatchQueue.main.async(execute: press)
            }
            report(unavailable: false)
        } catch {
            report(unavailable: true)
        }
    }

    private func report(unavailable: Bool) {
        // Settings may be in the middle of an update when the shortcut
        // changes, so the result is published on the next turn.
        DispatchQueue.main.async { [state] in
            if state.sizeShortcutIsUnavailable != unavailable {
                state.sizeShortcutIsUnavailable = unavailable
            }
        }
    }
}
