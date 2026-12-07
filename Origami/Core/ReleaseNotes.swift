// SPDX-License-Identifier: GPL-3.0-or-later
//
// The release notes of one version, read into sections and items for the
// What's New window. The notes come either as the Markdown of a CHANGELOG.md
// section (bundled with the app as ReleaseNotes.md) or as the HTML that the
// update feed carries for a new version; both end up as the same model.
// Nothing here touches the screen, so it can all be tested.

import Foundation

struct ReleaseNotes: Equatable {
    /// What a section of the changelog is about, from its Keep a Changelog
    /// heading.
    enum Kind: Equatable {
        case added
        case changed
        case deprecated
        case removed
        case fixed
        case security
        /// Any other heading, as written.
        case other(String)
        /// Items that come before any heading.
        case untitled

        init(heading: String) {
            let text = heading.trimmingCharacters(in: .whitespaces)
            switch text.lowercased() {
            case "added", "new": self = .added
            case "changed", "improved", "improvements": self = .changed
            case "deprecated": self = .deprecated
            case "removed": self = .removed
            case "fixed", "fixes": self = .fixed
            case "security": self = .security
            default: self = text.isEmpty ? .untitled : .other(text)
            }
        }
    }

    /// One entry. Both texts are inline Markdown (bold, `code`, links).
    struct Item: Equatable {
        /// The bold lead-in of the entry, such as "Crash reports, kept on
        /// your Mac.", without its asterisks. `nil` when the entry has none.
        let title: String?
        /// The rest of the entry, or all of it when there is no lead-in.
        let body: String
    }

    struct Section: Equatable {
        let kind: Kind
        let items: [Item]
    }

    /// The version named by the notes' own heading ("## [2.2.0] - …").
    var version: String?
    /// The release date from that heading.
    var date: Date?
    var sections: [Section]

    var isEmpty: Bool { sections.allSatisfy { $0.items.isEmpty } }

    /// Where relative links in the changelog (such as `PRIVACY.md`) point.
    static let repositoryFiles = "https://github.com/kentywang/Origami/blob/HEAD/"

    // MARK: Reading

    /// The notes in `text`, which may be Markdown or an HTML fragment.
    static func parse(_ text: String?) -> ReleaseNotes {
        var notes = ReleaseNotes(version: nil, date: nil, sections: [])
        guard let text, !text.isEmpty else { return notes }
        let markdown = text.contains("<") && looksLikeHTML(text) ? self.markdown(fromHTML: text) : text

        var kind: Kind = .untitled
        var items: [Item] = []
        var current: String?

        func flushItem() {
            guard let entry = current else { return }
            current = nil
            let cleaned = entry.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !cleaned.isEmpty else { return }
            items.append(item(from: resolvingLinks(cleaned)))
        }
        func flushSection() {
            flushItem()
            if !items.isEmpty { notes.sections.append(Section(kind: kind, items: items)) }
            items = []
        }

        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushItem()
            } else if line.hasPrefix("#") {
                let level = line.prefix { $0 == "#" }.count
                let title = String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                if level <= 2 {
                    // The version's own heading, or the document's.
                    flushSection()
                    kind = .untitled
                    if let parsed = versionHeading(title) {
                        notes.version = parsed.version
                        notes.date = parsed.date
                    }
                } else {
                    flushSection()
                    kind = Kind(heading: title)
                }
            } else if let bullet = bulletText(line) {
                flushItem()
                current = bullet
            } else if current != nil {
                // A wrapped line of the entry before it.
                current? += " " + line
            } else {
                current = line
            }
        }
        flushSection()
        return notes
    }

    /// "[2.2.0] - 2026-12-07" → the version and the date.
    static func versionHeading(_ text: String) -> (version: String, date: Date?)? {
        guard let match = text.range(of: "^\\[([^\\]]+)\\]", options: .regularExpression) else { return nil }
        let version = String(text[match].dropFirst().dropLast())
        guard version.lowercased() != "unreleased" else { return (version, nil) }
        var date: Date?
        if let found = text.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2}", options: .regularExpression) {
            date = isoDay.date(from: String(text[found]))
        }
        return (version, date)
    }

    /// Release days are read, and shown, in UTC: a date with no time of
    /// day is the same day wherever it is read.
    private static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// A release date as the user reads it, such as "December 7, 2026".
    static func displayDate(_ date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// The `pubDate` of an update feed item ("Mon, 07 Dec 2026 11:24:33 +0000").
    static func feedDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespaces)) { return date }
        }
        return nil
    }

    // MARK: Pieces

    /// The text of a list item, or `nil` when the line is not one.
    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        if let range = line.range(of: "^[0-9]{1,2}[.)] ", options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        return nil
    }

    /// Splits an entry into its bold lead-in and the rest. "**Exact size
    /// shortcut**: a keyboard shortcut …" becomes "Exact size shortcut" and
    /// "A keyboard shortcut …". A bold phrase that is part of the sentence
    /// ("**Set Window Size** is now …") is not a lead-in.
    static func item(from entry: String) -> Item {
        guard entry.hasPrefix("**"),
              let close = entry.range(of: "**", range: entry.index(entry.startIndex, offsetBy: 2)..<entry.endIndex)
        else { return Item(title: nil, body: entry) }
        var title = String(entry[entry.index(entry.startIndex, offsetBy: 2)..<close.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        var rest = String(entry[close.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !rest.isEmpty else { return Item(title: nil, body: entry) }

        let separators: [Character] = [":", "—", "–"]
        if let first = rest.first, separators.contains(first) {
            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if let last = title.last, ":.!?".contains(last) {
            // The lead-in is a sentence of its own.
        } else {
            return Item(title: nil, body: entry)
        }
        if title.hasSuffix(":") { title = String(title.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard !rest.isEmpty else { return Item(title: nil, body: entry) }
        return Item(title: title, body: capitalizingFirstLetter(rest))
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// Links relative to the repository ("[PRIVACY.md](PRIVACY.md)") made
    /// absolute, so they open the file on GitHub.
    static func resolvingLinks(_ text: String) -> String {
        text.replacingOccurrences(of: "\\]\\((?![a-zA-Z][a-zA-Z0-9+.-]*:|#)([^)\\s]+)\\)",
                                  with: "](\(repositoryFiles)$1)",
                                  options: .regularExpression)
    }

    private static func looksLikeHTML(_ text: String) -> Bool {
        text.range(of: "<(li|p|ul|ol|h[1-6]|br|strong|b|em|code|a)[ >/]",
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// An HTML fragment of the kind `scripts/release-notes.py --format html`
    /// writes, as the Markdown it was made from.
    static func markdown(fromHTML html: String) -> String {
        // Inside HTML a line break is only a space.
        var text = html.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: " ")
        let replacements: [(String, String)] = [
            ("<h([1-6])[^>]*>", "\n\n### "),
            ("</h[1-6]>", "\n\n"),
            ("<li[^>]*>", "\n- "),
            ("</li>", "\n"),
            ("</?(p|div|ul|ol)[^>]*>", "\n\n"),
            ("<br[^>]*>", "\n"),
            ("</?(strong|b)>", "**"),
            ("</?(em|i)>", "*"),
            ("</?code>", "`"),
            ("<a [^>]*href=\"([^\"]*)\"[^>]*>(.*?)</a>", "[$2]($1)"),
            ("<a [^>]*href='([^']*)'[^>]*>(.*?)</a>", "[$2]($1)"),
            ("<[^>]+>", ""),
        ]
        for (pattern, replacement) in replacements {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: [.regularExpression, .caseInsensitive])
        }
        return decodingEntities(text)
    }

    static func decodingEntities(_ text: String) -> String {
        var result = text
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
            ("&#39;", "'"), ("&apos;", "'"), ("&rsaquo;", "›"), ("&lsaquo;", "‹"), ("&hellip;", "…"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&times;", "×"),
        ]
        for (entity, character) in entities {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        // Numeric entities.
        while let range = result.range(of: "&#(x[0-9a-fA-F]+|[0-9]+);", options: .regularExpression) {
            let body = result[range].dropFirst(2).dropLast()
            let value = body.hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            let character = value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
            result.replaceSubrange(range, with: character)
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// What the What's New window shows: a version, how it stands, and its notes.
struct WhatsNewContent: Equatable {
    enum Mode: Equatable {
        /// This is the version running now.
        case installed
        /// A newer version can be installed.
        case available
        /// A newer version is downloaded and installs when Origami quits.
        case ready
    }

    let mode: Mode
    let version: String
    let date: Date?
    let sections: [ReleaseNotes.Section]
    let notesURL: URL?

    /// The notes of `info`: the full text when there is one, else the short
    /// summary saved with it.
    init(info: UpdateInfo, mode: Mode) {
        let notes = ReleaseNotes.parse(info.releaseNotes)
        self.mode = mode
        self.version = info.version
        self.date = info.date ?? (notes.version == info.version ? notes.date : nil)
        if notes.isEmpty {
            let items = info.summary.map { ReleaseNotes.item(from: $0) }
            sections = items.isEmpty ? [] : [ReleaseNotes.Section(kind: .untitled, items: items)]
        } else {
            sections = notes.sections
        }
        self.notesURL = info.notesURL ?? UpdateInfo.releasePage(forVersion: info.version)
    }

    init(mode: Mode, version: String, date: Date?, sections: [ReleaseNotes.Section], notesURL: URL?) {
        self.mode = mode
        self.version = version
        self.date = date
        self.sections = sections
        self.notesURL = notesURL
    }
}
