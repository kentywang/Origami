// SPDX-License-Identifier: GPL-3.0-or-later
//
// What Origami knows about a new version, and what it shows for it: the
// phases an update goes through, and the few lines of "what's new" taken
// from its release notes. Nothing here touches Sparkle or the screen, so it
// can all be tested.

import Foundation

/// A version worth telling the user about.
struct UpdateInfo: Equatable {
    /// The version shown to the user, such as "2.2.0".
    let version: String
    /// A few short lines of what changed. May be empty.
    let summary: [String]
    /// The page with the full release notes.
    let notesURL: URL?
    /// The full release notes, Markdown or HTML, for the What's New window.
    let releaseNotes: String?
    /// When the version was released, if known.
    let date: Date?

    static let releasesPage = "https://github.com/kentywang/Origami/releases"

    /// The release page of a version, for when the feed names none.
    static func releasePage(forVersion version: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-+")
        guard !version.isEmpty, version.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return URL(string: releasesPage)
        }
        return URL(string: "\(releasesPage)/tag/v\(version)")
    }

    // MARK: Kept between launches

    /// The form stored in the preferences, so that the summary found before
    /// an update is still there to show after the relaunch into it.
    var stored: [String: Any] {
        var dictionary: [String: Any] = ["version": version, "summary": summary]
        if let notesURL { dictionary["notes"] = notesURL.absoluteString }
        if let releaseNotes { dictionary["text"] = releaseNotes }
        if let date { dictionary["date"] = date.timeIntervalSince1970 }
        return dictionary
    }

    init(version: String, summary: [String], notesURL: URL?, releaseNotes: String? = nil, date: Date? = nil) {
        self.version = version
        self.summary = summary
        self.notesURL = notesURL
        self.releaseNotes = releaseNotes
        self.date = date
    }

    init?(stored: Any?) {
        guard let dictionary = stored as? [String: Any],
              let version = dictionary["version"] as? String, !version.isEmpty else { return nil }
        self.version = version
        self.summary = (dictionary["summary"] as? [String]) ?? []
        self.notesURL = (dictionary["notes"] as? String).flatMap { URL(string: $0) }
        self.releaseNotes = dictionary["text"] as? String
        self.date = (dictionary["date"] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    /// What to show after launching into `version`: the summary saved when
    /// that version was found, or else one made from the notes bundled with
    /// the app (the update was installed by hand, by Homebrew, or from a
    /// version that did not save one). The full notes for the What's New
    /// window are the bundled ones, which are always this version's.
    static func installed(version: String, saved: UpdateInfo?, bundledNotes: String? = nil) -> UpdateInfo {
        let same = saved?.version == version ? saved : nil
        let text = bundledNotes ?? same?.releaseNotes
        let date = same?.date ?? bundledNotes.flatMap { notes -> Date? in
            let parsed = ReleaseNotes.parse(notes)
            return parsed.version == version ? parsed.date : nil
        }
        if let same, !same.summary.isEmpty {
            return UpdateInfo(version: version,
                              summary: same.summary,
                              notesURL: same.notesURL ?? releasePage(forVersion: version),
                              releaseNotes: text,
                              date: date)
        }
        return UpdateInfo(version: version,
                          summary: ReleaseNotesSummary.lines(from: bundledNotes ?? same?.releaseNotes),
                          notesURL: same?.notesURL ?? releasePage(forVersion: version),
                          releaseNotes: text,
                          date: date)
    }

    /// The release notes shipped inside the app, if the build bundled any.
    static func bundledReleaseNotes(in bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

/// Where an update stands.
enum UpdatePhase: Equatable {
    /// Nothing to show.
    case none
    /// A new version exists and waits for the user to install it.
    case available(UpdateInfo)
    /// "Update automatically" is on and the new version is being fetched.
    case downloading(UpdateInfo)
    /// Downloaded; it installs when Origami quits, or now if the user asks.
    case ready(UpdateInfo)
    /// This launch is the first of a new version.
    case installed(UpdateInfo)

    var info: UpdateInfo? {
        switch self {
        case .none: return nil
        case .available(let info), .downloading(let info), .ready(let info), .installed(let info): return info
        }
    }

    /// Whether the phase has a banner. A download in progress has only its
    /// row in the menu: there is nothing for the user to do yet.
    var hasBanner: Bool {
        switch self {
        case .available, .ready, .installed: return true
        case .none, .downloading: return false
        }
    }
}

/// What can happen to an update.
enum UpdateEvent: Equatable {
    /// A check found a new version. `automatic` is the "Update
    /// automatically" setting at that moment.
    case found(UpdateInfo, automatic: Bool)
    /// The updater leaves it to Origami to tell the user about a version
    /// found by a scheduled check.
    case offered(UpdateInfo)
    /// The new version is downloaded and will be installed on quit.
    case readyToInstall(UpdateInfo)
    /// Origami was launched for the first time in a new version.
    case launchedUpdated(UpdateInfo)
    /// The updater has finished a check. A download that has not become
    /// ready by now has failed.
    case cycleFinished
    /// The updater has closed the offer of a version: the user dismissed
    /// or skipped it in the updater's own window, or it could not be
    /// installed.
    case sessionEnded
    /// The user has seen What's New for the new version and closed it.
    case acknowledged
}

enum UpdateFlow {
    /// The phase after `event`, and whether the banner should come up for
    /// it. The banner is only raised when there is something new to say;
    /// the same news twice (a daily check finding the version that is
    /// already waiting) changes nothing.
    static func reduce(_ phase: UpdatePhase, _ event: UpdateEvent) -> (phase: UpdatePhase, showsBanner: Bool) {
        switch event {
        case .found(let info, let automatic):
            switch phase {
            case .ready(let current) where current.version == info.version,
                 .available(let current) where current.version == info.version,
                 .downloading(let current) where current.version == info.version:
                return (phase, false)
            default:
                // Found is not yet a reason to interrupt: either it is being
                // downloaded, or the updater says next who shows it.
                return (automatic ? .downloading(info) : .available(info), false)
            }
        case .offered(let info):
            if case .ready(let current) = phase, current.version == info.version {
                return (phase, false)
            }
            return (.available(info), true)
        case .readyToInstall(let info):
            if phase == .ready(info) { return (phase, false) }
            return (.ready(info), true)
        case .launchedUpdated(let info):
            return (.installed(info), true)
        case .cycleFinished:
            if case .downloading = phase { return (.none, false) }
            return (phase, false)
        case .sessionEnded:
            switch phase {
            case .available, .downloading: return (.none, false)
            case .none, .ready, .installed: return (phase, false)
            }
        case .acknowledged:
            if case .installed = phase { return (.none, false) }
            return (phase, false)
        }
    }
}

/// Turns release notes (the HTML or Markdown of a changelog section) into a
/// few plain lines for the banner.
enum ReleaseNotesSummary {
    static let maximumLines = 4
    static let maximumLength = 110

    /// The first `maximumLines` list items of the notes, without markup,
    /// each cut at a word to `maximumLength` characters. When the notes have
    /// no list, their first paragraphs are used. Headings are left out.
    static func lines(from notes: String?,
                      maximumLines: Int = ReleaseNotesSummary.maximumLines,
                      maximumLength: Int = ReleaseNotesSummary.maximumLength) -> [String] {
        guard let notes, !notes.isEmpty, maximumLines > 0 else { return [] }

        var bullets: [String] = []
        var paragraphs: [String] = []
        var current: (text: String, isBullet: Bool)?

        func flush() {
            guard let item = current else { return }
            current = nil
            let text = plain(item.text)
            guard !text.isEmpty else { return }
            if item.isBullet { bullets.append(text) } else { paragraphs.append(text) }
        }

        for rawLine in blocks(notes).components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") || line.hasPrefix(headingMark) {
                flush()
            } else if let item = bulletText(line) {
                flush()
                current = (item, true)
            } else if current != nil, rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") || current?.isBullet == false {
                // A wrapped line of the item or paragraph before it.
                current?.text += " " + line
            } else {
                flush()
                current = (line, false)
            }
        }
        flush()

        let chosen = bullets.isEmpty ? paragraphs : bullets
        return chosen.prefix(maximumLines).map { shortened($0, to: maximumLength) }
    }

    // MARK: Pieces

    private static let headingMark = "\u{1}H"
    private static let bulletMark = "\u{1}B"

    /// HTML block structure as lines: one per list item, paragraph or
    /// heading, with the tags gone. Markdown passes through untouched.
    private static func blocks(_ notes: String) -> String {
        var text = notes.replacingOccurrences(of: "\r\n", with: "\n")
        guard text.contains("<") else { return text }
        // Inside HTML a line break is only a space.
        if text.range(of: "<(li|p|ul|ol|h[1-6]|br)[ >/]", options: [.regularExpression, .caseInsensitive]) != nil {
            text = text.replacingOccurrences(of: "\n", with: " ")
        }
        let replacements: [(String, String)] = [
            ("<li[^>]*>", "\n\(bulletMark)"),
            ("<h[1-6][^>]*>", "\n\(headingMark)"),
            ("</(li|p|h[1-6]|ul|ol|div)>", "\n\n"),
            ("<(p|div|ul|ol)[^>]*>", "\n\n"),
            ("<br[^>]*>", "\n\n"),
            ("<[^>]+>", ""),
        ]
        for (pattern, replacement) in replacements {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    /// The text of a list item, or `nil` when the line is not one.
    private static func bulletText(_ line: String) -> String? {
        if line.hasPrefix(bulletMark) { return String(line.dropFirst(bulletMark.count)) }
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        if let range = line.range(of: "^[0-9]{1,2}[.)] ", options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        return nil
    }

    /// Inline markup and entities removed, spaces collapsed.
    static func plain(_ text: String) -> String {
        var result = text
        let patterns: [(String, String)] = [
            ("!\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),      // images
            ("\\[([^\\]]+)\\]\\([^)]*\\)", "$1"),       // links
            ("\\*\\*([^*]+)\\*\\*", "$1"),              // bold
            ("__([^_]+)__", "$1"),
            ("`([^`]*)`", "$1"),                         // code
            ("(?<![\\w*])\\*([^*\\s][^*]*)\\*(?!\\w)", "$1"), // emphasis
        ]
        for (pattern, replacement) in patterns {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
            ("&#39;", "'"), ("&apos;", "'"), ("&rsaquo;", "›"), ("&hellip;", "…"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&times;", "×"), ("&amp;", "&"),
        ]
        for (entity, character) in entities {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// `text`, or its beginning up to the last whole word that fits, with
    /// an ellipsis.
    static func shortened(_ text: String, to length: Int) -> String {
        guard text.count > length, length > 1 else { return text }
        let head = String(text.prefix(length - 1))
        let cut: String
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) > length / 2 {
            cut = String(head[..<space])
        } else {
            cut = head
        }
        let trimmed = cut.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.-–—"))
        return trimmed + "…"
    }
}
