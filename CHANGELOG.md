# Changelog

## 0.5.4

- New illustrations in Settings for Quit on Close, Middle scrolling and Auto-eject installers. They are flat line drawings over one copper shape, in light and dark.

## 0.5.3

- Middle scrolling no longer sits between you and your pointer, keys and other clicks while you aren't using it. It reads them only while you hold the wheel, so it uses far less energy as you move the mouse.
- Quit on Close and middle scrolling recover by themselves each time macOS briefly suspends monitoring, not just the first time. Repeated interruptions still stop monitoring and ask you to retry.
- **⌘W** now quits an app you have just opened. Before, it only closed the window until you had clicked in it or switched apps. It also no longer misses now and then after you hide an app and bring it back, or when a window closes very quickly.
- Auto-eject installers checks Finder less often while no installer window is open, and keeps working if a system disk tool stops responding.

## 0.5.2

- Enable **Auto-eject installers** in General or the menu bar to eject a read-only installer DMG after closing its last Finder window or tab. Busy disks stay mounted.

## 0.5.1

- The app icon now has a flat ivory pointer and close symbol on a softer orange gradient.

## 0.5.0

- A new app icon combines the mouse pointer and close button. Look for the same shape in the menu bar.
- Use the Settings toolbar to switch between General, Quit on Close, Middle scrolling and Activity. Open either feature from General without turning it on.
- Try scrolling with a left-button drag or play an example before granting Accessibility access.
- The status bar keeps Pause and Resume in reach and links to the settings that need attention. Lists needing review appear first, with icons for installed apps.
- The middle scrolling indicator now marks the starting point with four directional arrows.

## 0.4.0

- Quit on Close checks which windows remain, even when the window count stays the same. It discards outdated clicks and ⌘W requests.
- Short middle clicks stay with the original window. Moving, covering or closing that window cancels a pending click.
- Diagonal scrolling stops cleanly on one axis while continuing along the other.
- General and the menu identify which feature needs access or a retry. Healthy features stay active during recovery.
- A damaged exception list pauses only its own feature for review. Valid entries are kept and force quit still requires explicit opt-in.
- Settings remembers its display, keeps its minimum size and supports ⌘1 through ⌘4 to switch panes.

## 0.3.10

- Quit on Close discards window checks that finish after their Accessibility deadline.
- During middle scrolling, Escape cancels the gesture. Subsequent Escape presses reach the foreground app while the wheel is still held, including after pausing or disabling scrolling.
- Check or uncheck an editable app exception directly from the menu bar.
- Settings reopens at its saved size and position when the title bar is reachable.
- Global pause suspends regular Accessibility polling. Resuming features checks their current access.

## 0.3.9

- Turning middle scrolling off clears its failure warning. Turning it back on checks access and retries once.
- Middle scrolling checks system overlays at the original press point. An overlay on another display or behind the target no longer triggers an Accessibility hit test.
- Scroll speed, dead zone, direction, and smoothing take effect on the next middle press. The input monitor stays active while you adjust them.
- The menu bar can add the foreground app to either feature's exception list. Manage saved exceptions in Settings.

## 0.3.8

- Add stronger middle-scroll acceleration far from the anchor, with six times the previous maximum speed while preserving fine control nearby and immediate stops.

- Fix middle scrolling and short middle clicks canceling when OBS Display Capture exposes the macOS cursor as a window. Real windows covering the target still cancel the gesture.

## 0.3.7

- Declare the app's macOS platform explicitly so macOS identifies the Apple-silicon bundle correctly instead of classifying it as an iOS app.

## 0.3.6

- Rename the CallQuits feature to **Quit on Close** throughout settings and the menu, keeping existing preferences and exceptions.
- Request a graceful quit after Cancel dismisses an app’s only verified standalone dialog, including supported startup file choosers. Remaining document windows, save sheets, replacement windows, and uncertain state still keep the app open.
- Fix TextEdit’s startup chooser, which exposes a standard window and CancelButton identifier instead of the usual dialog/Cancel attributes. Verify its exact native ancestry and sole-window state before requesting quit.
- Support Cancel in matching macOS Open panels across eligible apps, including TextEdit, Preview, and QuickTime Player. Verify Apple's panel service and the host's actual chooser; retry brief Accessibility failures only after that proof. Save panels and remaining windows stay protected.
- Recognize middle-click closing of supported native tabs, including short clicks delivered by Middle scrolling. Only closing the final window can quit; scrolling, canceled gestures, and synthetic events never create close intent.

## 0.3.5

- Handle deletion of an enabled Accessibility entry separately from switching it off: verify filtering capability, prevent unsafe timeout recovery, and show input-access recovery guidance even when macOS still reports the app as trusted.
- Harden Accessibility revocation cleanup: detach the scrolling input filter from a background watchdog, cancel queued work, preserve feature choices, and explicitly allow hardware input during generated events.
- Make middle scrolling accelerate progressively with distance from the anchor, with finer control nearby and more speed available farther away. Retain the speed slider and immediate stops.
- Fix middle clicks being discarded in bookmark-folder menus and other elevated app windows while Middle scrolling is enabled. Keep replay pinned to the original window, bounds and level.

## 0.3.0

- Introduce the Fold app icon with a mint geometric mark on charcoal.
- Extend middle scroll speed to 10× with a continuous slider free of crowded tick marks. Smooth scrolling uses its default response.
- Align smooth middle scrolling with the anchor display's refresh rate, including high-refresh displays.
- Keep scroll speed steadier when target validation skips a frame, with bounded travel after delays and immediate stops.

## 0.2.0

- Add optional smooth middle scrolling, enabled by default, with eased speed changes and a 60 Hz output timer. Dead-zone return, release, and cancellation still stop immediately.
- Preserve the smoothing preference across feature toggles and relaunches; keep ordinary wheel and trackpad input unchanged.
- Refresh the README and repository presentation to reflect an expanding collection of independent Mac utilities.

## 0.1.0

- New native menu bar app with independent feature switches, global pause, compact settings, Accessibility recovery, optional launch at login, and session-only diagnostics.
- CallQuits integration preserves verified red-button, native tab-close, and Command-W behavior, graceful quit safeguards, editable exceptions, and explicit Shift-click force quit.
- Middle-button hold scrolling adds continuous vertical/horizontal/diagonal movement, sensitivity/dead-zone/direction settings, target pinning, short-click preservation, Escape cancellation, and app exceptions.
- Original icon and MIT-licensed, dependency-free Swift package foundation with behavior tests and unsigned CI builds.
