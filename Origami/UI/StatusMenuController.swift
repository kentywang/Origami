// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import QuartzCore

/// Owns the menu-bar item and its menu. A plain `NSMenu`: the least
/// surprising thing for a utility, with keyboard and VoiceOver support built in.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let env: UIEnvironment
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let dot = NSView(frame: NSRect(x: 0, y: 0, width: 5, height: 5))

    private var cancellables = Set<AnyCancellable>()
    private var isMenuOpen = false
    private var resumeTimer: Timer?
    private var finishObserver: NSObjectProtocol?
    private var externalPauseObserver: NSObjectProtocol?

    init(env: UIEnvironment) {
        self.env = env
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        if let button = statusItem.button {
            let image = NSImage(named: "StatusBarItemImage")
            image?.isTemplate = true
            image?.size = NSSize(width: 16, height: 16)
            button.image = image
            button.imagePosition = .imageOnly
            button.setAccessibilityTitle("Origami")

            dot.wantsLayer = true
            dot.layer?.cornerRadius = 2.5
            dot.isHidden = true
            button.addSubview(dot)
        }

        // `@Published` fires before the value is stored, so refresh on the
        // next turn of the run loop, when every source is up to date.
        let refresh: () -> Void = { [weak self] in
            DispatchQueue.main.async { self?.stateChanged() }
        }
        env.settings.$isPaused.sink { _ in refresh() }.store(in: &cancellables)
        env.settings.$modifiers.sink { _ in refresh() }.store(in: &cancellables)
        env.settings.$excludedBundleIDs.sink { _ in refresh() }.store(in: &cancellables)
        env.settings.$sizeShortcut.sink { _ in refresh() }.store(in: &cancellables)
        env.permissions.$isTrusted.sink { _ in refresh() }.store(in: &cancellables)
        env.state.$justUpdatedToVersion.sink { _ in refresh() }.store(in: &cancellables)
        env.updates.$phase.sink { _ in refresh() }.store(in: &cancellables)
        env.crashReports.$notice.sink { _ in refresh() }.store(in: &cancellables)

        finishObserver = NotificationCenter.default.addObserver(
            forName: .origamiOnboardingFinished,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pulse()
        }

        // A shortcut that pauses or resumes replaces a timed pause started
        // here, so the timer must not flip the state back later.
        externalPauseObserver = NotificationCenter.default.addObserver(
            forName: .origamiPauseSetExternally,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resumeTimer?.invalidate()
            self?.resumeTimer = nil
        }

        stateChanged()
    }

    deinit {
        resumeTimer?.invalidate()
        if let externalPauseObserver {
            NotificationCenter.default.removeObserver(externalPauseObserver)
        }
        if let finishObserver {
            NotificationCenter.default.removeObserver(finishObserver)
        }
    }

    /// The menu bar icon's frame on screen, for what appears under it.
    var statusItemFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    // MARK: State

    private func stateChanged() {
        updateIcon()
        // An open menu is rebuilt the next time it opens, not under the pointer.
        if !isMenuOpen {
            rebuildMenu()
        }
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let trusted = env.permissions.isTrusted
        let paused = env.settings.isPaused
        let updated = env.state.justUpdatedToVersion != nil || env.updates.phase != .none

        button.appearsDisabled = paused || !trusted

        let dotColor: NSColor?
        if !trusted {
            dotColor = NSColor.systemOrange
        } else if updated && !paused {
            dotColor = NSColor.controlAccentColor
        } else {
            dotColor = nil
        }
        if let dotColor {
            let bounds = button.bounds
            let y: CGFloat = button.isFlipped ? bounds.maxY - 5 - 3 : 3
            dot.frame = NSRect(x: bounds.maxX - 5 - 3, y: y, width: 5, height: 5)
            dot.layer?.backgroundColor = dotColor.cgColor
            dot.isHidden = false
        } else {
            dot.isHidden = true
        }

        let value: String
        if !trusted {
            value = String(localized: "Accessibility access is off")
        } else if paused {
            value = String(localized: "Paused")
        } else if updated {
            value = String(localized: "Updated")
        } else {
            value = String(localized: "On")
        }
        button.setAccessibilityValue(value)
        button.toolTip = nil
    }

    // MARK: Menu

    private func rebuildMenu() {
        menu.removeAllItems()

        let trusted = env.permissions.isTrusted
        let paused = env.settings.isPaused

        // 0. A new version, until the user has dealt with it. The row
        // brings its banner back.
        let update = updateItem()
        if let update { menu.addItem(update) }
        // A crash report, until the user has dismissed it. The row brings
        // its banner back too.
        let crash = crashItem()
        if let crash { menu.addItem(crash) }
        if update != nil || crash != nil {
            menu.addItem(NSMenuItem.separator())
        }

        // 1. Status
        if !trusted {
            let needed = disabledItem(String(localized: "Accessibility access needed"))
            needed.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            needed.toolTip = String(localized: "Origami can't move windows until it's turned on.")
            menu.addItem(needed)
            menu.addItem(actionItem(SystemSettingsName.turnOn,
                                    #selector(requestAccess(_:))))
            if env.permissions.flow == .manualSteps {
                // Where macOS no longer lists Origami by itself, the user
                // may need the app in hand to drag it into the list.
                menu.addItem(actionItem(String(localized: "Reveal Origami in Finder"),
                                        #selector(revealInFinder(_:))))
            }
        } else if paused {
            menu.addItem(disabledItem(String(localized: "Paused")))
        } else {
            let keys = env.settings.modifiers.symbols
            menu.addItem(disabledItem(String(localized: "Origami is on — hold \(keys)")))
        }

        // 2. Pause
        if paused {
            menu.addItem(actionItem(String(localized: "Resume Origami"), #selector(togglePause(_:))))
        } else {
            menu.addItem(actionItem(String(localized: "Pause Origami"), #selector(togglePause(_:))))
            let hour = actionItem(String(localized: "Pause for 1 Hour"), #selector(pauseForAnHour(_:)))
            hour.isAlternate = true
            hour.keyEquivalentModifierMask = [.option]
            menu.addItem(hour)
        }

        // 3. Ignore the frontmost app
        if let app = env.state.frontmostApp,
           let suggestion = IgnoreSuggestion.suggestion(bundleID: app.bundleID,
                                                        name: app.name,
                                                        isRegularApp: app.isRegular,
                                                        ownBundleID: Bundle.main.bundleIdentifier,
                                                        excluded: env.settings.excludedBundleIDs) {
            // The title says which way the row goes, so it carries no
            // checkmark: a tick beside "Turn Back On" would read as "on".
            let ignore = actionItem(suggestion.title, #selector(toggleIgnore(_:)))
            ignore.representedObject = suggestion.bundleID
            ignore.toolTip = suggestion.toolTip
            menu.addItem(ignore)
        }

        // 4. A size by number, for the window Origami last touched or the
        // front window of the app the user was in.
        if trusted {
            menu.addItem(resizeItem())
        }

        menu.addItem(NSMenuItem.separator())

        menu.addItem(actionItem(String(localized: "How It Works"), #selector(showOnboarding(_:))))
        menu.addItem(actionItem(String(localized: "Settings…"), #selector(showSettings(_:)), key: ","))

        menu.addItem(NSMenuItem.separator())

        menu.addItem(actionItem(String(localized: "About Origami"), #selector(showAbout(_:))))
        menu.addItem(actionItem(String(localized: "Quit Origami"), #selector(quit(_:)), key: "q"))
    }

    private func updateItem() -> NSMenuItem? {
        let item: NSMenuItem
        switch env.updates.phase {
        case .none:
            return nil
        case .available(let info), .ready(let info):
            item = actionItem(String(localized: "Origami \(info.version) is available"), #selector(showUpdate(_:)))
        case .downloading(let info):
            item = disabledItem(String(localized: "Downloading Origami \(info.version)…"))
        case .installed(let info):
            // Until the What's New window has been closed once.
            item = actionItem(String(localized: "What's New in Origami \(info.version)"), #selector(showUpdate(_:)))
            item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            return item
        }
        item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        return item
    }

    private func crashItem() -> NSMenuItem? {
        guard env.crashReports.notice.pending != nil else { return nil }
        let item = actionItem(CrashBannerContent.title, #selector(showCrashReport(_:)))
        item.image = NSImage(systemSymbolName: "exclamationmark.bubble", accessibilityDescription: nil)
        return item
    }

    private func resizeItem() -> NSMenuItem {
        let submenu = NSMenu()
        for (index, preset) in env.settings.sizePresets.enumerated() {
            let item = actionItem(preset.label, #selector(resizeToPreset(_:)))
            item.tag = index
            submenu.addItem(item)
        }
        if !env.settings.sizePresets.isEmpty {
            submenu.addItem(NSMenuItem.separator())
        }
        let custom = actionItem(String(localized: "Custom Size…"), #selector(showExactSize(_:)))
        // The user's shortcut for this, shown the way menus show one.
        if let shortcut = env.settings.sizeShortcut,
           let key = shortcut.menuKeyEquivalent(translator: { KeyboardLayout.character(forKeyCode: $0) }) {
            custom.keyEquivalent = key
            custom.keyEquivalentModifierMask = shortcut.modifiers.eventFlags
        }
        submenu.addItem(custom)

        let item = NSMenuItem(title: String(localized: "Resize Window To"), action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        return item
    }

    // MARK: Actions

    @objc private func requestAccess(_ sender: Any?) {
        env.permissions.startMonitoring()
        env.permissions.request()
    }

    @objc private func revealInFinder(_ sender: Any?) {
        env.permissions.startMonitoring()
        env.permissions.revealInFinder()
    }

    @objc private func resizeToPreset(_ sender: NSMenuItem) {
        let presets = env.settings.sizePresets
        guard presets.indices.contains(sender.tag) else { return }
        // The indicator shows the size the window really got.
        env.actions.applyExactSize(presets[sender.tag].size) { frame in
            if frame == nil { NSSound.beep() }
        }
    }

    @objc private func showExactSize(_ sender: Any?) {
        env.actions.showExactSizePanel(near: nil)
    }

    @objc private func togglePause(_ sender: Any?) {
        resumeTimer?.invalidate()
        resumeTimer = nil
        env.settings.isPaused.toggle()
    }

    @objc private func pauseForAnHour(_ sender: Any?) {
        resumeTimer?.invalidate()
        env.settings.isPaused = true
        let timer = Timer(timeInterval: 3600, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.resumeTimer = nil
            if self.env.settings.isPaused {
                self.env.settings.isPaused = false
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        resumeTimer = timer
    }

    @objc private func toggleIgnore(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        var list = env.settings.excludedBundleIDs
        if list.contains(bundleID) {
            list.removeAll { $0 == bundleID }
        } else {
            list.append(bundleID)
        }
        if list != env.settings.excludedBundleIDs {
            env.settings.excludedBundleIDs = list
        }
    }

    @objc private func showUpdate(_ sender: Any?) {
        env.actions.showUpdateBanner()
    }

    @objc private func showCrashReport(_ sender: Any?) {
        env.crashReports.requestBanner()
    }

    @objc private func showOnboarding(_ sender: Any?) {
        env.actions.showOnboarding()
    }

    @objc private func showSettings(_ sender: Any?) {
        env.actions.showSettings()
    }

    @objc private func showAbout(_ sender: Any?) {
        env.actions.showAbout()
    }

    @objc private func quit(_ sender: Any?) {
        env.actions.quit()
    }

    // MARK: Pulse

    /// One 1.0 → 1.15 → 1.0 pulse so the eye finds the icon after onboarding.
    private func pulse() {
        guard !OrigamiMotion.systemReduceMotion, let button = statusItem.button else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }

        // Scale about the centre whatever the layer's anchor point is.
        let bounds = layer.bounds
        let pivotX = (0.5 - layer.anchorPoint.x) * bounds.width
        let pivotY = (0.5 - layer.anchorPoint.y) * bounds.height
        let transforms: [CATransform3D] = [1.0, 1.15, 1.0].map { (scale: CGFloat) -> CATransform3D in
            var transform = CATransform3DMakeTranslation(pivotX, pivotY, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            return CATransform3DTranslate(transform, -pivotX, -pivotY, 0)
        }

        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = transforms.map { NSValue(caTransform3D: $0) }
        animation.keyTimes = [0, 0.5, 1]
        animation.duration = 0.4
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "origami.pulse")
    }
}
