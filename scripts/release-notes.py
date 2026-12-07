#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Prints the release notes of one version, taken from CHANGELOG.md.

    python3 scripts/release-notes.py 2.2.0                  # Markdown
    python3 scripts/release-notes.py 2.2.0 --format html    # HTML fragment
    python3 scripts/release-notes.py 2.2.0 --heading        # with "## [2.2.0] - date"
    python3 scripts/release-notes.py --self-test

The release workflow uses the Markdown as the body of the GitHub Release and
the HTML as the release notes in the update feed (appcast.xml), where the
app's update banner takes its "what's new" lines from.

The section printed is the one headed "## [<version>]". If there is none,
the "## [Unreleased]" section is used, so that a pre-release such as
2.2.0-beta.1 can be cut before the changelog is given its heading. With
neither, or with an empty section, the script fails: a release without
notes is a mistake.

With --heading the Markdown starts with the section's own heading line, such
as "## [2.2.0] - 2026-12-07". The build bundles that form with the app as
ReleaseNotes.md, so its What's New window can show the release date.

The HTML is a fragment with no DOCTYPE and no <body>. Sparkle's
generate_appcast embeds such a file in the feed as the item's description.
"""

import argparse
import html
import pathlib
import re
import sys

HEADING = re.compile(r"^## \[(?P<name>[^\]]+)\]")
LINK_DEFINITION = re.compile(r"^\[[^\]]+\]:\s+\S+")


def section(changelog, version):
    """The lines under "## [version]", without the heading itself."""
    found = None
    lines = []
    for line in changelog.splitlines():
        match = HEADING.match(line)
        if match:
            if found is not None:
                break
            if match.group("name").lower() == version.lower():
                found = match.group("name")
            continue
        if found is not None and not LINK_DEFINITION.match(line):
            lines.append(line.rstrip())
    while lines and not lines[0]:
        lines.pop(0)
    while lines and not lines[-1]:
        lines.pop()
    return lines if found is not None else None


def chosen(changelog, version):
    """The name of the section used for `version`: its own, else that of
    its release without a pre-release suffix (2.1.2 for 2.1.2-rc.1), else
    Unreleased. None when none of them has a list item."""
    names = [version]
    base = version.split("-", 1)[0]
    if base != version:
        names.append(base)
    names.append("Unreleased")
    for name in names:
        lines = section(changelog, name)
        if lines and any(line.startswith(("-", "*")) for line in lines):
            return name
    return None


def notes(changelog, version):
    """The section for `version`, else for its release without a pre-release
    suffix (2.1.2 for 2.1.2-rc.1), else the Unreleased one."""
    name = chosen(changelog, version)
    return section(changelog, name) if name else None


def heading(changelog, version):
    """The heading line of the section `notes` uses, such as
    "## [2.2.0] - 2026-12-07"."""
    name = chosen(changelog, version)
    if not name:
        return None
    for line in changelog.splitlines():
        match = HEADING.match(line)
        if match and match.group("name").lower() == name.lower():
            return line.rstrip()
    return None


def inline(text):
    """Markdown inside a line as HTML: links, bold, code, emphasis."""
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*([^*\s][^*]*)\*(?!\w)", r"<em>\1</em>", text)
    text = re.sub(
        r"\[([^\]]+)\]\(([^)\s]+)\)",
        lambda m: '<a href="%s">%s</a>' % (m.group(2).replace('"', "%22"), m.group(1)),
        text,
    )
    return text


def to_html(lines):
    """The subset of Markdown the changelog uses: ### headings, one level
    of list items that may wrap, and paragraphs."""
    out = []
    item = None
    paragraph = None

    def close():
        nonlocal item, paragraph
        if item is not None:
            out.append("<li>%s</li>" % inline(" ".join(item)))
            item = None
        if paragraph is not None:
            out.append("<p>%s</p>" % inline(" ".join(paragraph)))
            paragraph = None

    in_list = False

    def end_list():
        nonlocal in_list
        if in_list:
            out.append("</ul>")
            in_list = False

    for line in lines:
        stripped = line.strip()
        if not stripped:
            close()
            continue
        if stripped.startswith("#"):
            close()
            end_list()
            out.append("<h3>%s</h3>" % inline(stripped.lstrip("#").strip()))
        elif re.match(r"^[-*] ", stripped) and not line.startswith("   "):
            close()
            if not in_list:
                out.append("<ul>")
                in_list = True
            item = [stripped[2:].strip()]
        elif item is not None and line.startswith(" "):
            item.append(stripped)
        elif paragraph is not None:
            paragraph.append(stripped)
        else:
            close()
            end_list()
            paragraph = [stripped]
    close()
    end_list()
    return "\n".join(out)


def self_test():
    sample = "\n".join([
        "# Changelog",
        "",
        "## [Unreleased]",
        "",
        "### Added",
        "",
        "- Something not out yet.",
        "",
        "## [2.2.0] - 2026-12-08",
        "",
        "### Added",
        "",
        "- **Set exact size**: type a size,",
        "  or pick a preset. See `docs/GUIDE.md`.",
        "- A [guide](https://example.com/a?b=1&c=2) with <angle> brackets.",
        "",
        "### Fixed",
        "",
        "- One fix.",
        "",
        "## [2.1.1] - 2026-12-01",
        "",
        "- Older.",
        "",
        "[2.2.0]: https://example.com/compare",
    ])
    lines = notes(sample, "2.2.0")
    assert lines[0] == "### Added" and lines[-1] == "- One fix.", lines
    assert not any("Older" in line or "example.com/compare" in line for line in lines)
    assert not any("not out yet" in line for line in lines)

    page = to_html(lines)
    assert page.count("<li>") == 3 and page.count("<ul>") == 2 == page.count("</ul>"), page
    assert "<h3>Added</h3>" in page and "<h3>Fixed</h3>" in page
    assert "<li><strong>Set exact size</strong>: type a size, or pick a preset. See <code>docs/GUIDE.md</code>.</li>" in page, page
    assert '<a href="https://example.com/a?b=1&amp;c=2">guide</a> with &lt;angle&gt; brackets.' in page, page
    # What makes generate_appcast embed the file in the feed.
    assert "<!DOCTYPE" not in page and "<body" not in page

    # A release candidate uses the notes of the release it leads to.
    assert notes("# Changelog\n\n## [Unreleased]\n\n## [1.2.0]\n\n- Second.\n", "1.2.0-rc.1") == notes(
        "# Changelog\n\n## [Unreleased]\n\n## [1.2.0]\n\n- Second.\n", "1.2.0")
    # A version without its own heading falls back to Unreleased.
    assert notes(sample, "2.3.0-beta.1") == ["### Added", "", "- Something not out yet."]
    # The heading travels with the bundled notes, for the release date.
    assert heading(sample, "2.2.0") == "## [2.2.0] - 2026-12-08"
    assert heading(sample, "2.3.0-beta.1") == "## [Unreleased]"
    assert heading("# Changelog\n", "1.0.0") is None
    # No section with a list item at all is an error.
    assert notes("# Changelog\n\n## [Unreleased]\n\n## [1.0.0]\n\n- First.\n", "9.9.9") is None
    assert notes("# Changelog\n", "1.0.0") is None

    # The real changelog must give notes for its newest version.
    root = pathlib.Path(__file__).resolve().parent.parent
    changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
    newest = next((m.group("name") for m in map(HEADING.match, changelog.splitlines())
                   if m and m.group("name") != "Unreleased"), None)
    assert newest, "CHANGELOG.md has no version heading"
    real = notes(changelog, newest)
    assert real, "no notes for %s" % newest
    assert "<li>" in to_html(real)
    print("release-notes.py: self-test passed (newest version in CHANGELOG.md: %s)" % newest)


def main():
    parser = argparse.ArgumentParser(description="Print one version's release notes from CHANGELOG.md.")
    parser.add_argument("version", nargs="?", help="for example 2.2.0 (a leading v is ignored)")
    parser.add_argument("--format", choices=["md", "html"], default="md")
    parser.add_argument("--changelog", default=None, help="path of the changelog (default: CHANGELOG.md beside scripts/)")
    parser.add_argument("--heading", action="store_true",
                        help="start the Markdown with the section's heading line")
    parser.add_argument("--self-test", action="store_true")
    arguments = parser.parse_args()

    if arguments.self_test:
        self_test()
        return 0
    if not arguments.version:
        parser.error("a version is required")

    path = pathlib.Path(arguments.changelog) if arguments.changelog else \
        pathlib.Path(__file__).resolve().parent.parent / "CHANGELOG.md"
    version = arguments.version[1:] if arguments.version.startswith("v") else arguments.version
    changelog = path.read_text(encoding="utf-8")
    lines = notes(changelog, version)
    if not lines:
        print("release-notes.py: %s has no notes for %s and no Unreleased section with entries."
              % (path.name, version), file=sys.stderr)
        return 1
    if arguments.format == "html":
        print(to_html(lines))
    elif arguments.heading:
        print("\n".join([heading(changelog, version), ""] + lines))
    else:
        print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
