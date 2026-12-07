# Changelog

All notable changes to Origami are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Versions 2.0.0 to 2.2.1 were released from the fork
[ArioMoniri/Origami](https://github.com/ArioMoniri/Origami), and the version
links below point at its releases.

## [Unreleased]

## [2.2.1] - 2026-12-07

### Added

- **What's New, in the app.** A window lists what changed in a version, by
  section (New, Improved, Fixed, Removed, Security), with each change as its
  own row and links that open on GitHub. It opens once by itself on the first
  launch after an update, and from the menu, from Settings › About › What's
  New and from **Release Notes** in the update banner, which no longer opens
  the browser. For a version that is not installed yet it offers **Install
  Update…**; **View on GitHub** opens the release page.

### Changed

- After an update, What's New opens instead of the "Updated to" banner. The
  banner went away by itself after twenty seconds, and right after a relaunch
  or a login it was easy never to see it. The first row of the menu, **What's
  New in Origami**, stays until the window has been closed once.

### Fixed

- Settings › Gestures › Window sizes no longer shows "Name" on every size
  without a name. Such a size shows its aspect ratio (16:10, 16:9, 4:3…)
  where the name would go, and the name can still be typed there.

## [2.2.0] - 2026-12-07

### Added

- **Crash reports, kept on your Mac.** If Origami crashes, the next time it
  opens a banner under the menu bar icon says "Origami quit unexpectedly last
  time", once, with **View Report**, **Report on GitHub…** and **Dismiss**; a
  row in the menu brings it back until you dismiss it. Origami sends nothing:
  reporting opens a new issue in your browser with a short summary filled in
  for you to read, edit and submit yourself, and shows the report in Finder
  so you can attach it if you want to.
- Settings › General › Diagnostics: the number of crash reports kept, **Show
  in Finder**, **Copy Diagnostics** (Origami and macOS versions, Mac model,
  your settings and a short list of Origami's own recent events), **Report a
  Problem…** and **Delete All**. At most 10 reports are kept, for 30 days.
  Window titles, app names, typed text and finger positions are never
  recorded. [PRIVACY.md](PRIVACY.md) says exactly what is stored and where.
- The bug report form asks for the diagnostics and the crash report.
- **Exact size shortcut**: a keyboard shortcut of your choice opens the
  **Set Exact Size** panel from any app. Record it in Settings › Gestures ›
  Window sizes: click the field and press the keys, with at least one of ⌃, ⌥
  or ⌘ (⌃⌥⌘S is offered with one click). Pressing it opens the panel for the
  window under the pointer, or else for the front window of the app you are
  in, filled with that window's size; type, press Return, and the keyboard is
  back where it was. Pressing it again closes the panel. No shortcut is set
  until you record one. Settings warns when the keys are ones macOS or most
  apps already use, such as ⌘Q, or when another app holds them. The shortcut
  is shown beside **Custom Size…** in the menu.
- Shortcuts action **Set Window Size** (macOS 13 or later), with a width and a
  height.

## [2.1.2] - 2026-12-07

### Added

- After any update, however it was installed, a banner says "Updated to" the
  new version with the first lines of what changed. The notes travel inside
  the app, so this also works after a Homebrew or manual update.
- **Set exact size**: give a window a size by typing numbers. After a resize
  the size shown by the gesture indicator stays for two seconds and can be
  clicked; a small panel opens under it with width and height fields, a lock
  for the proportions and a row of size presets. The same sizes are in the
  menu under **Resize Window To**, with **Custom Size…**, and act on the window
  Origami last touched or else the front window of the app you were in. The
  window's top-left corner stays put, the window is kept on its screen, and if
  the app does not allow the size, Origami shows the one it accepted.
- Size presets in Settings › Gestures › Window sizes: 1280 × 800, 1440 × 900,
  1512 × 982, 1920 × 1080, 1024 × 768, iPhone (390 × 844) and iPad
  (768 × 1024) to start with; add, rename and remove your own.
- Every setting has an info button that opens a short guide beside it: a small
  drawing, two or three numbered steps that name the keys you have chosen, and
  when the setting is useful.
- A written user guide, `docs/GUIDE.md`, linked from Settings › About and from
  each guide.
- **Update banner**: when a new version is ready, a small card under the menu
  bar icon says "Origami 2.2.0 is available" with the first lines of what
  changed and **Install and Relaunch**, **Release Notes** and **Later**. After
  an update it says "Updated to 2.2.0" in the same way. It never takes the
  keyboard, goes away by itself, and the first row of the menu brings it
  back until you have dealt with it.

### Fixed

- Onboarding no longer stays on "Waiting for access…" after Origami is switched
  on in System Settings › Privacy & Security › Accessibility. Access is now
  also confirmed by making a real Accessibility call, and checked again the
  moment you come back to Origami.
- An entry left in the Accessibility list by the original Origami, or by an
  earlier build, could be mistaken for this app's. After ten seconds of
  waiting, onboarding and Settings › General now explain this and offer
  **Reset and Ask Again**, which clears Origami's entry and the original
  Origami's (`tccutil reset Accessibility`) and asks macOS again so that this
  copy is listed, and **Restart Origami**, which reopens Origami on the step
  or the Settings pane it was pressed in.
- Settings › Gestures could reach under the Dock on a 1440 × 900 screen. Each
  pane is now given the height that fits between the menu bar and the Dock,
  and scrolls for the rest.
- The keyboard focus ring around the main onboarding button was drawn around an
  earlier, wider frame, past the button's edge. The button now draws its shape
  and its ring from one frame.

### Changed

- **Update automatically** now only decides whether a new version is
  installed without asking. Switched off, Origami still looks for a new
  version once a day and announces it with the banner; it no longer stops
  looking. The "What's New" row in the menu is replaced by the banner's row.
- Release notes are part of the update feed and of each GitHub Release, taken
  from this file by `scripts/release-notes.py`.

- The pictured Accessibility row in onboarding is now a button that opens
  System Settings, and the step says plainly that macOS only lets you turn the
  switch on there.
- The keys to hold can be changed on the practice step of onboarding: click the
  key caps to choose another combination.
- The menu item that ignores the app you were just in now reads **Turn Off in
  "App"** (and **Turn Back On in "App"** once it is ignored), with a tooltip
  that says what it does. It is no longer offered for System Settings, the
  login window, other system agents or background apps.
- The one-line descriptions under the gesture settings are reworded to start
  with what to do.
- The last onboarding step shows Origami's menu open under its menu bar icon
  and a recap of the two gestures, and its text now says what to do next.

## [2.1.1] - 2026-12-06

### Changed

- The disk image window is redesigned: larger, with a tile under each icon and
  a one-line hint on how to start.

## [2.1.0] - 2026-12-06

### Added

- Translations: German, French, Spanish, Italian, Japanese, Simplified Chinese,
  Turkish, Persian and Arabic, the last two right to left. Origami follows the
  language order in System Settings › General › Language & Region, and the
  Shortcuts actions are translated too. The translations are machine-drafted
  and have not yet been reviewed by native speakers or checked on screen;
  corrections are welcome, see CONTRIBUTING.md.
- Support for macOS 12 Monterey, in the same universal app. On macOS 12 the
  Shortcuts actions are not offered, **Open at login** uses a launch agent in
  `~/Library/LaunchAgents` instead of a login item (Origami swaps it for the
  login item after an upgrade to macOS 13 or later), and the settings panes use
  the plain form layout. Built and tested on macOS 26 only: macOS 12 to 25 are
  supported by the build but have not been run by the maintainers.

- Shortcuts actions: **Pause Origami**, **Resume Origami**, **Toggle Origami**
  and **Get Origami Status**. They are available in the Shortcuts app and in
  Spotlight without any setup, run in the background, and work in Focus
  automations. They need macOS 13 or later.
- Onboarding for macOS 27.3 and later, where macOS no longer offers to add an
  app to the list itself: numbered steps for adding Origami by hand, and a
  **Reveal Origami in Finder** button for dragging it into the list. Origami
  still continues on its own as soon as access is on. macOS 12 to 27.2 keep the
  existing flow. Written from reports about the 27.3 betas and not yet checked
  on that release.
- Stage Manager awareness: with Stage Manager showing its strip of recent apps,
  a snapped window is fitted beside the strip instead of over it, and the strip
  itself is never treated as a window to move.
- Tiled windows stay put through a brush of the trackpad: a window that fills a
  half, a quarter or the whole of a display only leaves its place once the
  gesture has travelled about 12 points.
- Notch indicator: on a MacBook with a camera housing, gesture feedback (Move,
  the live size, the pending snap zone, and Paused or Resumed) appears as a
  small pill that grows out of the notch. Other displays, and full-screen
  spaces, keep the floating label. Settings › General offers Automatic,
  Floating only and Off on Macs with a notch; an indicator that was switched
  off stays off.
- Three new gestures. Each is a switch in Settings › Gestures and each is off
  by default, so nothing changes until you turn one on:
  - **Resize one direction at a time.** A pinch that runs mostly left and right
    changes only the width; mostly up and down, only the height. Origami decides
    in the first few millimetres, a diagonal pinch still resizes both ways, and
    carrying on firmly across the locked direction releases it. Shift (keep the
    aspect ratio) takes precedence.
  - **Three-finger swipes.** While holding the modifier keys, swipe three fingers
    left or right to fill that half of the screen, up to fill the screen, and
    down to put the window back where it was before the swipe. The fingers have
    to land together, so a move or resize that picks up a third contact is not
    mistaken for a swipe.
  - **Use with a mouse.** For Macs without a trackpad: while holding the modifier
    keys, drag with the left button to move the window under the pointer, and
    with the right button to resize it from the nearest corner. The drag is kept
    from the app under the pointer; a plain click with the keys held still
    reaches it. Snap to edges works for mouse moves too.

### Fixed

- The Gestures settings pane no longer extends under the Dock on small screens.

- A window dragged slowly towards a display above or below the current one
  stopping at the menu bar or the Dock instead of crossing over.
- A narrow window dragged slowly towards a display to the side stopping at the
  shared edge.

## [2.0.0] - 2026-12-06

A ground-up rebuild of the 2017 app. The gestures are the same; almost
everything underneath them is new.

### Added

- Choice of modifier keys that arm Origami (default ⌥⌘).
- Separate sensitivity settings for moving and resizing.
- Pause and resume from the menu bar.
- Ignored apps: a list of apps Origami never touches.
- Launch at login.
- Gesture indicator showing the current gesture and, while resizing, the live
  window size. Can be switched off.
- Optional snap to edges: release a window against a screen edge to fill that
  half, a corner to fill that quarter, or the top edge to fill the screen.
- Hold Shift while resizing to keep the window's aspect ratio.
- Haptic feedback on Force Touch trackpads.
- Magic Trackpad support, several trackpads at once, and hot-plug.
- Guided onboarding with a practice step that works before any permission has
  been granted.
- Option to move background windows without bringing them to the front.
- Automatic background updates through Sparkle.
- Settings window and a full menu-bar menu.
- Unit tests for the gesture maths, snapping and settings.

### Changed

- Requires macOS 12 Monterey or later (was 10.12).
- Ships as a universal binary for Apple silicon and Intel.
- Distributed as a signed, notarized DMG from GitHub Releases.
- Finger travel is measured in millimetres using the trackpad's real size, so
  the same movement gives the same result on a MacBook trackpad and a Magic
  Trackpad.
- Accessibility permission is detected while the app is running. Origami no
  longer quits and asks to be relaunched after access is granted.
- The project is generated with XcodeGen and builds with `make`.
- README and in-app links rewritten for the new version.

### Fixed

- Crash at launch on Macs with no built-in trackpad (Mac mini, Mac Studio, an
  iMac with a mouse).
- Out-of-bounds read in the touch callback when fewer than two fingers were on
  the trackpad.
- Data race between the multi-touch thread and the main thread, which caused
  occasional window jumps.
- Window jumping when a finger touched down or lifted.
- Purely horizontal or vertical drags, and resizes with one finger held still,
  being ignored.
- Uneven, jittery movement caused by applying touch deltas on an unrelated
  60 Hz timer.
- Slow, precise movements being rounded away to nothing.
- Light touches being rejected by an over-strict finger-size check, which made
  the app appear dead.
- Movement distance depending on a hard-coded trackpad size.
- External trackpads, and trackpads connected after launch, being ignored.
- Confusing first-run permission alert that ended in a forced quit.
- Loss of the Accessibility permission while running going unnoticed.
- The project not building with a current Xcode.

### Removed

- The old Objective-C login-item helper, replaced by the system's login item
  service.
- The storyboard and template leftovers from the original project.
- The duplicate `Orikogi/` icon folder. The icon source is
  `design/app-icon.svg`.

## 1.0 - 2017

The original release by Kenty Wang: hold ⌥⌘, drag with one finger to move a
window and with two fingers to resize it.

[Unreleased]: https://github.com/kentywang/Origami/commits/master
[2.2.1]: https://github.com/ArioMoniri/Origami/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/ArioMoniri/Origami/compare/v2.1.2...v2.2.0
[2.1.2]: https://github.com/ArioMoniri/Origami/compare/v2.1.1...v2.1.2
[2.1.1]: https://github.com/ArioMoniri/Origami/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/ArioMoniri/Origami/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/ArioMoniri/Origami/releases/tag/v2.0.0
