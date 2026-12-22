# Testing

Procedures and known limits. What was run for each version is in [Test results](TEST-RESULTS.md).

## Routine checks

```sh
./scripts/check.sh
```

This needs a Mac with a window server and [Node.js](DEVELOPMENT.md) for one syntax check. It needs no signing credentials, launches no app and posts no input. The checks run in parallel and print one line each. Name one or more to run only those, for example `./scripts/check.sh debug docs`. Full logs stay in `.build/check/`.

| Check | What it covers |
| --- | --- |
| `debug`, `release` | All unit tests in both configurations. Swift 6 mode makes data races compile errors |
| `scripts` | Shell and Node syntax, fixture tool startup, type checks of the native runners and the input meter |
| `guards` | Build and packaging guards against disposable bundles with stub signing |
| `bundles` | Ad hoc app and fixture: signature, plist, minimum macOS, architecture, tab dispatch |
| `docs` | Links and headings in every Markdown page, whitespace in changes since `origin/main` |

A failure prints the relevant lines and the log path, and the command exits with an error.

## Focused runs

```sh
swift test --filter Installer                      # one feature
swift test --enable-code-coverage                  # coverage
MXLT_MEASURE_INPUT=1 swift test -c release --filter InputLifetimeTests
```

The last one reports callback and queue timings and briefly creates a small panel. To see what a running copy costs, use the read-only meter while you move the mouse, then again with your hands off it:

```sh
swift scripts/measure-input-cost.swift
```

It compares the app's CPU time with the system's input counters. It reads no event contents and needs no permission.

## What the unit tests cover

- **Policy:** surviving windows, close timing, axis stops and reversals, fractional travel, irregular frames, display placement, installer closes.
- **Accessibility:** controlled data with duplicates, reordering, replacements, stale focus, failed reads and hosted panels.
- **Input:** in-memory events, controllable clocks and queues, and recorders in place of posting and quitting. One case follows a middle click through both features to exactly one graceful quit. Force quit is only ever tested against a recorder.
- **Recovery:** damaged preferences, pause, sleep, overlapping sessions, held-button cleanup, shutdown, lost permission, tap timeouts.
- **Installers:** temporary folders with simulated disk and Finder operations. No test ejects a real volume.
- **Settings:** kept in memory by `MemoryDefaults`. A real `UserDefaults` suite leaves a file in the user's Library, and about 500 of them removed within seconds stop macOS from saving any app's settings. The `guards` check refuses one.
- **Windows:** unshown AppKit windows on every attached display, both appearances and every pane size.

They don't prove that macOS delivers events in the expected order, that a signed build works, or how a mouse feels.

## Live checks

Say which kind of evidence you have. A unit test, a synthetic native event, an Accessibility action and a physical mouse prove different things. A blocked, covered or skipped case is inconclusive, never a pass.

Use an isolated session with one copy of mxlt-utils, disposable preferences and disposable fixtures. Quit other mouse utilities: their smoothing or inversion changes the baseline. Never test on real windows. Record the build, macOS version, architecture, displays, enabled features and input source.

**Native and browser input.** Follow the [fixture guide](../scripts/fixtures/README.md). Run the scrolling and quit cases with each feature alone and with both on. After a change to the event taps, include at least:

- `click`, `fast-click` and `rapid-cancel`, for presses that end almost at once
- `scroll`, `escape` and `pause-held`, for the tap that is only on during a gesture
- `middle-tab-last`, for the handoff to Quit on Close
- typing and clicking normally while nothing is held

**Lost permission.** Turn the Accessibility switch off, and separately delete the row while it is on. Do both while idle and while scrolling. Ordinary clicks and typing must keep working. Restore access, choose **Retry monitoring** and try a new gesture.

**Auto-eject.** Use disposable single-volume, read-only DMGs with a top-level app or package. Turn on **Auto-eject installers**, allow Finder access and leave the other features off.

1. Open the volume and a subfolder in separate Finder windows. Minimize one and close the other. The image stays mounted.
2. Close the last window. The attachment disappears from `hdiutil info`.
3. Repeat with two tabs, navigating away, reopening during the delay, pausing, and holding a file open. A refused eject appears in Activity without a disk name.

**With a physical mouse.** Near and far motion, stopping one axis while the other continues, rapid clicks, and displays with different scales. Also check sleep and lock, Display Capture, an Open panel versus a Save panel, and Discord.

## Known limits

- Development happens on Apple silicon with a current macOS. CI builds and tests on macOS 15 with Xcode 16.4. The macOS 14 runtime and Intel have not been run.
- Chrome is the only browser tested with native input, and that was version 0.1.0. Other Chromium and Electron apps are not covered by that result.
- TextEdit, Preview and QuickTime Player are the apps whose startup file picker was tested. Others with the same system panel qualify. Custom choosers don't.
- A close button pressed for about 10 ms or less can be missed. The app then stays open.
- **⌘W** can miss an app that freezes for more than about 0.1 seconds while it closes its window. The app then stays open.
- **⌘W** doesn't quit an app that hasn't answered Accessibility for its first 16 seconds until you click in it or switch away and back.
- An installer window opened and closed again within a few seconds, long after the image was mounted, can be missed.
- Apps that keep an empty window after their last tab closes stay running.
- Physical mouse input, mixed display scaling, a full VoiceOver pass, live Discord and first-time Finder consent in a released build are not verified.
