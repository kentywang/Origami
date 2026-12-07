// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import SwiftUI

/// What the capsule currently says.
final class HUDModel: ObservableObject {
    @Published var symbolName = "arrow.up.and.down.and.arrow.left.and.right"
    @Published var text = ""
    @Published var isVisible = false
    /// The label is showing a size that can be clicked to type another.
    @Published var isClickable = false
    /// The tooltip while it can be clicked: what a click does, and the
    /// keyboard shortcut for the same thing when one is set.
    @Published var hint = ""
}

/// A panel that can never take focus. It takes no clicks either, except
/// while `onClick` is set and `ignoresMouseEvents` is off (see
/// `HUDController.lingerClickable`): then a click on its visible part is
/// handed to `onClick` here, at the window, before any view sees it. The
/// panel is non-activating, so that click does not bring Origami forward or
/// take the keyboard away from the app being used.
final class HUDPanel: NSPanel {
    var onClick: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !ignoresMouseEvents, let onClick {
            onClick()
            return
        }
        super.sendEvent(event)
    }
}

struct HUDCapsuleView: View {
    @ObservedObject var model: HUDModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: model.symbolName)
                .symbolRenderingMode(.hierarchical)
            Text(verbatim: model.text)
            if model.isClickable {
                // Says "this can be edited" while the label can be clicked.
                Image(systemName: "pencil")
                    .foregroundColor(.secondary)
            }
        }
        .font(.callout.weight(.medium).monospacedDigit())
        .foregroundColor(.primary)
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background {
            if reduceTransparency {
                Capsule().fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .overlay(Capsule().strokeBorder(origamiSeparator(contrast), lineWidth: contrast == .increased ? 1 : 0.5))
        .fixedSize()
        .opacity(model.isVisible ? 1 : 0)
        .scaleEffect(model.isVisible || reduceMotion ? 1 : 0.94)
        .help(model.isClickable ? model.hint : "")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The menu and Settings carry the same state; speaking this on every
        // gesture would only interrupt.
        .accessibilityHidden(true)
    }
}

/// The small label that follows the window being moved or resized, the pill
/// that replaces it on a display with a notch, and the translucent preview of
/// where the window would snap. Purely visual: every panel ignores the mouse
/// and never becomes key.
final class HUDController {
    private static let panelSize = NSSize(width: 320, height: 48)

    private let env: UIEnvironment
    private let model = HUDModel()
    private let notch = NotchHUDPresenter()
    private var cancellables = Set<AnyCancellable>()
    private var hideWork: DispatchWorkItem?
    private var orderOutWork: DispatchWorkItem?
    /// The panels are only built the first time there is something to show.
    private var panelsLoaded = false
    /// The gesture the indicator last showed, to tell a resize that has just
    /// ended from everything else.
    private var lastShownGesture: GestureKind?
    private var lastShownInNotch = false

    /// How long the size stays, and can be clicked, after a resize ends.
    static let clickableLinger: TimeInterval = 2.0

    /// Called with the indicator's frame (screen coordinates) when the size
    /// is clicked, so the panel for typing a size can open under it.
    var onSizeClicked: ((NSRect) -> Void)?

    private lazy var labelPanel: HUDPanel = {
        let panel = HUDController.makePanel(size: HUDController.panelSize)
        panel.contentView = NSHostingView(rootView: HUDCapsuleView(model: model))
        return panel
    }()

    private lazy var snapView: NSView = {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 2
        return view
    }()

    private lazy var snapPanel: HUDPanel = {
        let panel = HUDController.makePanel(size: NSSize(width: 100, height: 100))
        panel.contentView = snapView
        return panel
    }()

    init(env: UIEnvironment) {
        self.env = env

        Publishers.CombineLatest4(env.state.$activeGesture,
                                  env.state.$targetFrame,
                                  env.state.$pendingSnap,
                                  env.settings.$hudStyle)
            .sink { [weak self] gesture, frame, snap, style in
                self?.update(gesture: gesture, axFrame: frame, snap: snap, style: style)
            }
            .store(in: &cancellables)

        // `dropFirst` skips the value stored at launch: only a change made
        // while running is worth confirming.
        env.settings.$isPaused
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] paused in
                self?.confirmPause(paused)
            }
            .store(in: &cancellables)
    }

    // MARK: Panels

    private static func makePanel(size: NSSize) -> HUDPanel {
        let panel = HUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = NSColor.clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        // For the hint on the size while it can be clicked.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        return panel
    }

    // MARK: Updates

    private func update(gesture: GestureKind?, axFrame: CGRect?, snap: SnapTarget?, style: HUDStyle) {
        guard style != .off, let gesture, let axFrame, !axFrame.isEmpty else {
            let resizeJustEnded = lastShownGesture == .resize && style != .off
            lastShownGesture = nil
            if resizeJustEnded {
                // The size stays for a moment and can be clicked.
                lingerClickable(inNotch: lastShownInNotch)
                return
            }
            hide(immediately: style == .off)
            if style == .off {
                notch.closeImmediately()
            } else {
                // The same 0.4 s linger as the floating label.
                notch.close(after: 0.4)
            }
            return
        }
        lastShownGesture = gesture

        let frame = HUDController.appKitRect(fromAX: axFrame)
        let screens = NSScreen.screens
        let displays = screens.map(DisplayGeometry.init(screen:))
        let screen = HUDController.screen(containing: frame, screens: screens, displays: displays)

        let symbolName: String
        let text: String
        switch gesture {
        case .move:
            symbolName = "arrow.up.and.down.and.arrow.left.and.right"
            text = String(localized: "Move")
        case .resize:
            symbolName = "arrow.up.left.and.arrow.down.right"
            // Width × height reads left to right in every language. The
            // isolate marks keep a right-to-left interface from showing the
            // two numbers the other way round.
            text = "\u{2066}\(Int(axFrame.width.rounded())) × \(Int(axFrame.height.rounded()))\u{2069}"
        }

        let placement = NotchLayout.gesturePlacement(style: style,
                                                     windowFrame: frame,
                                                     displays: displays,
                                                     isFullScreen: HUDController.isFullScreenActive)
        var shownInNotch = false
        if case .notch(let index) = placement {
            // The pill is not next to the window, so it also names the snap
            // zone the window is about to land in.
            let label = snap.map(HUDController.notchLabel(for:)) ?? (symbolName, text)
            shownInNotch = notch.show(symbolName: label.0, text: label.1, on: displays[index])
        }

        lastShownInNotch = shownInNotch
        notch.setClickable(false, onClick: nil)
        if shownInNotch {
            hideLabel(immediately: true)
        } else {
            notch.closeImmediately()
            showLabel(symbolName: symbolName, text: text, for: frame, on: screen)
        }

        // Snap preview.
        if let snap, let screen {
            let visibleAX = HUDController.axRect(fromAppKit: screen.visibleFrame)
            // The same fit the window mover applies on release, so the
            // preview shows where the window will really land.
            let landing = StageManagerState.current().fit(snap.frame(in: visibleAX), in: visibleAX)
            let target = HUDController.appKitRect(fromAX: landing)
            showSnapPreview(target.insetBy(dx: 6, dy: 6))
        } else if panelsLoaded {
            snapPanel.orderOut(nil)
        }
    }

    // MARK: Clickable size

    /// After a resize the size stays for `clickableLinger` and takes a
    /// click, which opens the panel for typing a size.
    ///
    /// This is the only time an indicator panel accepts the mouse. While a
    /// gesture is running it ignores it, as before, so it can never get
    /// between the pointer and the window. Only the label's visible shape
    /// takes the click: the rest of the panel is transparent, and macOS
    /// passes clicks on transparent parts of a window to whatever is below.
    private func lingerClickable(inNotch: Bool) {
        if panelsLoaded { snapPanel.orderOut(nil) }
        if inNotch {
            guard notch.isShowing else { return }
            notch.setClickable(true) { [weak self] in
                guard let self else { return }
                let anchor = self.notch.frame
                self.notch.setClickable(false, onClick: nil)
                self.notch.closeImmediately()
                self.onSizeClicked?(anchor)
            }
            notch.close(after: HUDController.clickableLinger)
            return
        }
        guard panelsLoaded, labelPanel.isVisible else { return }
        model.hint = HUDController.sizeHint(shortcut: env.settings.sizeShortcut)
        model.isClickable = true
        labelPanel.onClick = { [weak self] in
            guard let self else { return }
            let anchor = self.labelAnchor
            self.hideLabel(immediately: true)
            self.onSizeClicked?(anchor)
        }
        labelPanel.ignoresMouseEvents = false
        hideLabel(immediately: false, after: HUDController.clickableLinger)
    }

    /// What the size says when the pointer rests on it.
    static func sizeHint(shortcut: KeyShortcut?) -> String {
        guard let shortcut else { return String(localized: "Click to type a size.") }
        let keys = shortcut.displayString(translator: { KeyboardLayout.character(forKeyCode: $0) })
        return String(localized: "Click to type a size, or press \(keys) at any time.")
    }

    /// Roughly the capsule inside the label panel: the panel is wider than
    /// the label so the text can change without resizing it.
    private var labelAnchor: NSRect {
        labelPanel.frame.insetBy(dx: 80, dy: 4)
    }

    private func endClickable() {
        if model.isClickable { model.isClickable = false }
        labelPanel.onClick = nil
        labelPanel.ignoresMouseEvents = true
    }

    /// Shows the size a window was just given by number, where the label
    /// for a resize would be, and leaves it clickable like one.
    func confirmSize(of axFrame: CGRect) {
        let style = env.settings.hudStyle
        guard style != .off, !axFrame.isEmpty else { return }
        let frame = HUDController.appKitRect(fromAX: axFrame)
        let screens = NSScreen.screens
        let displays = screens.map(DisplayGeometry.init(screen:))
        let screen = HUDController.screen(containing: frame, screens: screens, displays: displays)
        let text = "\u{2066}\(Int(axFrame.width.rounded())) × \(Int(axFrame.height.rounded()))\u{2069}"
        notch.setClickable(false, onClick: nil)
        notch.closeImmediately()
        showLabel(symbolName: "arrow.up.left.and.arrow.down.right", text: text, for: frame, on: screen)
        lingerClickable(inNotch: false)
    }

    /// The floating label under the window. Text and position change without
    /// animation so nothing lags behind the window.
    private func showLabel(symbolName: String, text: String, for frame: NSRect, on screen: NSScreen?) {
        panelsLoaded = true
        endClickable()
        hideWork?.cancel()
        hideWork = nil
        orderOutWork?.cancel()
        orderOutWork = nil

        model.symbolName = symbolName
        model.text = text

        let size = HUDController.panelSize
        var origin = NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 16 - 5)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), max(visible.minX + 8, visible.maxX - size.width - 8))
            origin.y = min(max(origin.y, visible.minY + 8), max(visible.minY + 8, visible.maxY - size.height - 8))
        }
        labelPanel.setFrame(NSRect(origin: origin, size: size), display: false)
        if !labelPanel.isVisible {
            labelPanel.orderFrontRegardless()
        }
        if !model.isVisible {
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: OrigamiMotion.systemReduceMotion)) {
                model.isVisible = true
            }
        }
    }

    /// "Paused" and "Resumed" are confirmed in the notch only. Elsewhere the
    /// menu-bar icon already shows the state and there is no window to hang
    /// a label on.
    private func confirmPause(_ paused: Bool) {
        let displays = NSScreen.screens.map(DisplayGeometry.init(screen:))
        let placement = NotchLayout.statusPlacement(style: env.settings.hudStyle,
                                                    displays: displays,
                                                    isFullScreen: HUDController.isFullScreenActive)
        guard case .notch(let index) = placement else { return }
        let shown = notch.show(symbolName: paused ? "pause.fill" : "play.fill",
                               text: paused ? String(localized: "Paused") : String(localized: "Resumed"),
                               on: displays[index])
        if shown {
            notch.close(after: 1.2)
        }
    }

    private static func notchLabel(for snap: SnapTarget) -> (String, String) {
        switch snap {
        case .leftHalf: return ("rectangle.lefthalf.filled", String(localized: "Left Half"))
        case .rightHalf: return ("rectangle.righthalf.filled", String(localized: "Right Half"))
        case .topHalf: return ("rectangle.tophalf.filled", String(localized: "Top Half"))
        case .bottomHalf: return ("rectangle.bottomhalf.filled", String(localized: "Bottom Half"))
        case .topLeft: return ("rectangle.inset.topleft.filled", String(localized: "Top Left"))
        case .topRight: return ("rectangle.inset.topright.filled", String(localized: "Top Right"))
        case .bottomLeft: return ("rectangle.inset.bottomleft.filled", String(localized: "Bottom Left"))
        case .bottomRight: return ("rectangle.inset.bottomright.filled", String(localized: "Bottom Right"))
        case .maximize: return ("rectangle.inset.filled", String(localized: "Fill Screen"))
        }
    }

    /// A full-screen space is in front: the menu bar is hidden and the area
    /// beside the notch belongs to that app.
    private static var isFullScreenActive: Bool {
        NSApplication.shared.currentSystemPresentationOptions.contains(.fullScreen)
    }

    private func showSnapPreview(_ rect: NSRect) {
        guard rect.width > 0, rect.height > 0 else {
            snapPanel.orderOut(nil)
            return
        }
        // The preview can be the first panel shown when the label is in the
        // notch; `hide` must still know there is something to take down.
        panelsLoaded = true
        let accent = NSColor.controlAccentColor
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        snapView.layer?.backgroundColor = accent.withAlphaComponent(reduceTransparency ? 0.35 : 0.18).cgColor
        snapView.layer?.borderColor = accent.withAlphaComponent(reduceTransparency ? 1.0 : 0.6).cgColor
        snapPanel.setFrame(rect, display: true)
        if !snapPanel.isVisible {
            // Under the label, above ordinary windows.
            snapPanel.orderFrontRegardless()
            if labelPanel.isVisible {
                labelPanel.orderFrontRegardless()
            }
        }
    }

    private func hide(immediately: Bool) {
        guard panelsLoaded else { return }
        snapPanel.orderOut(nil)
        hideLabel(immediately: immediately)
    }

    /// The label lingers for 0.4 s after the gesture ends, then fades.
    private func hideLabel(immediately: Bool, after delay: TimeInterval = 0.4) {
        guard panelsLoaded, labelPanel.isVisible || model.isVisible else { return }

        if immediately {
            hideWork?.cancel()
            hideWork = nil
            orderOutWork?.cancel()
            orderOutWork = nil
            model.isVisible = false
            labelPanel.orderOut(nil)
            endClickable()
            return
        }
        guard hideWork == nil, orderOutWork == nil else { return }

        let fade = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hideWork = nil
            // Fading: no longer a target for clicks.
            self.endClickable()
            withAnimation(OrigamiMotion.fade) {
                self.model.isVisible = false
            }
            let out = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.orderOutWork = nil
                self.labelPanel.orderOut(nil)
            }
            self.orderOutWork = out
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: out)
        }
        hideWork = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: fade)
    }

    // MARK: Coordinates

    /// Height of the primary screen, whose top-left corner is the origin of
    /// the Accessibility coordinate space.
    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// Accessibility coordinates (top-left origin, y down) to AppKit screen
    /// coordinates (bottom-left origin, y up).
    static func appKitRect(fromAX rect: CGRect) -> NSRect {
        NSRect(x: rect.minX,
               y: primaryScreenHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    static func axRect(fromAppKit rect: NSRect) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryScreenHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// The screen holding the window's centre or, when it is mostly
    /// off-screen, the one it overlaps most.
    private static func screen(containing rect: NSRect,
                               screens: [NSScreen],
                               displays: [DisplayGeometry]) -> NSScreen? {
        if let index = NotchLayout.displayIndex(containing: rect, in: displays) {
            return screens[index]
        }
        return NSScreen.main ?? screens.first
    }
}
