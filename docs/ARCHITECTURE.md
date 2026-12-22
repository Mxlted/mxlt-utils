# Architecture

Three production targets:

- `CallQuitsCore` holds the close policy retained from CallQuits: eligibility, event identity and confirmation.
- `MxltCore` holds every other decision that can be tested without macOS: the scroll gesture, installer close detection, session suspension and window placement.
- `MxltUtils` is the app: interface, preferences and the native code that watches input, reads Accessibility and talks to Finder.

`UtilityModel` sits in the middle. It compares what the user wants (switches, pause, exceptions) with what is possible (permission, an active session) and starts or stops each feature to match. The features don't know about each other. Where they must cooperate over a middle click, the coordinator passes a receipt between them.

```text
QuitModel ─┐                       ┌─ CloseMonitor ── CloseWorker ── AccessibilityClient
ScrollModel ┼─ UtilityModel ───────┼─ MiddleScrollService ── MiddleScrollTarget
AutoEjectModel ┘   │               └─ InstallerMonitor ── FinderWindows, InstallerDisk
                SystemModel (access, login item, Activity)
```

The package builds in Swift 6 language mode. UI and models live on the main actor. Accessibility reads, window checks, the permission watchdog and disk work each have their own serial queue.

## State and recovery

- **Suspension.** Pause is saved. System sleep, display sleep and an inactive session are tracked separately, so one ending doesn't cancel another. The last one to end reads permission again before anything starts.
- **Permission.** While an input feature is on and the session is active, a timer reads Accessibility trust: twice a second when access or a retry is needed, every two seconds when everything runs. Reading status never asks for a grant and never registers a login item.
- **Stopping.** Turning scrolling off may leave its taps briefly to consume a held button's release. Lost trust and quitting detach at once.
- **Retrying.** **Check again** refreshes access. **Retry monitoring** also restarts the features that failed, leaving healthy ones alone. After a tap timeout both input features recover once by themselves, and again only if the previous timeout was over a minute earlier.
- **Activity.** `SystemModel` keeps up to 80 entries in memory. Nothing is written to disk.

Each model owns its preference keys and exception list. Stored flags must be Boolean. A missing list gets the defaults, an intentionally empty list stays empty. A damaged list pauses only its own feature until the user reviews it: the loader keeps the valid rows, and accepting them backs up the original under the same key plus `.beforeRecovery`. Changing a policy cancels pending work without rebuilding a healthy monitor.

## Settings window

`AppDelegate` keeps one window. The toolbar and ⌘1 to ⌘4 pick the pane, and the status bar links to whichever one needs attention. `SettingsPlacement` restores the saved frame from the visible work area and the display's public number, falling back to the coordinates AppKit saved before. It runs again on reopening and after layout, because hosting SwiftUI resets the minimum size and AppKit's own restore moved the window on stacked displays. No screen names or serial numbers are stored.

**Try scrolling** feeds a left-button drag or a canned example into its own `ScrollGesture`. It needs no permission, starts no monitoring and posts no input.

## Quit on Close

`CloseMonitor` listens without filtering and owns one attempt at a time on the main actor. A new press discards the previous attempt. `CloseWorker` makes the Accessibility calls on a serial queue. A locked mailbox drops obsolete work at once and keeps only the latest shortcut lookup.

1. **Press.** Read the recipient and window stamped on the event, check that the app is eligible, and ask the worker what is under the pointer.
2. **Release.** The same recipient, window, control and position must match within the time limits.
3. **Observe.** `CloseWindowObservation` watches for new windows and sheets while the close settles.
4. **Confirm.** `CloseSession` compares window lists until the closed window is gone and the rest are stable. Every list needs unique identities, compared with `CFEqual`. Membership must stay stable even when quitting after any window.
5. **Quit.** Process identity, protection, visibility, access and freshness are checked once more, then the app is asked once.

A misread click or an expired attempt ends silently.

- **⌘W** arrives after the window may already be gone, so the monitor keeps an observed candidate for the foreground app. The app is closing that window while the worker checks it, so the worker reads the focused window before the window list. In the other order it could find a window that was still listed but no longer focused, and give up. If the window has vanished by the time the worker looks, its destruction notice is required. A later focus change can't supply a different target. The monitor follows `frontmostApplication` itself, because the activation notification can arrive while the previous app is still in front.
- **Finding that candidate** can take a while, because an app often comes to the front before it is usable. `ForegroundReadiness` reports it again once macOS says it has launched and is no longer hidden. If it has no window ⌘W could close, `CloseWindowObservation` waits for the next one without polling. If it doesn't answer, the monitor asks again up to six times, doubling the wait from a quarter of a second to eight. None of this lets anything quit: ⌘W only acts on a window seen before the key.
- **Tabs, ⌘W and Cancel** are always graceful and last-window only. Tabs need real native ancestry and an enabled close control.
- **Force quit** needs the opt-in, Shift, and a red button captured before the release.
- **Discord** hides on close. Only a verified red-button close of its sole visible window, with the hide observed in the same process, counts.

### Cancel in a standalone dialog

An app that opens straight to a file picker has one window and no document. Clicking Cancel there can quit it, under the same confirmation rules. The dialog must be the app's only window, without a document or sheet, and must actually disappear.

Ordinary dialogs qualify through the official `AXCancelButton` of a sole `AXDialog`. System Open panels need a second path. Input goes to Apple's Open and Save Panel service while WindowServer assigns the window to the host app, and the window reports itself as `AXStandardWindow` with the identifier `open-panel` and a `CancelButton` inside its `AXSplitGroup`. That path requires all of it: the exact system service bundle and executable, the host's ownership of the stamped window, the same service process at release, and the observed layout. Conflicting optional attributes reject it. Save panels and other hosted dialogs never qualify.

Only this verified path may retry, up to twice, when Accessibility reports `cannotComplete` during dismissal. Each retry throws away the elapsed confirmation time. The identifiers describe layouts that were inspected, not an Apple guarantee.

## The shared middle button

A middle press can mean a scroll, a click, or closing the last tab. [Middle scrolling](SCROLLING.md) decides, and Quit on Close hears about it:

- Any other-button press cancels a pending quit first, even if scrolling then ignores it.
- When additional close methods are on, the original down is forwarded and returns a receipt. The original up follows only after both halves of the replayed click were posted. Every failure settles the receipt without an up.
- An old receipt can't touch a newer press.
- When scrolling is off or the app is excluded, the listener sees the original events itself.

## Auto-eject installers

`AutoEjectModel` owns the switch. Only turning it on or choosing **Allow Finder access** can show the [Automation prompt](https://developer.apple.com/documentation/coreservices/3025784-aedeterminepermissiontoautomatet). It uses no input tap and no Accessibility.

`InstallerMonitor` is an actor on its own serial queue, because `hdiutil`, `diskutil` and Apple events all block. Both tools are stopped if they exceed their time limit.

1. **Find.** At startup and on volume or Finder changes, list the user's attached images. Keep read-only DMGs with a single volume in `/Volumes` and an app or package at the top level. Disk Arbitration confirms the device, and the I/O Registry ID tells two attachments with the same name apart.
2. **Watch.** Ask Finder for window IDs, disk URLs, and IDs again. The two ID lists must match. One failed read is retried, a second discards the evidence. Polling runs twice a second while a window shows an installer or a close is being confirmed. Otherwise it slows step by step to every 2.5 seconds, until a window or a new scan speeds it up. Without an installer there is no polling.
3. **Decide.** `InstallerEjection` needs an open window or tab whose ID disappears and stays gone for a second. Navigating away keeps the ID, so it doesn't count. A Finder restart clears the evidence.
4. **Eject.** Wait for apps running from the volume and for Installer. Recheck the mount, Finder, running apps and media, then run a normal `diskutil eject`. If macOS refuses, Activity says so and only another close tries again.

## Adding a feature

1. Add a small settings model and a native service with explicit start, stop and cancel that are safe to repeat.
2. Put decisions in `MxltCore` when they deserve tests of their own.
3. Give it a settings section and a menu switch, off by default.
4. Connect its lifecycle in `UtilityModel`, and reuse the permission and login helpers.
5. Test cleanup, lost permission and interaction with the existing features.

Apple references: [CGEvent](https://developer.apple.com/documentation/coregraphics/cgevent), [Accessibility](https://developer.apple.com/documentation/applicationservices/axuielement), [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice). SMAppService ties launch at login to the installed app without a helper or launch agent.
