// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import SwiftUI

enum SettingsTab: Int, CaseIterable {
    case general
    case gestures
    case about

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .gestures: return String(localized: "Gestures")
        case .about: return String(localized: "About")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .gestures: return "hand.draw"
        case .about: return "info.circle"
        }
    }

    /// Whether General lists the Updates section. Set before the window is
    /// built; a build with no update feed (local or CI) has none.
    static var showsUpdates = false
    /// Accessibility access is off, so General's permission row carries its
    /// button and explanation. Kept current by `SettingsWindowController`.
    static var accessIsOff = false
    /// The row also shows the help offered after a long wait for access.
    static var showsAccessHelp = false

    /// Height of the General pane for what it currently shows, so the window
    /// fits its rows without scrolling.
    static func generalHeight(showsUpdates: Bool, accessIsOff: Bool, showsAccessHelp: Bool) -> CGFloat {
        // The switches, the Diagnostics section and the Permission row.
        var height: CGFloat = 340 + DiagnosticsSection.height
        // The Updates section is only there when the updater is set up.
        if showsUpdates { height += 150 }
        if accessIsOff { height += 44 }
        if accessIsOff, showsAccessHelp { height += 62 }
        return height
    }

    /// The height a pane gets on a screen: what it wants, or less when the
    /// screen between the menu bar and the Dock is shorter than that. The
    /// pane's form scrolls for the rest. `chrome` is the title bar and
    /// toolbar above the pane.
    static func fittedHeight(_ wanted: CGFloat,
                             visibleHeight: CGFloat,
                             chrome: CGFloat,
                             margin: CGFloat = 12) -> CGFloat {
        max(200, min(wanted, visibleHeight - margin * 2 - chrome))
    }

    /// Content size of the tab. Forms scroll if a translation runs longer.
    var contentSize: NSSize {
        switch self {
        case .general:
            return NSSize(width: 460,
                          height: SettingsTab.generalHeight(showsUpdates: SettingsTab.showsUpdates,
                                                            accessIsOff: SettingsTab.accessIsOff,
                                                            showsAccessHelp: SettingsTab.showsAccessHelp))
        case .gestures: return NSSize(width: 460, height: 700)
        case .about: return NSSize(width: 460, height: 330)
        }
    }
}

/// Toolbar-style tabs that resize the window to each pane, like a standard
/// macOS settings window.
final class SettingsTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        // The tab view sizes the window to the pane it is about to show, so
        // the pane must already know how much room this screen has.
        fitPanes()
        super.tabView(tabView, willSelect: tabViewItem)
    }

    /// Height of the title bar and toolbar above the pane.
    private var chromeHeight: CGFloat {
        guard isViewLoaded, let window = view.window else { return 88 }
        let probe = NSRect(x: 0, y: 0, width: 100, height: 100)
        return window.frameRect(forContentRect: probe).height - probe.height
    }

    /// The size a pane is given on the screen the window is on.
    func fittedContentSize(for tab: SettingsTab) -> NSSize {
        var size = tab.contentSize
        let screen = (isViewLoaded ? view.window?.screen : nil) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            size.height = SettingsTab.fittedHeight(size.height,
                                                   visibleHeight: visible.height,
                                                   chrome: chromeHeight)
        }
        return size
    }

    /// Tells every pane its size on this screen. A pane taller than the
    /// space between the menu bar and the Dock would otherwise push the
    /// window under the Dock.
    func fitPanes() {
        for (index, item) in tabViewItems.enumerated() {
            guard let tab = SettingsTab(rawValue: index) else { continue }
            let size = fittedContentSize(for: tab)
            if item.viewController?.preferredContentSize != size {
                item.viewController?.preferredContentSize = size
            }
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        resizeWindow(animated: !OrigamiMotion.systemReduceMotion)
    }

    func resizeWindow(animated: Bool) {
        guard isViewLoaded, let window = view.window else { return }
        let index = selectedTabViewItemIndex
        guard let tab = SettingsTab(rawValue: index) else { return }
        window.title = tab.title

        fitPanes()
        let contentRect = NSRect(origin: .zero, size: fittedContentSize(for: tab))
        var frame = window.frameRect(forContentRect: contentRect)
        let current = window.frame
        // Keep the title bar where it is; grow or shrink downwards.
        frame.origin.x = current.minX
        frame.origin.y = current.maxY - frame.height
        // A tall pane must not run under the Dock or off a small screen:
        // cap it to the space available (its form scrolls) and nudge it up.
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            let margin: CGFloat = 12
            let maxHeight = visible.height - margin * 2
            if frame.height > maxHeight {
                frame.origin.y += frame.height - maxHeight
                frame.size.height = maxHeight
            }
            if frame.minY < visible.minY + margin {
                frame.origin.y = visible.minY + margin
            }
            if frame.maxY > visible.maxY {
                frame.origin.y = visible.maxY - frame.height
            }
        }
        if frame != current {
            window.setFrame(frame, display: true, animate: animated && window.isVisible)
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let env: UIEnvironment
    private var window: OrigamiWindow?
    private var tabController: SettingsTabViewController?
    /// Owned here so the practice routing can be released when the window
    /// closes, even if SwiftUI never reports the pane as gone.
    private let testPad: PracticeModel
    private var cancellables = Set<AnyCancellable>()

    init(env: UIEnvironment) {
        self.env = env
        SettingsTab.showsUpdates = env.actions.canCheckForUpdates
        self.testPad = PracticeModel(state: env.state,
                                     defaultSize: CGSize(width: 96, height: 60),
                                     announces: false)
        super.init()
        notePermission(trusted: env.permissions.isTrusted, help: env.permissions.showsStaleEntryHelp)
        // General's permission row grows while access is off; the window
        // follows it.
        Publishers.CombineLatest(env.permissions.$isTrusted, env.permissions.$showsStaleEntryHelp)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] trusted, help in
                guard let self else { return }
                self.notePermission(trusted: trusted, help: help)
                self.tabController?.resizeWindow(animated: !OrigamiMotion.systemReduceMotion)
            }
            .store(in: &cancellables)
    }

    private func notePermission(trusted: Bool, help: Bool) {
        SettingsTab.accessIsOff = !trusted
        SettingsTab.showsAccessHelp = help && !trusted
    }

    func show() {
        present(tab: nil)
    }

    /// Opens Settings on a specific tab. `showAbout()` uses this.
    func show(tab: SettingsTab) {
        present(tab: tab)
    }

    func showAbout() {
        present(tab: .about)
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        testPad.setPracticing(false)
        testPad.stop()
    }

    // MARK: Private

    private func present(tab: SettingsTab?) {
        let isNew = window == nil
        let target = window ?? makeWindow()
        if let tab, let tabController {
            tabController.selectedTabViewItemIndex = tab.rawValue
        }
        tabController?.resizeWindow(animated: false)
        // Stopped again in `windowWillClose`. It only receives gestures while
        // the pointer is over the pad.
        testPad.start()
        if isNew {
            target.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        target.makeKeyAndOrderFront(nil)
    }

    /// A pane whose size is set here, from `SettingsTab`, and not by its
    /// SwiftUI content: left to itself the hosting controller insists on the
    /// content's full height and the window cannot be made shorter.
    private static func pane<Content: View>(_ content: Content) -> NSViewController {
        let hosting = NSHostingController(rootView: content)
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = []
        }
        return hosting
    }

    private func makeWindow() -> OrigamiWindow {
        let tabs = SettingsTabViewController()
        tabs.tabStyle = .toolbar

        for tab in SettingsTab.allCases {
            let controller: NSViewController
            switch tab {
            case .general:
                controller = SettingsWindowController.pane(GeneralSettingsTab(env: env))
            case .gestures:
                controller = SettingsWindowController.pane(GestureSettingsTab(env: env, testPad: testPad))
            case .about:
                controller = SettingsWindowController.pane(AboutSettingsTab(env: env))
            }
            controller.title = tab.title
            controller.preferredContentSize = tabs.fittedContentSize(for: tab)
            let item = NSTabViewItem(viewController: controller)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }

        let created = OrigamiWindow(
            contentRect: NSRect(origin: .zero, size: SettingsTab.general.contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        created.closesOnEscape = false
        created.isReleasedWhenClosed = false
        created.toolbarStyle = .preference
        created.contentViewController = tabs
        created.title = SettingsTab.general.title
        created.delegate = self

        tabController = tabs
        window = created
        return created
    }
}
