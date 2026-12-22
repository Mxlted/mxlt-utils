# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

This is a native **macOS** app, and there is no iOS version. `ios` is the closest value the schema allows, chosen for Apple's native conventions. Where iPhone guidance and Mac conventions differ (touch targets, tab bars, edge gestures, hover, text sizes), follow the Mac.

## Users

Four groups, with no single one ahead of the others:

- People who came from Windows and expect closing a window to quit the app and the wheel button to scroll.
- Everyday Mac users with a regular mouse who want a few annoyances gone.
- Mac power users who already run several menu bar utilities and tune each one.
- The author, whose own daily habits the app is built around.

So the defaults and the copy have to work for someone who has never opened a utility's settings, while exceptions and tuning stay in easy reach for someone who will.

They set it up once, then work in other apps. They come back to change an exception, pause everything, or find out why something did or didn't happen.

## Product Purpose

mxlt-utils removes small everyday annoyances from using a Mac. Today it has three independent features:

- **Quit on Close** quits an app when its last window closes.
- **Middle scrolling** scrolls while the mouse wheel is held and the pointer moves.
- **Auto-eject installers** ejects an installer disk image when its last Finder window or tab closes.

It succeeds when the features someone turned on work every time, nobody loses work, and ordinary input feels untouched.

## Positioning

**Careful by default.** mxlt-utils checks what was really closed or clicked before it acts, and does nothing when it isn't sure. A missed quit is acceptable. A wrong one is not. This settles design disagreements.

## Operating Context

- It lives in the menu bar. The native menu switches features, pauses everything and sets exceptions for the app in front, without leaving that app.
- Settings has four panes: General, Quit on Close, Middle scrolling and Activity.
- Quit on Close and Middle scrolling need Accessibility access. Auto-eject needs permission to control Finder. macOS grants both outside the app, and either can be revoked at any time.
- Some people run other mouse utilities alongside it, which can change how scrolling behaves.
- It is downloaded from GitHub Releases as a DMG. The app never checks for updates. Settings links to the releases page.

## Capabilities and Constraints

- Every feature is independent and off on first launch. Turning one off releases what it was using and keeps its settings.
- A permission is requested only when someone turns on something that needs it.
- Finder, system apps and mxlt-utils itself can never be quit by it. Default exceptions can be edited.
- Force quit is opt-in, needs Shift plus the red button, and can discard unsaved work. The interface must say so.
- Ordinary wheel and trackpad scrolling is never touched.
- Activity stays on the Mac, holds up to 80 events and is cleared when the app quits. It never shows document names, window titles, disk names or keystrokes.
- Swift, SwiftUI and AppKit, macOS 14 or later, public APIs only, no runtime dependencies. Releases are built for Apple silicon.
- No accounts, telemetry or network requests.
- **Direction:** grow slowly. A feature is added only when it fixes a real everyday need. Settings and the menu should have room for a few more, not for dozens.

**Terms:** Quit on Close, Middle scrolling, Auto-eject installers, exceptions, dead zone, Activity, "Pause all features" and "Resume features".

## Brand Commitments

- The name is always lowercase: **mxlt-utils**. The README tagline is "Small tools. Your way."
- App copy is clear and brief. The README is short and has some personality. Release notes are restrained.
- The app icon combines a pointer and a close button, and the menu bar uses the same shape. The user asked for simple, nearly flat artwork, not glass or 3D.

## Evidence on Hand

- Settings screenshots: `docs/images/settings.png` (dark) and `docs/images/settings-light.png`.
- App icon: `Resources/AppIcon.png`, with its source in `Resources/AppIcon-source.png`.
- What was tested for each version: `docs/TEST-RESULTS.md`. Known limits: `docs/TESTING.md`.
- Release history: `CHANGELOG.md` and `docs/releases/`.
- There are no testimonials, press quotes, user counts or user research. Don't invent any.

## Product Principles

1. **When unsure, do nothing.** Then make the reason easy to find.
2. **Off until chosen.** Nothing runs, and nothing asks for access, before someone turns it on.
3. **Stay out of the way.** The work happens in other apps. mxlt-utils asks for attention only when it needs some.
4. **Each feature stands alone.** When one stops or loses access, the healthy ones keep running.
5. **Earn every addition.** A new feature has to fix an everyday annoyance as carefully as the existing ones do.

## Accessibility & Inclusion

- The interface already has VoiceOver labels, keyboard shortcuts for every pane (⌘1 to ⌘4), light and dark appearances, and responds to Reduce Motion, Reduce Transparency and Increase Contrast in places. Keep these working.
- A full VoiceOver pass has not been done.
- **Undecided:** no formal accessibility standard has been chosen.
