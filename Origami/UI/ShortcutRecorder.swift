// SPDX-License-Identifier: GPL-3.0-or-later
//
// The control in Settings that records the keyboard shortcut for "Set exact
// size": click it (or press Space on it), then press the keys.

import AppKit
import SwiftUI

/// Listens to the keyboard while the control is recording.
final class ShortcutRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false
    /// The modifiers held right now, shown while recording.
    @Published private(set) var held: ModifierCombo = []
    @Published private(set) var refusal: ShortcutRecording.Refusal?

    private let settings: AppSettings
    private let state: AppState
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    /// When a click ended the recording: the click on the control itself
    /// must not then start it again.
    private var endedByClick = Date.distantPast

    init(settings: AppSettings, state: AppState) {
        self.settings = settings
        self.state = state
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// The control was clicked, or pressed with Space.
    func toggle() {
        if isRecording {
            stop()
        } else if Date().timeIntervalSince(endedByClick) > 0.3 {
            start()
        }
    }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        refusal = nil
        held = ModifierCombo(eventFlags: NSEvent.modifierFlags).intersection(KeyShortcut.allowedModifiers)
        state.isRecordingShortcut = true
        // A local monitor sees a key before the menu bar does, so ⌘Q and
        // ⌘W can be recorded (and warned about) and do not quit or close.
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            })
        }
    }

    func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        isRecording = false
        held = []
        refusal = nil
        state.isRecordingShortcut = false
    }

    func clear() {
        stop()
        if settings.sizeShortcut != nil { settings.sizeShortcut = nil }
    }

    func useSuggestion() {
        stop()
        settings.sizeShortcut = KeyShortcut.suggested
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            guard !event.isARepeat else { return nil }
            let keyCode = Int(event.keyCode)
            switch ShortcutRecording.keyPressed(keyCode, modifiers: ModifierCombo(eventFlags: event.modifierFlags)) {
            case .pending:
                return nil
            case .cancelled:
                stop()
                // Tab goes on to move the focus; Esc ends here.
                return keyCode == KeyCode.tab ? event : nil
            case .cleared:
                clear()
                return nil
            case .recorded(let shortcut):
                stop()
                settings.sizeShortcut = shortcut
                return nil
            case .refused(let reason):
                refusal = reason
                return nil
            }
        case .flagsChanged:
            held = ModifierCombo(eventFlags: event.modifierFlags).intersection(KeyShortcut.allowedModifiers)
            switch ShortcutRecording.modifiersChanged(held, activation: settings.modifiers) {
            case .refused(let reason):
                refusal = reason
            default:
                if refusal == .activationKeysAlone { refusal = nil }
            }
            return event
        default:
            // A click anywhere ends the recording and is otherwise an
            // ordinary click.
            endedByClick = Date()
            stop()
            return event
        }
    }
}

/// The row in Settings › Gestures › Window sizes.
struct ShortcutRecorderRow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var state: AppState
    @StateObject private var recorder: ShortcutRecorderModel

    init(settings: AppSettings, state: AppState) {
        self.settings = settings
        self.state = state
        _recorder = StateObject(wrappedValue: ShortcutRecorderModel(settings: settings, state: state))
    }

    private static let translator: KeyShortcut.KeyTranslator = { KeyboardLayout.character(forKeyCode: $0) }

    var body: some View {
        let caption = self.caption
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Exact size shortcut")
                Spacer(minLength: 8)
                Button(action: { recorder.toggle() }) {
                    Text(verbatim: fieldText)
                        .foregroundColor(settings.sizeShortcut == nil || recorder.isRecording ? .secondary : .primary)
                        .frame(minWidth: 130)
                        // ⌃⌥⇧⌘ and the key read left to right in every language.
                        .environment(\.layoutDirection, .leftToRight)
                }
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(recorder.isRecording ? 0.9 : 0), lineWidth: 2))
                .accessibilityLabel(Text("Exact size shortcut"))
                .accessibilityValue(Text(spokenValue))
                .accessibilityHint(Text("Records a new shortcut."))
                .help(Text("Click, then press the keys for the shortcut."))

                if settings.sizeShortcut != nil {
                    Button(action: { recorder.clear() }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Clear shortcut"))
                    .help(Text("Clear shortcut"))
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(caption.text)
                    .font(.footnote)
                    .foregroundColor(caption.isWarning ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                SettingHelpButton(help: SettingHelp.content(for: .sizeShortcut, keys: settings.modifiers.symbols),
                                  modifiers: settings.modifiers)
                if settings.sizeShortcut == nil, !recorder.isRecording {
                    Spacer(minLength: 8)
                    Button(action: { recorder.useSuggestion() }) {
                        Text(suggestionTitle)
                    }
                    .buttonStyle(.link)
                    .font(.footnote)
                }
            }
        }
        .padding(.vertical, 2)
        .onDisappear { recorder.stop() }
    }

    private var suggestionTitle: String {
        let keys = KeyShortcut.suggested.displayString(translator: Self.translator)
        return String(localized: "Use \(keys)")
    }

    private var fieldText: String {
        if recorder.isRecording {
            return recorder.held.isEmpty ? String(localized: "Press shortcut…") : recorder.held.symbols + "…"
        }
        return settings.sizeShortcut?.displayString(translator: Self.translator) ?? String(localized: "Record Shortcut")
    }

    private var spokenValue: String {
        if recorder.isRecording { return String(localized: "Recording") }
        return settings.sizeShortcut?.spokenName(translator: Self.translator) ?? String(localized: "Not set")
    }

    private var caption: (text: String, isWarning: Bool) {
        if recorder.isRecording {
            switch recorder.refusal {
            case .some(.needsModifier):
                return (String(localized: "Include Control, Option or Command."), true)
            case .some(.activationKeysAlone):
                let keys = settings.modifiers.symbols
                return (String(localized: "\(keys) alone starts Origami's gestures. Add a key."), true)
            case .none:
                return (String(localized: "Press the keys for the shortcut. Esc cancels, Delete removes it."), false)
            }
        }
        guard let shortcut = settings.sizeShortcut else {
            return (String(localized: "Opens the panel for typing a size, from any app. Not set yet."), false)
        }
        let keys = shortcut.displayString(translator: Self.translator)
        if state.sizeShortcutIsUnavailable {
            return (String(localized: "macOS did not accept \(keys), usually because another app uses it. Choose another shortcut."), true)
        }
        if shortcut.isCommonlyReserved || shortcut.isUsedBySystem {
            return (String(localized: "\(keys) already does something in macOS or in most apps. As this shortcut it would stop doing that."), true)
        }
        return (String(localized: "Press \(keys) in any app to type a size for the window under the pointer."), false)
    }
}
