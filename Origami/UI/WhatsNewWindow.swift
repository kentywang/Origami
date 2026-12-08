// SPDX-License-Identifier: GPL-3.0-or-later
//
// The What's New window: the release notes of a version, read in the app.
// It opens by itself once on the first launch after an update, and from the
// menu row, the update banner's Release Notes button and Settings › About.
// For a version that is available but not installed yet, its main button
// installs it.

import AppKit
import SwiftUI

extension ReleaseNotes.Kind {
    /// The section title the user sees.
    var title: String? {
        switch self {
        case .added: return String(localized: "New")
        case .changed: return String(localized: "Improved")
        case .deprecated: return String(localized: "Deprecated")
        case .removed: return String(localized: "Removed")
        case .fixed: return String(localized: "Fixed")
        case .security: return String(localized: "Security")
        case .other(let heading): return heading
        case .untitled: return nil
        }
    }

    var symbolName: String {
        switch self {
        case .added: return "sparkles"
        case .changed: return "arrow.up.circle"
        case .deprecated: return "exclamationmark.triangle"
        case .removed: return "minus.circle"
        case .fixed: return "wrench.and.screwdriver"
        case .security: return "lock.shield"
        case .other, .untitled: return "list.bullet"
        }
    }

    var tint: Color {
        switch self {
        case .added: return Color(nsColor: .systemBlue)
        case .changed: return Color(nsColor: .systemPurple)
        case .deprecated: return Color(nsColor: .systemYellow)
        case .removed: return Color(nsColor: .systemRed)
        case .fixed: return Color(nsColor: .systemGreen)
        case .security: return Color(nsColor: .systemOrange)
        case .other, .untitled: return Color(nsColor: .systemGray)
        }
    }
}

extension WhatsNewContent {
    var title: String {
        switch mode {
        case .installed: return String(localized: "What's New in Origami \(version)")
        case .available, .ready: return String(localized: "Origami \(version) is available")
        }
    }

    /// The line under the title: the release date, and for a downloaded
    /// update when it will be installed.
    var subtitle: String? {
        let day = date.map { ReleaseNotes.displayDate($0) }
        switch mode {
        case .ready:
            let note = String(localized: "Downloaded. It will be installed when you quit Origami.")
            return day.map { "\($0) · \(note)" } ?? note
        case .installed, .available:
            return day
        }
    }

    /// The main button.
    var primaryTitle: String {
        switch mode {
        case .installed: return String(localized: "Continue")
        case .available: return String(localized: "Install Update…")
        case .ready: return String(localized: "Install and Relaunch")
        }
    }
}

struct WhatsNewView: View {
    let content: WhatsNewContent
    /// Inside a scroll view of a fixed height. Off when measuring how tall
    /// the notes are.
    var scrolls = true
    var openNotes: () -> Void = {}
    var later: () -> Void = {}
    var primary: () -> Void = {}

    static let width: CGFloat = 520

    var body: some View {
        VStack(spacing: 0) {
            header
                // Under the transparent title bar and its buttons.
                .padding(.top, 22)
                .padding(.bottom, 20)
                .padding(.horizontal, 32)

            Divider()

            if scrolls {
                ScrollView {
                    notes
                }
            } else {
                notes
            }

            Divider()

            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: WhatsNewView.width)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
                .padding(.bottom, 4)
            Text(content.title)
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle = content.subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 24) {
            if content.sections.isEmpty {
                Text("The notes for this version are on GitHub.")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            ForEach(Array(content.sections.enumerated()), id: \.offset) { entry in
                WhatsNewSectionView(section: entry.element)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: openNotes) {
                HStack(spacing: 4) {
                    Text("View on GitHub")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.link)
            .help(content.notesURL?.absoluteString ?? "")
            Spacer(minLength: 0)
            if content.mode != .installed {
                Button(action: later) {
                    Text("Later")
                        .frame(minWidth: 60)
                }
                .keyboardShortcut(.cancelAction)
            }
            // Drawn in the accent colour even while the window is not key:
            // it opens after an update without taking the keyboard, and its
            // main button should still look like one.
            Button(action: primary) {
                Text(content.primaryTitle)
            }
            .buttonStyle(OrigamiPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }
}

/// A section: its badge and title, and its entries as rows of one card.
struct WhatsNewSectionView: View {
    let section: ReleaseNotes.Section

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = section.kind.title {
                HStack(spacing: 10) {
                    Image(systemName: section.kind.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(section.kind.tint))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, 2)
            }

            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(section.items.enumerated()), id: \.offset) { entry in
                    if entry.offset > 0 {
                        Divider()
                            .padding(.leading, 16)
                    }
                    WhatsNewItemRow(item: entry.element)
                }
            }
            .background(shape.fill(cardFill))
            .overlay(shape.strokeBorder(origamiSeparator(contrast), lineWidth: 1))
        }
    }

    private var cardFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }
}

struct WhatsNewItemRow: View {
    let item: ReleaseNotes.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = item.title {
                Text(WhatsNewItemRow.attributed(title))
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(WhatsNewItemRow.attributed(item.body))
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(WhatsNewItemRow.attributed(item.body))
                    .font(.callout)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    /// Inline Markdown (bold, `code`, links) as styled text. Text that is
    /// not valid Markdown is shown as it is.
    static func attributed(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

/// Owns the What's New window.
final class WhatsNewWindowController: NSObject, NSWindowDelegate {
    /// Called once the window has closed, with what it was showing.
    var onClose: ((WhatsNewContent) -> Void)?
    /// The main button of an update that is not installed yet.
    var onInstall: ((WhatsNewContent.Mode) -> Void)?

    private var window: OrigamiWindow?
    private(set) var content: WhatsNewContent?

    var isShowing: Bool { window?.isVisible ?? false }

    /// Shows `content`. With `activate` (the user asked for it) Origami
    /// comes to the front and the window takes the keyboard. Without it
    /// (the first launch after an update) the window is put in front once
    /// but the app the user is in keeps the keyboard.
    func show(_ content: WhatsNewContent, activate: Bool) {
        let replacing = self.content
        self.content = content
        let target = window ?? makeWindow()
        target.title = content.title
        target.setAccessibilityLabel(content.title)
        let hosting = NSHostingView(rootView: view(for: content, measuring: false))
        target.contentView = hosting
        target.setContentSize(size(for: content, in: target))
        if window == nil || replacing == nil || !target.isVisible {
            target.center()
        }
        window = target
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
        } else {
            target.orderFrontRegardless()
        }
        Announcer.say(content.title)
    }

    func close() {
        window?.performClose(nil)
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let content else { return }
        self.content = nil
        onClose?(content)
    }

    // MARK: Private

    private func view(for content: WhatsNewContent, measuring: Bool) -> WhatsNewView {
        WhatsNewView(content: content,
                     scrolls: !measuring,
                     openNotes: { [weak self] in self?.openNotes() },
                     later: { [weak self] in self?.close() },
                     primary: { [weak self] in self?.primary() })
    }

    /// How tall the window may be: the screen between the menu bar and the
    /// Dock, with a margin.
    private func maximumHeight(for window: NSWindow) -> CGFloat {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        let chrome = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: 100)).height - 100
        return max(320, min(760, visible - 40 - chrome))
    }

    /// The notes' full height, or less when the screen is too short.
    private func size(for content: WhatsNewContent, in window: NSWindow) -> NSSize {
        let measure = NSHostingView(rootView: view(for: content, measuring: true))
        let natural = measure.fittingSize.height
        return NSSize(width: WhatsNewView.width, height: min(natural, maximumHeight(for: window)))
    }

    private func openNotes() {
        if let url = content?.notesURL ?? URL(string: UpdateInfo.releasesPage) {
            NSWorkspace.shared.open(url)
        }
    }

    private func primary() {
        guard let content else { return }
        switch content.mode {
        case .installed:
            close()
        case .available, .ready:
            close()
            onInstall?(content.mode)
        }
    }

    private func makeWindow() -> OrigamiWindow {
        let created = OrigamiWindow(
            contentRect: NSRect(x: 0, y: 0, width: WhatsNewView.width, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.closesOnEscape = true
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        created.delegate = self
        return created
    }
}
