// SPDX-License-Identifier: GPL-3.0-or-later
//
// "Set exact size": a small floating panel with a width and a height to
// type. It opens under the gesture indicator when the size shown there is
// clicked, or from "Custom Size…" in the menu.

import AppKit
import Combine
import SwiftUI

/// State of the panel. The decisions (what is valid, what to say) are here
/// so they can be tested without a window.
final class ExactSizeModel: ObservableObject {
    enum Message: Equatable {
        case problem(ExactSize.Problem)
        /// The app gave the window another size than the one asked for.
        case accepted(width: Int, height: Int)
        case noWindow
        /// Opened by the keyboard shortcut while Origami cannot resize
        /// anything: it says why.
        case obstacle(SizeShortcut.Obstacle)
    }

    enum Field: Hashable {
        case width, height
    }

    @Published var widthText = ""
    @Published var heightText = ""
    @Published var keepsProportions = false
    @Published private(set) var message: Message?
    @Published private(set) var hasTarget = false

    /// The proportions kept while the lock is on: the window's own.
    private(set) var reference = CGSize.zero

    private let settings: AppSettings
    /// Asks the app to resize the target; answers with the frame it has
    /// afterwards.
    private let apply: (CGSize, @escaping (CGRect?) -> Void) -> Void
    /// Called when the panel has done its work and should close.
    var onDone: (() -> Void)?

    init(settings: AppSettings, apply: @escaping (CGSize, @escaping (CGRect?) -> Void) -> Void) {
        self.settings = settings
        self.apply = apply
    }

    var presets: [SizePreset] { settings.sizePresets }

    /// Fills the fields with the target's size, or says there is none.
    func load(_ target: ExactSizeTarget?) {
        if let target {
            let width = Int(target.frame.width.rounded())
            let height = Int(target.frame.height.rounded())
            widthText = String(width)
            heightText = String(height)
            reference = CGSize(width: width, height: height)
            hasTarget = true
            message = nil
        } else {
            hasTarget = false
            message = .noWindow
        }
    }

    /// Nothing can be resized at the moment: says why, in place of a size.
    func explain(_ obstacle: SizeShortcut.Obstacle) {
        hasTarget = false
        message = .obstacle(obstacle)
    }

    /// Whether the message is a plain statement and not something to fix
    /// in the fields.
    var messageIsCalm: Bool {
        switch message {
        case .some(.noWindow), .some(.obstacle): return true
        default: return false
        }
    }

    /// With the lock on, typing in one field fills in the other.
    func edited(_ field: Field) {
        guard keepsProportions else { return }
        switch field {
        case .width:
            guard let width = ExactSize.parseDimension(widthText),
                  let height = ExactSize.height(forWidth: width, keeping: reference) else { return }
            let text = String(height)
            if heightText != text { heightText = text }
        case .height:
            guard let height = ExactSize.parseDimension(heightText),
                  let width = ExactSize.width(forHeight: height, keeping: reference) else { return }
            let text = String(width)
            if widthText != text { widthText = text }
        }
    }

    /// Turning the lock on keeps the proportions of what is in the fields.
    func proportionsToggled() {
        guard keepsProportions, case .success(let size) = ExactSize.validated(width: widthText, height: heightText) else {
            return
        }
        reference = size
    }

    func choose(_ preset: SizePreset) {
        widthText = String(preset.width)
        heightText = String(preset.height)
        reference = preset.size
        submit()
    }

    /// Return, or the Apply button.
    func submit() {
        guard hasTarget else { return }
        switch ExactSize.validated(width: widthText, height: heightText) {
        case .failure(let problem):
            message = .problem(problem)
        case .success(let size):
            message = nil
            apply(size) { [weak self] frame in
                self?.applied(requested: size, frame: frame)
            }
        }
    }

    private func applied(requested: CGSize, frame: CGRect?) {
        guard let frame else {
            hasTarget = false
            message = .noWindow
            return
        }
        let width = Int(frame.width.rounded())
        let height = Int(frame.height.rounded())
        widthText = String(width)
        heightText = String(height)
        if ExactSize.matches(frame.size, requested) {
            message = nil
            onDone?()
        } else {
            // The screen or the app set a limit: stay open and say what
            // the window really got.
            message = .accepted(width: width, height: height)
        }
    }

    /// Whether the size in the fields could be added to the presets.
    var canAddPreset: Bool {
        guard case .success(let size) = ExactSize.validated(width: widthText, height: heightText) else { return false }
        let preset = SizePreset(width: Int(size.width), height: Int(size.height))
        return !settings.sizePresets.contains { $0.id == preset.id }
            && settings.sizePresets.count < SizePreset.limit
    }

    func addPreset() {
        guard canAddPreset,
              case .success(let size) = ExactSize.validated(width: widthText, height: heightText) else { return }
        settings.sizePresets = SizePreset.sanitized(
            settings.sizePresets + [SizePreset(width: Int(size.width), height: Int(size.height))])
        objectWillChange.send()
    }

    var messageText: String? {
        switch message {
        case .none:
            return nil
        case .some(.problem(.notANumber)):
            return String(localized: "Enter a width and a height as numbers.")
        case .some(.problem(.tooSmall)):
            return String(localized: "The smallest size is \(Int(ExactSize.minimum.width)) × \(Int(ExactSize.minimum.height)).")
        case .some(.accepted(let width, let height)):
            return String(localized: "The window is now \(width) × \(height).")
        case .some(.noWindow):
            return String(localized: "There is no window to resize.")
        case .some(.obstacle(.needsAccess)):
            return String(localized: "Origami needs Accessibility access.")
        case .some(.obstacle(.paused)):
            return String(localized: "Origami is paused.")
        }
    }
}

struct ExactSizeView: View {
    @ObservedObject var model: ExactSizeModel
    let cancel: () -> Void

    @FocusState private var focus: ExactSizeModel.Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Set Exact Size")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 6) {
                TextField("Width", text: $model.widthText)
                .focused($focus, equals: .width)
                .frame(width: 72)
                .accessibilityLabel(Text("Width"))
                .onChange(of: model.widthText) { _ in
                    if focus == .width { model.edited(.width) }
                }

                Text(verbatim: "×")
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)

                TextField("Height", text: $model.heightText)
                .focused($focus, equals: .height)
                .frame(width: 72)
                .accessibilityLabel(Text("Height"))
                .onChange(of: model.heightText) { _ in
                    if focus == .height { model.edited(.height) }
                }

                Toggle(isOn: $model.keepsProportions) {
                    Image(systemName: model.keepsProportions ? "lock.fill" : "lock.open")
                }
                .toggleStyle(.button)
                .help(Text("Keep proportions"))
                .accessibilityLabel(Text("Keep proportions"))
                .onChange(of: model.keepsProportions) { _ in
                    model.proportionsToggled()
                }

                Spacer(minLength: 0)
            }
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .labelsHidden()
            .onSubmit { model.submit() }
            // Numbers and the × sign read left to right in every language.
            .environment(\.layoutDirection, .leftToRight)
            .disabled(!model.hasTarget)

            if let text = model.messageText {
                Text(text)
                    .font(.footnote)
                    .foregroundColor(model.messageIsCalm ? .secondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.presets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.presets) { preset in
                            Button(action: { model.choose(preset) }) {
                                Text(verbatim: preset.label)
                            }
                        }
                    }
                    .controlSize(.small)
                    .padding(.vertical, 1)
                    .padding(.trailing, 20)
                }
                // The row scrolls sideways; fading its far end shows there
                // is more, where a hard edge would look cut off.
                .mask(
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 24)
                    }
                )
                .disabled(!model.hasTarget)
            }

            HStack(spacing: 8) {
                Button(action: { model.addPreset() }) {
                    Text("Add Current Size to Presets")
                }
                .controlSize(.small)
                .disabled(!model.canAddPreset)

                Spacer(minLength: 8)

                Button(action: cancel) {
                    Text("Cancel")
                }
                .keyboardShortcut(.cancelAction)

                Button(action: { model.submit() }) {
                    Text("Apply")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.hasTarget)
            }
        }
        .padding(14)
        .frame(width: 380)
        .onAppear { focus = .width }
    }
}

/// A floating panel that takes the keyboard without bringing Origami to the
/// front: the app whose window is being resized stays the active app, and
/// gets the keyboard back when the panel closes.
final class ExactSizePanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

final class ExactSizePanelController: NSObject, NSWindowDelegate {
    private let env: UIEnvironment
    private var panel: ExactSizePanel?
    private var model: ExactSizeModel?

    init(env: UIEnvironment) {
        self.env = env
    }

    /// Opens the panel under `anchor` (screen coordinates), or over the
    /// target window when there is no anchor.
    func show(near anchor: CGRect?) {
        close()
        env.actions.exactSizeTarget { [weak self] target in
            self?.present(target: target, anchor: anchor)
        }
    }

    /// Opens the panel only to say why there is nothing to resize.
    func show(explaining obstacle: SizeShortcut.Obstacle) {
        close()
        present(target: nil, anchor: nil, obstacle: obstacle)
    }

    var isOpen: Bool {
        panel != nil
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        model = nil
        panel.delegate = nil
        panel.orderOut(nil)
    }

    private func present(target: ExactSizeTarget?, anchor: CGRect?, obstacle: SizeShortcut.Obstacle? = nil) {
        let actions = env.actions
        let model = ExactSizeModel(settings: env.settings) { [weak actions] size, completion in
            guard let actions else {
                completion(nil)
                return
            }
            actions.applyExactSize(size, completion: completion)
        }
        model.load(target)
        if let obstacle { model.explain(obstacle) }
        model.onDone = { [weak self] in self?.close() }

        let hosting = NSHostingController(rootView: ExactSizeView(model: model, cancel: { [weak self] in
            self?.close()
        }))
        // The panel has no visible title bar. Without this the content is
        // still kept clear of it, under an empty band as tall as one.
        if #available(macOS 13.3, *) {
            hosting.safeAreaRegions = []
        }
        let panel = ExactSizePanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 170),
            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        panel.title = String(localized: "Set Exact Size")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onCancel = { [weak self] in self?.close() }
        panel.delegate = self

        let size = hosting.view.fittingSize
        if size.width > 0, size.height > 0 {
            panel.setContentSize(size)
        }
        let targetFrame = target.map { HUDController.appKitRect(fromAX: $0.frame) }
        panel.setFrameOrigin(ExactSizePanelController.origin(panelSize: panel.frame.size,
                                                             anchor: anchor,
                                                             target: targetFrame,
                                                             screens: NSScreen.screens.map(\.visibleFrame)))
        self.panel = panel
        self.model = model
        panel.makeKeyAndOrderFront(nil)
    }

    /// Where the panel goes, in screen coordinates (origin bottom-left):
    /// centred just under the anchor, or over the upper part of the target
    /// window, and always inside the usable area of that screen.
    static func origin(panelSize: CGSize, anchor: CGRect?, target: CGRect?, screens: [CGRect]) -> CGPoint {
        var origin: CGPoint
        let reference: CGRect?
        if let anchor, !anchor.isEmpty {
            origin = CGPoint(x: anchor.midX - panelSize.width / 2, y: anchor.minY - 8 - panelSize.height)
            reference = anchor
        } else if let target, !target.isEmpty {
            origin = CGPoint(x: target.midX - panelSize.width / 2,
                             y: target.maxY - min(target.height / 3, 120) - panelSize.height)
            reference = target
        } else {
            let screen = screens.first ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
            return CGPoint(x: screen.midX - panelSize.width / 2, y: screen.midY - panelSize.height / 2)
        }
        let centre = CGPoint(x: reference?.midX ?? origin.x, y: reference?.midY ?? origin.y)
        guard let visible = screens.first(where: { $0.contains(centre) })
                ?? screens.first(where: { $0.intersects(reference ?? .zero) })
                ?? screens.first else { return origin }
        let margin: CGFloat = 8
        origin.x = min(max(origin.x, visible.minX + margin), max(visible.minX + margin, visible.maxX - panelSize.width - margin))
        origin.y = min(max(origin.y, visible.minY + margin), max(visible.minY + margin, visible.maxY - panelSize.height - margin))
        return origin
    }

    // MARK: NSWindowDelegate

    /// A click anywhere else puts the panel away, like a popover.
    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
        model = nil
    }
}
