// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct AboutSettingsTab: View {
    let env: UIEnvironment
    @State private var showsAcknowledgements = false

    init(env: UIEnvironment) {
        self.env = env
    }

    private var versionText: String {
        let build = AppInfo.build
        if build.isEmpty {
            return String(localized: "Version \(AppInfo.version)")
        }
        return String(localized: "Version \(AppInfo.version) (\(build))")
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            Text(verbatim: "Origami")
                .font(.title2.weight(.semibold))

            Text(versionText)
                .foregroundColor(.secondary)
                .textSelection(.enabled)

            Text("Pinch to resize any window.")
                .padding(.top, 4)

            HStack(spacing: 16) {
                Button(action: { openWhatsNew() }) {
                    Text("What's New")
                }
                Link(destination: OrigamiLinks.guide) {
                    Text("User Guide")
                }
                Link(destination: OrigamiLinks.repository) {
                    Text("Website")
                }
                Button(action: { showsAcknowledgements = true }) {
                    Text("Acknowledgements")
                }
            }
            .buttonStyle(.link)
            .padding(.top, 10)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text("Free software under the")
                Link(destination: OrigamiLinks.licence) {
                    Text(verbatim: "GNU GPL-3.0")
                }
            }
            .font(.footnote)
            .foregroundColor(.secondary)

            Text(AppInfo.copyright)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(width: SettingsTab.about.contentSize.width,
               height: SettingsTab.about.contentSize.height)
        .sheet(isPresented: $showsAcknowledgements) {
            AcknowledgementsSheet(isPresented: $showsAcknowledgements)
        }
    }

    private func openWhatsNew() {
        env.actions.showWhatsNew()
    }
}

struct AcknowledgementsSheet: View {
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Acknowledgements")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            credit(name: "Kenty Wang",
                   detail: String(localized: "Wrote the original Origami, which this app continues."))
            credit(name: "Keith Smiley",
                   detail: String(localized: "ModMove, the basis for moving and resizing windows with modifier keys. MIT licence."))
            credit(name: "Johan Nordberg",
                   detail: String(localized: "Multitouch trackpad work that made reading raw finger positions possible."))

            Text("Origami is free software, released under the GNU General Public License, version 3. The full licence texts are in the source repository.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Link(destination: OrigamiLinks.repository) {
                    Text("Source on GitHub")
                }
                Spacer()
                Button(action: { isPresented = false }) {
                    Text("Done")
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 400)
    }

    private func credit(name: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
