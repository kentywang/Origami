// SPDX-License-Identifier: GPL-3.0-or-later
//
// The update banner: a small card under the menu bar icon that says a new
// version is available, with a few lines of what changed. It never takes
// the keyboard or brings Origami to the front, and it goes away by itself;
// the row in the menu stays. Release Notes opens the What's New window.
// After an update Origami opens What's New itself instead of a banner: a
// window stays until it is closed, where a banner that goes away by itself
// was easy to miss right after a relaunch or a login. The card and the
// panel are shared with the crash report banner.

import AppKit
import Combine
import SwiftUI

extension UpdateInfo {
    /// Sample text for `-OrigamiPreviewUpdate`.
    static let sample = UpdateInfo(
        version: "2.2.0",
        summary: [
            "Set an exact window size by typing it, or pick a preset from the menu.",
            "Every setting has an info button with short steps.",
            "Onboarding notices Accessibility access as soon as it is switched on.",
        ],
        notesURL: UpdateInfo.releasePage(forVersion: "2.2.0"))
}

/// What the banner says and offers for a phase. Separate from the view so
/// the wording can be tested.
struct UpdateBannerContent: Equatable {
    enum Action: Equatable {
        /// Install the downloaded update now and relaunch.
        case installAndRelaunch
        /// Open the updater's window for the available update.
        case install
        /// Open the What's New window for the new version.
        case releaseNotes
        /// Close the banner; the menu row stays.
        case later
    }

    let title: String
    /// One line under the title, when the phase needs explaining.
    let detail: String?
    let summary: [String]
    /// In reading order; the last is the default button.
    let actions: [Action]

    init?(phase: UpdatePhase) {
        switch phase {
        case .none, .downloading, .installed:
            // After an update the What's New window says it instead.
            return nil
        case .available(let info):
            title = String(localized: "Origami \(info.version) is available")
            detail = nil
            summary = info.summary
            actions = [.later, .releaseNotes, .install]
        case .ready(let info):
            title = String(localized: "Origami \(info.version) is available")
            detail = String(localized: "Downloaded. It will be installed when you quit Origami.")
            summary = info.summary
            actions = [.later, .releaseNotes, .installAndRelaunch]
        }
    }

    static func label(_ action: Action) -> String {
        switch action {
        case .installAndRelaunch: return String(localized: "Install and Relaunch")
        case .install: return String(localized: "Install Update…")
        case .releaseNotes: return String(localized: "Release Notes")
        case .later: return String(localized: "Later")
        }
    }
}

struct UpdateBannerView: View {
    let content: UpdateBannerContent
    let perform: (UpdateBannerContent.Action) -> Void

    static let width = BannerCard.width

    var body: some View {
        BannerCard(title: content.title,
                   detail: content.detail,
                   summary: content.summary,
                   buttons: content.actions.map { action in
                       BannerCard.Choice(title: UpdateBannerContent.label(action)) { perform(action) }
                   })
    }
}

/// The card both banners are drawn as (a new version, and a crash report):
/// the app icon, a title, an optional line under it, an optional short
/// list, and a row of buttons of which the last is the main one.
struct BannerCard: View {
    struct Choice {
        let title: String
        let action: () -> Void
    }

    let title: String
    let detail: String?
    var summary: [String] = []
    /// In reading order; the last is the default button.
    let buttons: [Choice]

    @Environment(\.colorSchemeContrast) private var contrast

    static let width: CGFloat = 348

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if !summary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(summary.enumerated()), id: \.offset) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "•")
                                .foregroundColor(.secondary)
                                .accessibilityHidden(true)
                            Text(item.element)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.callout)
                    }
                }
                .padding(.leading, 2)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(Array(buttons.enumerated()), id: \.offset) { item in
                    let isDefault = item.offset == buttons.count - 1
                    if isDefault {
                        Button(action: item.element.action) {
                            Text(item.element.title)
                        }
                        .buttonStyle(BannerPrimaryButtonStyle())
                    } else {
                        Button(action: item.element.action) {
                            Text(item.element.title)
                        }
                    }
                }
            }
            .controlSize(.small)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .padding(14)
        .frame(width: BannerCard.width, alignment: .leading)
        .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
        .clipShape(shape)
    }
}

/// The banner's main button. The panel never becomes the key window, and
/// in a window that is not key the system draws even its default button
/// grey; this one keeps the accent colour so the main action stands out.
private struct BannerPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = {
            if #available(macOS 26.0, *) { return 11 }
            return 5
        }()
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return configuration.label
            .font(.system(size: NSFont.smallSystemFontSize, weight: .medium))
            .foregroundColor(Color(nsColor: .alternateSelectedControlTextColor))
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(shape.fill(Color.accentColor))
            .overlay(shape.fill(Color.black.opacity(configuration.isPressed ? 0.16 : 0)))
            .contentShape(shape)
    }
}

/// A panel that shows without activating Origami and never becomes the key
/// window, so the app the user is in keeps the keyboard. Its buttons still
/// take clicks.
final class UpdateBannerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Puts a banner card on screen under the menu bar icon and takes it away
/// again: by itself after `lifetime`, or when asked. Shared by the update
/// banner and the crash report banner.
final class BannerPresenter {
    /// How long an ignored banner stays.
    static let lifetime: TimeInterval = 20

    /// The frame of what the banner sits under, in screen coordinates:
    /// normally the menu bar icon.
    var anchor: () -> NSRect? = { nil }

    private var panel: UpdateBannerPanel?
    private var hideTimer: Timer?

    /// The banner's frame on screen while it is showing.
    var frame: NSRect? {
        panel?.frame
    }

    /// Where the banner goes: under the menu bar icon, right-aligned with
    /// it where there is room, and always inside the screen. Without an
    /// icon to go by, the top right corner.
    static func origin(size: CGSize, anchor: NSRect?, visible: NSRect) -> NSPoint {
        let margin: CGFloat = 10
        var origin = NSPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin)
        if let anchor, !anchor.isEmpty {
            origin.x = anchor.midX - size.width / 2
            origin.y = min(anchor.minY, visible.maxY) - margin - size.height
        }
        origin.x = min(max(origin.x, visible.minX + margin), visible.maxX - size.width - margin)
        origin.y = min(max(origin.y, visible.minY + margin), visible.maxY - size.height - margin)
        return origin
    }

    func show<Content: View>(_ view: Content, title: String) {
        hide(animated: false)

        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let panel = UpdateBannerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Above ordinary windows, like the gesture indicator. The level is
        // set last: making a panel floating resets it.
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel(title)

        let anchorFrame = anchor()
        let screen = NSScreen.screens.first { screen in
            anchorFrame.map { screen.frame.intersects($0) } ?? false
        } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        panel.setFrameOrigin(BannerPresenter.origin(size: size, anchor: anchorFrame, visible: visible))

        self.panel = panel
        if OrigamiMotion.systemReduceMotion {
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        }
        Announcer.say(title)
        scheduleHide(after: BannerPresenter.lifetime)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let panel = self.panel else { return }
            // Not from under the pointer: wait until it has moved away.
            if panel.frame.contains(NSEvent.mouseLocation) {
                self.scheduleHide(after: 4)
            } else {
                self.hide()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    func hide(animated: Bool = true) {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let panel else { return }
        self.panel = nil
        if animated, !OrigamiMotion.systemReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        } else {
            panel.orderOut(nil)
        }
    }
}

final class UpdateBannerController {
    /// How long an ignored banner stays.
    static let lifetime = BannerPresenter.lifetime

    private let env: UIEnvironment
    private let presenter = BannerPresenter()
    /// The frame of the menu bar icon, in screen coordinates, to sit under.
    var anchor: () -> NSRect? {
        get { presenter.anchor }
        set { presenter.anchor = newValue }
    }

    /// The banner's frame on screen while it is showing, for a second
    /// banner that has to go under it.
    var frame: NSRect? {
        presenter.frame
    }

    private var cancellables = Set<AnyCancellable>()

    init(env: UIEnvironment) {
        self.env = env
        env.updates.$bannerRequests
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.show() }
            .store(in: &cancellables)
        env.updates.$phase
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                // The news is gone, or a download took its place.
                if !phase.hasBanner { self?.hide() }
            }
            .store(in: &cancellables)
    }

    static func origin(size: CGSize, anchor: NSRect?, visible: NSRect) -> NSPoint {
        BannerPresenter.origin(size: size, anchor: anchor, visible: visible)
    }

    private func show() {
        guard let content = UpdateBannerContent(phase: env.updates.phase) else { return }
        let view = UpdateBannerView(content: content) { [weak self] action in
            self?.perform(action)
        }
        presenter.show(view, title: content.title)
    }

    private func hide() {
        presenter.hide()
    }

    private func perform(_ action: UpdateBannerContent.Action) {
        switch action {
        case .installAndRelaunch:
            hide()
            env.updates.installNow?()
        case .install:
            hide()
            env.updates.showInstaller?()
        case .releaseNotes:
            hide()
            env.actions.showReleaseNotes()
        case .later:
            hide()
        }
    }
}
