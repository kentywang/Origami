// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GestureSettingsTab: View {
    let env: UIEnvironment
    @ObservedObject var settings: AppSettings
    @ObservedObject var testPad: PracticeModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Per-key shake counters, keyed by the key's raw value.
    @State private var shakes: [Int: CGFloat] = [:]
    @State private var flashingKey: Int?
    @State private var showsRefusal = false
    @State private var refusalToken = 0

    private static let speedRange: ClosedRange<Double> = 0.5...2.0

    init(env: UIEnvironment, testPad: PracticeModel) {
        self.env = env
        self.settings = env.settings
        self.testPad = testPad
    }

    var body: some View {
        Form {
            Section {
                keyChooser
            } header: {
                Text("Hold to activate")
            }

            Section {
                speedControls
            } header: {
                Text("Speed")
            }

            Section {
                Toggle(isOn: $settings.snapToEdges) {
                    SettingLabel("Snap to screen edges",
                                 caption: "Move a window to a screen edge to fill that half, or to a corner for a quarter.",
                                 help: help(.snapToEdges),
                                 modifiers: settings.modifiers)
                }
                Toggle(isOn: $settings.singleAxisResize) {
                    SettingLabel("Resize one direction at a time",
                                 caption: "Pinch sideways to change only the width, or up and down for only the height.",
                                 help: help(.singleAxis),
                                 modifiers: settings.modifiers)
                }
                Toggle(isOn: $settings.threeFingerSwipes) {
                    SettingLabel("Three-finger swipes",
                                 caption: "Hold \(settings.modifiers.symbols) and swipe: left or right for half the screen, up to fill it, down to put the window back.",
                                 help: help(.swipes),
                                 modifiers: settings.modifiers)
                }
                Toggle(isOn: $settings.mouseFallback) {
                    SettingLabel("Use with a mouse",
                                 caption: "Hold \(settings.modifiers.symbols), then drag with the left button to move a window or with the right button to resize it.",
                                 help: help(.mouse),
                                 modifiers: settings.modifiers)
                }
            }

            Section {
                SizePresetsEditor(settings: settings)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Sizes offered in the Origami menu, and when you click the size shown after resizing.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    SettingHelpButton(help: help(.exactSize), modifiers: settings.modifiers)
                }
                ShortcutRecorderRow(settings: settings, state: env.state)
            } header: {
                Text("Window sizes")
            }

            Section {
                IgnoredAppsEditor(settings: settings)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Origami does nothing while the pointer is over these apps' windows.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    SettingHelpButton(help: help(.ignoredApps), modifiers: settings.modifiers)
                }
            } header: {
                Text("Ignored apps")
            }
        }
        .origamiGroupedForm()
        // As tall as the window: shorter than the pane's own height on a
        // screen where that would reach under the Dock.
        .frame(width: SettingsTab.gestures.contentSize.width)
        .frame(maxHeight: SettingsTab.gestures.contentSize.height)
        .onDisappear {
            testPad.setPracticing(false)
        }
    }

    private func help(_ topic: SettingHelp.Topic) -> SettingHelp {
        SettingHelp.content(for: topic, keys: settings.modifiers.symbols)
    }

    // MARK: Keys

    private var keyChooser: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(ModifierCombo.capOrder, id: \.rawValue) { key in
                    Toggle(isOn: binding(for: key)) {
                        Text(key.symbols)
                    }
                    .toggleStyle(KeyCapToggleStyle(glyph: key.symbols,
                                                   flashRed: flashingKey == key.rawValue))
                    .modifier(ShakeEffect(animatableData: shakes[key.rawValue] ?? 0))
                    .accessibilityLabel(Text(key.spokenName))
                }
            }
            // Key caps keep Apple's order, fn ⌃ ⌥ ⇧ ⌘, in right-to-left languages.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Keys to hold"))

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(keyCaption)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                SettingHelpButton(help: help(.keys), modifiers: settings.modifiers)
            }
        }
        .padding(.vertical, 2)
    }

    private var keyCaption: String {
        if showsRefusal {
            return String(localized: "Origami needs at least two keys, so it doesn't trigger while you type.")
        }
        return String(localized: "Hold \(settings.modifiers.symbols) and touch the trackpad.")
    }

    private func binding(for key: ModifierCombo) -> Binding<Bool> {
        Binding(
            get: { settings.modifiers.contains(key) },
            set: { isOn in setKey(key, isOn: isOn) }
        )
    }

    private func setKey(_ key: ModifierCombo, isOn: Bool) {
        var combo = settings.modifiers
        if isOn {
            combo.insert(key)
        } else {
            // Never fewer than two modifiers.
            guard combo.contains(key) else { return }
            if combo.keys.count <= 2 {
                refuse(key)
                return
            }
            combo.remove(key)
        }
        showsRefusal = false
        settings.modifiers = combo
    }

    private func refuse(_ key: ModifierCombo) {
        refusalToken += 1
        let token = refusalToken
        showsRefusal = true

        if reduceMotion {
            flashingKey = key.rawValue
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if flashingKey == key.rawValue { flashingKey = nil }
            }
        } else {
            withAnimation(.linear(duration: 0.3)) {
                shakes[key.rawValue] = (shakes[key.rawValue] ?? 0) + 1
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if refusalToken == token { showsRefusal = false }
        }
    }

    // MARK: Speed

    private var speedIsDefault: Bool {
        settings.moveSensitivity == 1.0 && settings.resizeSensitivity == 1.0
    }

    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            speedSlider(title: "Move",
                        spoken: "Move speed",
                        value: $settings.moveSensitivity)
            speedSlider(title: "Resize",
                        spoken: "Resize speed",
                        value: $settings.resizeSensitivity)

            HStack {
                Text("Hold \(settings.modifiers.symbols) here to test.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                SettingHelpButton(help: help(.speed), modifiers: settings.modifiers)
                Spacer()
                if !speedIsDefault {
                    Button(action: { settings.resetGestureTuning() }) {
                        Text("Reset")
                    }
                    .buttonStyle(.link)
                    .transition(reduceMotion
                                ? AnyTransition.opacity
                                : AnyTransition.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
                }
            }
            .animation(OrigamiMotion.fade, value: speedIsDefault)

            PracticeStage(model: testPad, state: env.state, modifiers: settings.modifiers)
                .frame(height: 96)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onHover { hovering in
                    // Real gestures are only borrowed while the pointer is on the pad.
                    testPad.setPracticing(hovering)
                }
        }
        .padding(.vertical, 2)
    }

    private func speedSlider(title: LocalizedStringKey,
                             spoken: LocalizedStringKey,
                             value: Binding<Double>) -> some View {
        Slider(value: value, in: GestureSettingsTab.speedRange, step: 0.25) {
            Text(title)
        } minimumValueLabel: {
            Text("Slow").font(.footnote).foregroundColor(.secondary)
        } maximumValueLabel: {
            Text("Fast").font(.footnote).foregroundColor(.secondary)
        }
        .accessibilityLabel(Text(spoken))
        .accessibilityValue(Text("\(value.wrappedValue, specifier: "%.2f") times"))
    }
}

// MARK: - Window sizes

/// The list of size presets: rename in place, remove with the minus button,
/// add by typing a size such as "1280 × 800".
struct SizePresetsEditor: View {
    @ObservedObject var settings: AppSettings
    @State private var newSize = ""
    @State private var refused = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(settings.sizePresets) { preset in
                        row(preset)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 110)
            .overlay {
                if settings.sizePresets.isEmpty {
                    Text("No sizes yet.")
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            HStack(spacing: 6) {
                TextField(text: $newSize, prompt: Text("Add a size, for example 1280 × 800")) {
                    Text("Add a size, for example 1280 × 800")
                }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit { add() }
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.red.opacity(refused ? 0.8 : 0), lineWidth: 1))
                    .accessibilityLabel(Text("Add a size, for example 1280 × 800"))
                Button(action: { add() }) {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(settings.sizePresets.count >= SizePreset.limit)
                .accessibilityLabel(Text("Add this size"))
                .help(Text("Add this size"))
            }
            .padding(4)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(shape)
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
    }

    private func row(_ preset: SizePreset) -> some View {
        HStack(spacing: 8) {
            // In a grouped form a text field's title is drawn beside it as
            // a label, so it is hidden. An unnamed size shows its aspect
            // ratio, quietly, where a name would go; "Name" on every row
            // looked like a form left unfilled.
            TextField(text: name(of: preset),
                      prompt: preset.aspectRatio.map { Text(verbatim: $0).foregroundColor(Color(nsColor: .tertiaryLabelColor)) }) {
                Text("Name")
            }
            .labelsHidden()
            .textFieldStyle(.plain)
            .accessibilityLabel(Text("Name"))
            Text(verbatim: ExactSize.label(width: preset.width, height: preset.height))
                .font(.callout.monospacedDigit())
                .foregroundColor(.secondary)
                // Width × height reads left to right in every language.
                .environment(\.layoutDirection, .leftToRight)
            Button(action: { remove(preset) }) {
                Image(systemName: "minus.circle")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Remove this size"))
            .help(Text("Remove this size"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    private func name(of preset: SizePreset) -> Binding<String> {
        Binding(
            get: { settings.sizePresets.first { $0.id == preset.id }?.name ?? "" },
            set: { newName in
                guard let index = settings.sizePresets.firstIndex(where: { $0.id == preset.id }),
                      settings.sizePresets[index].name != newName else { return }
                settings.sizePresets[index].name = newName
            }
        )
    }

    private func remove(_ preset: SizePreset) {
        settings.sizePresets = settings.sizePresets.filter { $0.id != preset.id }
    }

    private func add() {
        guard let size = ExactSize.parse(newSize) else {
            refused = !newSize.trimmingCharacters(in: .whitespaces).isEmpty
            return
        }
        let preset = SizePreset(width: size.width, height: size.height)
        let list = SizePreset.sanitized(settings.sizePresets + [preset])
        // A size that is too small, or already in the list, changes nothing.
        refused = list == settings.sizePresets
        if !refused {
            settings.sizePresets = list
            newSize = ""
        }
    }
}

// MARK: - Ignored apps

struct IgnoredAppsEditor: View {
    @ObservedObject var settings: AppSettings
    @State private var selection: String?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                    IgnoredAppRow(bundleID: bundleID)
                }
            }
            .frame(height: 100)
            .overlay {
                if settings.excludedBundleIDs.isEmpty {
                    Text("Origami works in every app.")
                        .foregroundColor(.secondary)
                }
            }
            .onDeleteCommand { removeSelected() }

            Divider()

            HStack(spacing: 2) {
                Button(action: { addApps() }) {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Add an app to ignore"))
                .help(Text("Add an app to ignore"))

                Button(action: { removeSelected() }) {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .disabled(selection == nil)
                .accessibilityLabel(Text("Remove the selected app"))
                .help(Text("Remove the selected app"))

                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(4)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(shape)
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [UTType.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = String(localized: "Ignore")
        panel.message = String(localized: "Choose apps Origami should leave alone.")

        guard panel.runModal() == .OK else { return }

        var list = settings.excludedBundleIDs
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty else { continue }
            if !list.contains(bundleID) {
                list.append(bundleID)
            }
        }
        if list != settings.excludedBundleIDs {
            settings.excludedBundleIDs = list
        }
    }

    private func removeSelected() {
        guard let selected = selection else { return }
        selection = nil
        settings.excludedBundleIDs = settings.excludedBundleIDs.filter { $0 != selected }
    }
}

struct IgnoredAppRow: View {
    let bundleID: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack(spacing: 8) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(FileManager.default.displayName(atPath: url.path))
            } else {
                Image(systemName: "app.dashed")
                    .frame(width: 16, height: 16)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                Text(bundleID)
            }
        }
    }
}
