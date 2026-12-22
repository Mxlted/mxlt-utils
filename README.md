<p align="center">
  <img src="Resources/AppIcon.png" width="112" alt="mxlt-utils icon">
</p>

<h1 align="center">mxlt-utils</h1>

<p align="center"><strong>Small tools. Your way.</strong></p>
<p align="center">Quit apps when you close their last window. Scroll by holding the mouse wheel.<br>Automatically eject installers when you close them in Finder.</p>

<p align="center">
  <a href="https://github.com/Mxlted/mxlt-utils/releases"><img src="https://img.shields.io/github/v/release/Mxlted/mxlt-utils?label=release&amp;color=b74a18" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-555555?logo=apple&amp;logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-arm64-555555" alt="Apple silicon builds">
  <a href="https://github.com/Mxlted/mxlt-utils/actions/workflows/ci.yml"><img src="https://github.com/Mxlted/mxlt-utils/actions/workflows/ci.yml/badge.svg?branch=main" alt="Build and test status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-b74a18" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/Mxlted/mxlt-utils/releases/download/v0.5.4/mxlt-utils-0.5.4-macos-arm64.dmg"><strong>Download for Mac</strong></a> ·
  <a href="https://github.com/Mxlted/mxlt-utils/releases/download/v0.5.4/SHA256SUMS.txt">Checksums</a> ·
  <a href="https://github.com/Mxlted/mxlt-utils/releases">Release notes</a> ·
  <a href="https://github.com/Mxlted/mxlt-utils/issues/new/choose">Report an issue</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/settings-light.png">
    <img src="docs/images/settings.png" width="688" alt="Middle scrolling settings with a local preview, speed, dead zone, smoothing, direction and app exceptions">
  </picture>
</p>

## Quit on Close

Close an app’s last window with the red button or **⌘W** and mxlt-utils asks it to quit. This also works when you close the last native tab with **×** or a middle click.

Minimized windows and windows on other Spaces still count. A save prompt, a canceled close or a replacement window keeps the app running.

If TextEdit, Preview or QuickTime Player opens straight to a file picker, clicking **Cancel** quits the app when no other windows are open.

Only the red button supports **Quit after any window** and **Shift-click to force quit**. Both options are off by default. Force quitting can discard unsaved work.

## Middle scrolling

Open **Middle scrolling → Try scrolling** in Settings to test your speed and dead zone before enabling the feature.

Hold the middle button and move the pointer in any direction, even diagonally. The farther you move, the faster you scroll. Hold still to keep that speed.

Return to the starting point to pause. Release the button or press **Esc** to stop. Scrolling stays with the original window even if the pointer crosses into another one.

A quick middle click goes to the window where you pressed. If that window moves, closes or gets covered before the click lands, mxlt-utils cancels the click. Regular wheel and trackpad scrolling stay unchanged.

## Auto-eject installers

Turn on **Auto-eject installers** in the menu bar or **Settings → General** and allow Finder access when prompted. After you close the last Finder window or tab showing the installer, mxlt-utils waits a second and ejects the disk image. Minimizing a window or browsing away keeps it mounted.

This works with read-only DMGs that mount a single volume with an app or installer package at the top level. A busy disk stays mounted. The downloaded DMG stays on your Mac.

## Per-app exceptions

While using an app, open the mxlt-utils menu and choose **Keep [app] running** or **Disable middle scrolling in [app]**. Each feature has its own list.

- **Quit on Close** leaves Music, Spotify, Mail, Messages, FaceTime, Terminal and iTerm running by default.
- **Middle scrolling** skips Blender by default so you can still orbit the view with a middle drag.

## Access & privacy

All features are off on first launch. Quit on Close and Middle scrolling use **System Settings → Privacy & Security → Accessibility**. Auto-eject uses **Privacy & Security → Automation → mxlt-utils → Finder** independently.

mxlt-utils uses Accessibility to check which windows are open and respond to the middle button. All processing stays on your Mac. No accounts, telemetry or network requests.

## For developers

Open [Package.swift](Package.swift) in Xcode 16.4 or later. The app uses SwiftUI and AppKit with no third-party runtime dependencies.

Run the checks with [`./scripts/check.sh`](scripts/check.sh). [`./scripts/build.sh`](scripts/build.sh) creates an ad hoc build at `build/mxlt-utils.app`.

[Development](docs/DEVELOPMENT.md) · [Architecture](docs/ARCHITECTURE.md) · [Testing & compatibility](docs/TESTING.md) · [Contributing](CONTRIBUTING.md)

---

[MIT license](LICENSE) · Quit on Close is adapted from [CallQuits](https://github.com/Mxlted/CallQuits). See [source credits](docs/PROVENANCE.md).
