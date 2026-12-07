// SPDX-License-Identifier: GPL-3.0-or-later
//
// The gesture indicator for displays with a camera housing: a black pill
// that grows out of the notch and slides back into it.

import AppKit
import SwiftUI

extension DisplayGeometry {
    init(screen: NSScreen) {
        self.init(frame: screen.frame,
                  safeAreaTop: screen.safeAreaInsets.top,
                  auxiliaryTopLeft: screen.auxiliaryTopLeftArea,
                  auxiliaryTopRight: screen.auxiliaryTopRightArea)
    }

    /// Whether any attached display has a notch right now.
    static var anyScreenHasNotch: Bool {
        NotchLayout.notchDisplayIndex(in: NSScreen.screens.map(DisplayGeometry.init(screen:))) != nil
    }
}

/// What the pill currently says, and the geometry it is drawn with.
final class NotchHUDModel: ObservableObject {
    @Published var symbolName = "arrow.up.and.down.and.arrow.left.and.right"
    @Published var text = ""
    @Published var isExpanded = false
    /// Size of the notch itself: the pill's resting shape.
    @Published var notchSize = CGSize(width: 180, height: 32)
    /// Size of the opened pill.
    @Published var pillSize = CGSize(width: 204, height: 60)
    /// Horizontal centre of the notch, from the panel's left edge.
    @Published var anchorX: CGFloat = 0
}

/// The outline of a notch: flush with the top edge, small concave shoulders
/// where it leaves that edge, and two rounded bottom corners. The shoulders
/// sit outside the body, so the shape is `2 × shoulder` wider than the notch.
struct NotchShape: Shape {
    var shoulder: CGFloat = NotchLayout.shoulderRadius
    var bottomRadius: CGFloat = NotchLayout.bottomCornerRadius

    func path(in rect: CGRect) -> Path {
        let s = max(0, min(shoulder, rect.width / 4, rect.height / 2))
        let r = max(0, min(bottomRadius, (rect.width - 2 * s) / 2, rect.height - s))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s),
                          control: CGPoint(x: rect.minX + s, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + s + r, y: rect.maxY),
                          control: CGPoint(x: rect.minX + s, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - r),
                          control: CGPoint(x: rect.maxX - s, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - s, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct NotchPillView: View {
    @ObservedObject var model: NotchHUDModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        // With Reduce Motion the pill does not grow: it is drawn opened and
        // only its opacity changes.
        let opened = model.isExpanded || reduceMotion
        let size = opened ? model.pillSize : model.notchSize
        let shoulders = 2 * NotchLayout.shoulderRadius

        ZStack(alignment: .top) {
            // Always black, like the housing it extends, so it needs no
            // material and is unaffected by Reduce Transparency.
            NotchShape().fill(Color.black)
            if contrast == .increased {
                NotchShape().stroke(Color.white.opacity(0.6), lineWidth: 1)
            }
            label
                .padding(.top, model.notchSize.height)
                .opacity(model.isExpanded ? 1 : 0)
        }
        .frame(width: size.width + shoulders, height: size.height, alignment: .top)
        .clipShape(NotchShape())
        .opacity(model.isExpanded || !reduceMotion ? 1 : 0)
        .position(x: model.anchorX, y: size.height / 2)
        // The panel sits in the display's unsafe area on purpose.
        .ignoresSafeArea()
        // The menu and Settings carry the same state; speaking this on every
        // gesture would only interrupt.
        .accessibilityHidden(true)
    }

    private var label: some View {
        HStack(spacing: NotchHUDPresenter.symbolSpacing) {
            Image(systemName: model.symbolName)
                .symbolRenderingMode(.hierarchical)
                .frame(width: NotchHUDPresenter.symbolWidth)
            Text(verbatim: model.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.callout.weight(.medium).monospacedDigit())
        .foregroundColor(.white)
        // A fixed width, so the text is not re-wrapped while the pill grows.
        .frame(width: max(0, model.pillSize.width - 2 * NotchLayout.horizontalPadding),
               height: NotchLayout.lipHeight)
    }
}

/// A panel that can never take focus, and that AppKit may not nudge out of
/// the menu-bar area. It takes clicks only while `onClick` is set and
/// `ignoresMouseEvents` is off, in the same way as `HUDPanel`.
final class NotchPanel: NSPanel {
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

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Owns the notch panel: opens the pill, changes what it says, and closes it.
final class NotchHUDPresenter {
    static let symbolWidth: CGFloat = 20
    static let symbolSpacing: CGFloat = 6

    private let model = NotchHUDModel()
    private var closeWork: DispatchWorkItem?
    private var orderOutWork: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var panelLoaded = false

    private lazy var panel: NotchPanel = {
        let panel = NotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 70),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = NSColor.clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // Above the menu bar and its status items, below menus.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(rootView: NotchPillView(model: model))
        return panel
    }()

    init() {
        // The notch can disappear (lid closed, display rearranged) while the
        // pill is up; drop it rather than leave it somewhere stale.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.closeImmediately()
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// The panel's frame in screen coordinates, for anchoring something
    /// under the pill.
    var frame: NSRect {
        panelLoaded ? panel.frame : .zero
    }

    /// Lets the pill take one click, or stops it. Off whenever the pill is
    /// shown afresh or closed.
    func setClickable(_ clickable: Bool, onClick: (() -> Void)?) {
        guard panelLoaded else { return }
        panel.onClick = clickable ? onClick : nil
        panel.ignoresMouseEvents = !clickable
    }

    /// Whether the pill is on screen or on its way in or out.
    var isShowing: Bool {
        panelLoaded && (panel.isVisible || model.isExpanded)
    }

    /// Opens the pill on `display`, or updates it if it is already open.
    /// Returns `false` when that display has no notch after all.
    @discardableResult
    func show(symbolName: String, text: String, on display: DisplayGeometry) -> Bool {
        guard let notch = NotchLayout.notchRect(of: display) else { return false }

        closeWork?.cancel()
        closeWork = nil
        orderOutWork?.cancel()
        orderOutWork = nil

        let frame = NotchLayout.panelFrame(notch: notch, display: display)
        let pill = NotchLayout.pillSize(notch: notch,
                                        contentWidth: NotchHUDPresenter.contentWidth(of: text),
                                        displayWidth: display.frame.width)
        let anchor = NotchLayout.anchorX(notch: notch, panel: frame)

        // Text and size change without animation so nothing lags behind the
        // window. Unchanged values are left alone to spare the view a pass.
        if model.symbolName != symbolName { model.symbolName = symbolName }
        if model.text != text { model.text = text }
        if model.notchSize != notch.size { model.notchSize = notch.size }
        if model.pillSize != pill { model.pillSize = pill }
        if model.anchorX != anchor { model.anchorX = anchor }

        panelLoaded = true
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
            // Draw the resting shape first so there is something to grow from.
            panel.displayIfNeeded()
        }
        if !model.isExpanded {
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: OrigamiMotion.systemReduceMotion)) {
                model.isExpanded = true
            }
        }
        return true
    }

    /// Slides the pill back into the notch after `delay`. A close that is
    /// already under way is left to finish on its own schedule.
    func close(after delay: TimeInterval) {
        guard isShowing, closeWork == nil, orderOutWork == nil else { return }

        let retract = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.closeWork = nil
            self.setClickable(false, onClick: nil)
            withAnimation(OrigamiMotion.pick(OrigamiMotion.snappy, reduceMotion: OrigamiMotion.systemReduceMotion)) {
                self.model.isExpanded = false
            }
            let out = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.orderOutWork = nil
                self.panel.orderOut(nil)
            }
            self.orderOutWork = out
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: out)
        }
        closeWork = retract
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: retract)
    }

    func closeImmediately() {
        closeWork?.cancel()
        closeWork = nil
        orderOutWork?.cancel()
        orderOutWork = nil
        guard panelLoaded else { return }
        setClickable(false, onClick: nil)
        model.isExpanded = false
        panel.orderOut(nil)
    }

    /// Width of the symbol and text as the pill draws them.
    private static func contentWidth(of text: String) -> CGFloat {
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        // A little slack: SwiftUI and AppKit do not measure text identically.
        return symbolWidth + symbolSpacing + textWidth.rounded(.up) + 4
    }
}
