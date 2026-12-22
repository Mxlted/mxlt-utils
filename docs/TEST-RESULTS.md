# Test results

What was actually run for each version, newest first. Results apply to the build that was tested and don't validate a newer one. [Testing](TESTING.md) has the current procedures and known limits.

## 0.5.4 Settings artwork

December 2026, on an Apple M6 with macOS 27.3.1 and Xcode 27.2. Only the drawing of the three Settings illustrations changed, so nothing about input, quitting or ejecting was tested again. The 0.5.3 results below cover that code.

- All 313 unit tests passed in Debug and Release.
- All four panes were captured from real windows in light and dark, using a copy of the app with settings kept in memory and nothing monitoring. Both README screenshots come from that run.
- The colors used with Increase Contrast were forced on in a separate drawing of the artwork. macOS returns its ordinary appearances unless the setting is on for the whole Mac, so the high contrast passes in `SettingsWindowTests` don't show those colors either.
- A Developer ID signed build started and opened Settings.

## 0.5.3 ⌘W and idle input

December 2026, on an Apple M6 with macOS 27.3.1 and Xcode 27.2. Unit tests, read-only measurements and four runs of signed previews: 15 minutes hands off, nine in use, then two for the ⌘W fixes with real keys. The last preview had the same code as 0.5.3, and the scrolling code is the same in all four. Pausing during a scroll, access revoked while running and recovery from a real timeout have not been tried in the running app.

### Idle input cost

`scripts/measure-input-cost.swift` sampled the installed 0.5.2 app for 55 seconds of ordinary use, with all three features on and no gesture in progress.

| | App CPU | |
| --- | --- | --- |
| Hands off, 27 s | 1.3 ms a second | 5.1 wakeups a second |
| Pointer moving, 24 s | 44.9 ms a second | 488 moves a second, 89 µs each |

An earlier run gave 107 µs a move. Quit on Close doesn't subscribe to pointer moves, so all of this came from the scrolling filter, which ignored every one of them. 0.5.3 stops subscribing to them while idle, and its CPU use no longer rises with movement. The numbers are under **Signed preview, in use**.

### Signed preview, hands off

A Developer ID signed preview replaced the installed 0.5.2 for 15 minutes on December 22 and kept its Accessibility and Finder access. The Mac wasn't in use, so this shows idle behavior only. The system's tap list and CPU counters were read from outside the app. Each figure is an average over 6 to 12 seconds, except wakeups for 0.5.2, which cover 40.

| Each second | 0.5.2 | Preview |
| --- | --- | --- |
| App CPU, nothing mounted | 0.8 ms | 0.3 ms |
| App wakeups, nothing mounted | 7.1 | 1.8 |
| App CPU, installer mounted, no window | 3.9 ms | 0.8 ms |
| Finder CPU at the same time | 13.2 ms | 4.1 ms |

- Finder used 2 to 4 ms with nothing mounted, so most of the cost of the checks is gone until a window shows an installer. A window opened 14 seconds after mounting was noticed and brought back two checks a second: 3.1 ms for the app and 14.2 ms for Finder.
- The tap for keys, clicks and pointer moves stayed off the whole time.
- When the display went to sleep, the preview removed every tap and used no measurable CPU for ten minutes.

### Signed preview, in use

The same preview replaced 0.5.2 again later that day, with someone at the Mac, all three features on and Vorssaint running. The installed copy came back afterwards with identical settings.

**Physical mouse, movement only.** The pointer moved 32,564 times in the first 190 seconds, and the tap for moves stayed off. In the 122 seconds with no other input, 19,038 moves cost -0.2 µs each, with a standard error of 1.0. That is no measurable cost, against 89 µs for 0.5.2.

**Synthetic native events.** `scripts/run-native-checks.swift` ran from a terminal with Accessibility access, on a fresh fixture for each case.

| Cases | Result |
| --- | --- |
| `click`, `fast-click`, `rapid-cancel` | Pass, with one tagged pair each |
| `scroll`, `fast-scroll`, `nested-scroll`, `pin-target`, `escape` | Pass |
| `covered-target`, `shift-bypass` | Pass, with nothing replayed |
| `quit`, `tab-last`, `middle-tab-last` | Pass, with one graceful quit each |
| `middle-tab-remains`, `remaining-window` with a minimized window, `cancel-close-escape` | Pass, and the fixture kept running |
| `command-last`, `wheel`, `cancel-close` | Fail, and fail the same way on 0.5.2 |

The second tap was on for 8 of the 549 seconds, only during presses, and for 1.6 seconds at the longest.

**Computer use.** Closing the installer's Finder window by its red button ejected the disk 1.4 seconds later. A wheel click was not replayed, because the tool's own full-screen overlay covered the window. That is the intended refusal.

The three failures:

- **`command-last`: ⌘W doesn't quit an app that was only just opened.** Opened the normal way, the fixture stayed running in all 7 tries on the preview and all 4 on 0.5.2. Bringing Finder and then the fixture to the front first made ⌘W work in 3 of 3 tries on 0.5.2, while only waiting as long did not. Started as a plain process, as the fixture guide does, it quit in 2 of 3 tries on each version. That is why earlier checks passed. Fixed since, as described next.
- **`wheel`.** One posted wheel event arrived as 28, with the vertical direction reversed and none tagged by mxlt-utils, which doesn't subscribe to the wheel. Vorssaint does, so it is the likely cause. The case needs a run without it.
- **`cancel-close`.** Another window of the fixture covers the sheet's Cancel button on this macOS, so the runner refuses to click. Earlier versions had the same result.

### ⌘W in an app that was just opened

⌘W needs a window that was seen before the key. A read-only probe of ten launches showed three ways to miss it:

- **Too early.** All ten came to the front before macOS reported them as launched: nine by 55 to 130 ms, and one with a slow start by 1.1 seconds. Until then they can't be quit, so the monitor didn't look, and nothing made it look again. An app hidden with ⌘H has the same problem: it comes back while still marked as hidden.
- **No window yet.** Some open it later, or show a dialog or a sheet first.
- **No answer.** A busy app doesn't respond to Accessibility at all.

A scratch test then ran the real coordinator, monitor, worker and observers against small test apps, with the old code and the new. It created no event tap and posted no input. It handed ⌘W to the monitor directly and closed the window through Accessibility, 0.3 to 1.3 seconds after the window appeared.

| Case | Old | New | New: ready for ⌘W |
| --- | --- | --- | --- |
| Fixture, plain AppKit app, SwiftUI app | Kept running | Quit | 8 to 24 ms after the window |
| Window 1.5 s late, launch 1 s slower | Kept running | Quit | 23 and 10 ms |
| Dialog first | Kept running | Quit | 32 ms |
| Sheet on the first window | Kept running | Quit | 127 ms after it closed |
| Busy for 2 s after launching, twice | Kept running | Quit | 76 and 80 ms |
| Hidden, then back | Kept running | Quit | 20 ms |
| Minimized, then back | Kept running | Quit | At once |
| Window closed without ⌘W, then a new one | Kept running | Quit | 7 ms |
| mxlt-utils started during the launch | Kept running | Quit | 10 ms |
| ⌘W before the first window, then again after it | Kept running twice | Kept running, then quit | 10 ms |
| Another app in front during the launch, then back | Quit | Quit, and the other app stayed | 48 ms |
| Killed while launching | No crash, no request | No crash, no request | |

Each result is one run, on December 22, with the code of that day's first fix. Real keys then showed that it wasn't enough.

### ⌘W with real keys

The fix then ran in a signed copy, with real key events sent from a terminal to the fixture and to the same small test apps. Some presses were still missed, with nothing in Activity, even three seconds after a window had opened.

After ⌘W the worker read the window list and then the focused window, while the app was closing that window. A separate probe made the same two reads after a real key. Starting 1 ms after the key, the window closed between them in 3 of 10 tries: still listed, no longer focused, so the attempt was dropped. Starting at once it was 1 of 30, and from 2 ms on 0 of 38, because the window was already gone. macOS reported the window as destroyed in all 54 tries that checked, 13 to 64 ms after the key. The worker now reads focus first.

| Real ⌘W on the last window | 0.5.2 | First fix | Both fixes |
| --- | --- | --- | --- |
| Fixture, opened normally | 0 of 4 | 9 of 11 | 8 of 8 |
| Plain AppKit app, 0.3 s after its window | 0 of 1 | 7 of 11 | 16 of 16 |
| The same, 3 s after its window | | 6 of 8 | |
| Hidden, then back | 7 of 18 | 4 of 7 | 10 of 10 |
| Another app in front, then back | 4 of 8 | | 6 of 6 |
| SwiftUI app | 0 of 1 | 1 of 1 | 3 of 3 |
| Late window, slow launch, dialog, sheet, busy, minimized | 0 of 6 | 6 of 6 | 6 of 6 |

Apps that should stay open did so in every try on all three: ⌘W before the first window, with another window left, and with the close refused. On both signed copies the fixture also passed `command-remains`, `tab-last`, `quit`, `remaining-window`, `cancel-close-escape`, `click` and `scroll`, and ⌘W after a direct start and after a switch.

**Still missed:** an app that freezes while it closes its window. Up to 0.1 seconds it quit in 9 of 9 tries, at 0.15 in 2 of 3, at 0.2 in 1 of 3 and at 0.5 in 0 of 1. The app stays open.

### Tests that stopped macOS from saving settings

Every test that needed settings used to create a real suite and remove it. macOS keeps a folder open for each removed suite until it next saves: 10 more right after 10 removals, and none of them eleven seconds later. On December 22 a batch of runs removed 503 within a minute. The user's settings service reached its limit with 508 folders open. It stopped loading and saving settings for every app and didn't recover by itself, so a freshly opened mxlt-utils started with everything off. With the user's agreement the service was restarted. All 15 of the app's settings were back, and none of the 491 other settings files that could be compared had lost a key.

The tests now keep settings in memory. A full check leaves no new files and no open folders, and the `guards` check refuses a real suite.

### Tests

- 313 unit tests pass in Debug and Release, now in Swift 6 language mode. The one for a window that closes between two reads fails on the old order.
- The same tests also passed in both builds on GitHub, on macOS 15 with Xcode 16.4 (Swift 6.1.2).
- 36 deliberate faults in the new code, 24 of them in the ⌘W fix, each failed at least one test when tried alone in a scratch copy.
- The first version of the ⌘W fix crashed the test process. Combine lets go of an observed app before it removes the observer, and macOS crashes when a running application is released in that state. `ForegroundReadiness` now owns both, and a test checks the order.
- A separate ad hoc copy with its own bundle ID started, showed Settings and ran for a few seconds without a crash, first with every feature off, then with all on but no access. It filtered no input and ejected nothing.
- The first Swift 6 run stopped with signal 5: a closure written on the main actor ran on the Accessibility queue. Closures that cross queues are now marked `@Sendable`, and every other callback was checked to run on the main thread.

### Measured and left alone

- Checking the target window before each scroll frame takes about 0.1 ms, off the main thread. Reading one exact window takes 55 µs, but can't show what covers it.
- Reading Accessibility trust takes 0.2 µs, rebuilding the eligible app list 1.7 µs, and listing disk images 84 ms.
- Quit on Close also receives left drags. There were 26 pointer moves for each one, so a second tap wasn't worth the added risk.

## 0.5.2 Auto-eject installers

All 285 tests passed in Debug and Release on Apple silicon running macOS 27.3.

On Apple silicon running macOS 27.3, an isolated Swift harness restricted the production monitor to a disposable mount. Finder scripting and Accessibility actions exercised APFS windows, a minimized subfolder, reopening, navigation and two tabs. A regression test and a live check covered closing the only window in Finder. An open file blocked eject on an HFS+ package image. Closing a newly opened window after releasing the file succeeded. Both image types disappeared from the attachment list. The harness used existing host access. First-time consent in the distributed app, actual installation, physical mouse input and the macOS 14 runtime remain unverified.

## 0.5.1 app icon

Regenerating the flat artwork in a clean directory reproduced the committed PNG and ICNS byte for byte. All ten standard and Retina representations decoded with transparency at the expected sizes. The ad hoc app bundled the same ICNS.

On Apple silicon running macOS 27.3, nine synthetic checks passed with both features enabled and force quit off. Disposable AppKit windows exercised middle clicks, scrolling, Escape, last-window quit, a minimized window, save-sheet cancellation by Escape and closing the last tab by button, middle click or ⌘W. These checks did not involve a physical mouse.

## 0.5.0 Settings and app icon

All 270 tests passed in Debug and Release on Apple silicon running macOS 27.3. The Settings window tests cover the four panes, both appearances and constrained window sizes. With disposable preferences, Accessibility actions exercised navigation, the scrolling example, Pause and Resume, the feature switches, exception recovery and clearing Activity. The force-quit confirmation was canceled.

Regenerating the ten icon sizes in a clean directory produced identical PNG and ICNS files. Check the small menu bar symbol separately. It uses a template drawing so it can follow the system appearance.

With both features enabled and force quit off, synthetic input to disposable AppKit windows verified short middle clicks, held scrolling, Escape, last-window quit and protection for a minimized window. The fixture stayed open after Escape canceled a save sheet. This checks keyboard cancellation only. Tab close buttons, middle clicks and ⌘W were tested with one and two tabs.

Physical mouse behavior, mixed display scaling, Chrome, a full VoiceOver pass and the macOS 14 runtime remain unverified for this version.

## 0.4.0 reliability checks

All 268 tests passed in Debug and Release on Apple silicon running macOS 27.2.1. Eight additional checks sent synthetic input through a running Developer ID signed candidate with both features enabled. Each used a fresh AppKit fixture. The app stayed open when another tab remained and quit after the last tab closed by close button, middle click or ⌘W. The last-tab ⌘W check passed three times with newly activated apps.

## 0.3.10 input handling, menu exceptions, and Settings

All 230 XCTest cases passed on the source used for this release. Controlled Accessibility responses exercised the 450 ms deadline before, at, and after the cutoff. Coordinator tests checked permission reads during pause, a fresh check before resuming either monitor, and an inactive session overlapping a global pause.

Eight synthetic native input checks passed on a signed preview. The disposable app received a second Escape after cancellation while the middle button was held. Escape also reached it after pausing or disabling scrolling. Other checks covered click replay, scrolling, last-window quit, a remaining minimized window, and a canceled save prompt. In two separate native UI checks, a disposable Release copy added and removed both menu exceptions and restored the exact Settings window position and size after relaunch. Physical mouse and mixed-display coverage remain open.

## 0.3.9 scrolling and menu changes

Coordinator tests cover failed starts, off/on recovery, permission and pause transitions, and motion settings changing between presses. Window-list fixtures cover overlays on another display, behind the target, and stacked over the anchor. A running-app check used Accessibility to select both exception actions for a disposable foreground app. Reopening the menu showed both entries disabled, and each preference list contained the fixture's bundle identifier once. Physical mouse and dual-display checks remain open.

All 223 XCTest cases passed. The Developer ID signed 0.3.9 candidate also passed ten checks using synthetic mouse input and a disposable AppKit fixture. These covered short-click replay, scrolling at normal and high speeds, Escape cancellation, pinning to the original window, pause and disable while held, and three disable/enable cycles. Quit on Close gracefully quit the fixture after its last window closed and kept it running with a minimized window remaining.

## 0.3.8 Faster distance scrolling

The October 25, 2026 distance update passes 214 XCTest cases, including continuity at the acceleration threshold, unchanged close-range speeds, bounded extreme inputs, symmetry, fast diagonal travel at 30–240 Hz, reversal, and clearing full-speed motion on dead-zone return, release, cancellation and reset. The signed Release preview also passes synthetic native `fast-scroll`, `scroll`, `click` and `escape` checks with OBS Display Capture active. `fast-scroll` measures delivered content-view deltas while stationary and requires a rate above the previous 8,000 pt/s ceiling, then verifies dead-zone/release stops and no leaked click. These checks establish event delivery and stopping behavior, not physical-mouse feel or equivalence to a particular Windows app.

## 0.3.8 Display Capture compatibility

On October 25, 2026, the unchanged app passed synthetic scrolling with OBS open before the Display Capture reproduction, then failed with the source present. A diagnostic build captured the cause: WindowServer's cursor-level window covered the anchor despite a successful AX hit on the original fixture. The fixed Developer ID Release preview passes six synthetic native cases with OBS 32.2.2 Display Capture active: `scroll`, `click`, `escape`, `nested-scroll`, `pin-target`, and `wheel`. These verify view-level continuous/diagonal motion, stationary continuation, dead-zone/release stops, paired short-click replay, Escape cancellation, nested routing and no redirection across windows. The ordinary-wheel case passed with the separately running Vorssaint temporarily stopped; its active wheel smoothing had inverted the fixture's vertical input and confounded the original check. Vorssaint was restored with preferences unchanged.

All 212 XCTest cases pass. Cursor regression cases require a verified owner, exact system cursor level and fresh target AX hit, and retain cancellation for covered, vanished or moved windows. A process running at the cursor level cannot establish WindowServer identity from its level alone. The fixture runner uses the same narrow system-cursor exception before posting input, retaining its original fixture identity and AX checks. Physical-mouse feel, other capture programs and older macOS runtime behavior remain unverified. These checks preceded the 0.3.8 release; final packaging and installation follow the release workflow.

## 0.3.7 Apps launcher metadata

The installed 0.3.6 bundle was missing from Apple's Apps view despite valid signatures, Spotlight indexing, and correct Launch Services resolution. System Information reported `arch_kind=arch_ios`. Adding `CFBundleSupportedPlatforms=[MacOSX]` changed the signed candidate to `arch_arm`; the corrected, notarized installed preview retained that classification, and the user confirmed it appeared in Apps. The menu-bar-only setting remains enabled; visible comparison apps also used it. Registration/index refresh and restarting the launcher interface alone had not resolved the issue.

This is a bundle metadata fix with no runtime input-policy changes. Release validation checks the platform declaration in the packaged app as well as the existing signature, ticket, version and architecture checks.

## 0.3.6 Quit on Close changes

The full suite passes 210 XCTest cases: 64 quit-policy, 37 scroll/session-policy, and 109 native-adapter/settings cases. New injected Accessibility fixtures cover direct and Chromium sibling tab-body hits, native ancestry and actual close-control proof, wrong recipients, web tabs, disabled controls, remaining windows, save sheets, and a remote dialog's official Cancel button. Dialog confirmation waits for disappearance and stable empty snapshots; staying dialogs, replacements, and unreadable state cannot quit. Red-button regression tests run with Cancel recognition enabled. Input tests construct events without posting them and check middle-button-only routing and rejection of replay tags. Both new triggers are tested against force quit and any-window policy. Existing preference keys and settings are retained.

The automated suite uses unit/adapter fixtures. A separate read-only check inspected the user-opened TextEdit startup chooser after the first preview failed: it exposes `AXStandardWindow`/`open-panel`, with `CancelButton` under a direct `AXSplitGroup`, and returns `noValue` for `AXWindow` on the button and `AXCancelButton` on the window. The original production capture rejected that live control; the patched production capture accepted it for the correct app, and read a reliable one-window/nonblocking snapshot. Window-creation notification registration also succeeded and was removed immediately. Added fixtures reproduce that observed shape and reject unverified hosted input, incorrect identifiers/ancestry/PIDs, conflicting optional attributes, documents, sheets, and additional windows. This proves live capture and observation capability, not click routing or process exit. That initial inspection did not launch or quit apps. Subsequent testing, explicitly authorized by the user, is recorded below. The old settings screenshot still depicts v0.3.5; the new Quit on Close name was inspected in the running preview.

Live follow-up found that native Cancel input targets Apple's `com.apple.appkit.xpc.openAndSavePanelService`, while the exact event-stamped WindowServer window belongs to TextEdit. Ordinary identity validation correctly rejects this mismatch. The initial exception required TextEdit's verified window owner plus the exact system service bundle/executable, pinned service PID and stamped window across down/up, and accepted only the positively verified Cancel control. The shared implementation described below retains these service and ownership checks across eligible host apps.

During dismissal, production reads returned up to two transient `AXError.cannotComplete` failures, including after an initial empty snapshot. Initially this recovery was restricted to TextEdit; the shared implementation now requires verified system-hosted Open-panel cancellation for its two fresh-read retries. Each discards elapsed confirmation time; subsequent reliable matching snapshots must cover a fresh full interval. Disappearance history, replacement/sheet observers, original deadline, and all eligibility checks remain active. Other errors, exhausted retries, reappearing windows and changed identities still cancel. The recovery helper owns both native hosted-panel proof gating and discarding elapsed confirmation, so callers cannot accidentally apply only one part. Tests cover these boundaries, rejection of unverified panels without changing their confirmation, and unchanged ordinary identity rejection.

With user authorization, a signed development preview was launched and its Accessibility registration renewed. Scoped native synthetic clicks at 150, 80, 30 and 20 ms press durations produced actual TextEdit process exit (`NSRunningApplication.isTerminated` and running-process enumeration), not merely chooser disappearance. A 10 ms stress click missed capture and safely left the app running; input arriving faster than live AX verification remains a limitation. A scoped synthetic chooser Cancel with a disposable document present left TextEdit running and the document intact. Computer-use Save-prompt cancellation preserved the unsaved test text; this is separately identified UI evidence, not a physical mouse test. Test documents were saved in ignored `build/` during cleanup. The signed preview is a local test artifact, not a notarized release. The user subsequently reported that the fix now appears to work. This is user-reported manual confirmation; instrumented physical-click coverage, minimized/other-Space survivors and browser middle-click integration remain separate live-test gaps.

Cross-app follow-up inspected Preview and QuickTime Player while neither had documents open. Both exposed the same `AXStandardWindow`/`open-panel` and direct `AXSplitGroup`/`CancelButton` ancestry, missing optional window/Cancel attributes, and host-owned AX elements as TextEdit. Baseline production capture rejected both; baseline scoped Cancel clicks dismissed the chooser but left both processes running. The shared implementation replaces the TextEdit name check with verified native system-service/host-window proof, carried through control capture and recovery. Tests now accept identified host apps without an allowlist, while rejecting false service identities, absent native proof, Save panels and unrelated service-hosted dialogs.

After restoring the new signed preview's existing Accessibility registration, scoped synthetic 150 ms Cancel clicks confirmed process exit for Preview, QuickTime Player and TextEdit. Preview stayed running with the repository's icon image open, and that document remained intact. A second attempt intended to test a minimized survivor returned a non-minimized document by the time of Cancel, so it is additional remaining-document evidence only, not minimized-window coverage. No user documents were changed. These results establish the three tested apps on this machine; other apps using the same verified system-panel structure are eligible, while custom choosers and different AX layouts are not claimed as supported. Existing save-sheet, minimized/other-Space, replacement-window and exception policy tests remain passing. Apple documents shared out-of-process Open panels since macOS 10.15; their specific Accessibility layout remains observed compatibility evidence.

Additional checks for the preview, using disposable documents and browser profiles:

- Launch TextEdit into its file chooser with no documents open, then click Cancel: the chooser should disappear and the app should quit. Repeat with another document open, including minimized/on another Space: the app must remain running. Cancel a save sheet on an unsaved disposable document: it must remain open.
- Middle-click a supported browser's last tab: quit only if the native window closes and no other windows remain. Repeat with another tab/window open, with Middle scrolling on and off, and with the browser excluded from scrolling. Apps that keep an empty window after closing their last tab stay running.
- Check that middle-click links/bookmarks still work, held scrolling never quits, and dragging away then returning, Escape, pause/disable, permission loss, or a new input cannot complete an older close attempt. Existing exceptions apply to every path.

Implementation references: Apple's [Cancel-button attribute](https://developer.apple.com/documentation/applicationservices/kaxcancelbuttonattribute), [dialog subrole](https://developer.apple.com/documentation/applicationservices/kaxdialogsubrole), [NSOpenPanel](https://developer.apple.com/documentation/appkit/nsopenpanel), and [Accessibility identifiers](https://developer.apple.com/documentation/appkit/nsaccessibilityelementprotocol/accessibilityidentifier%28%29) documentation, also queried through Context7. Remote hosting alone never supplies application identity; exact native ownership and the narrow verified system-service relationship are required. Unknown Accessibility layouts are unsupported until verified.

## 0.3.5 Accessibility revocation hardening

All 190 XCTest cases pass. Watchdog tests use injected permission checks and detach operations, including a stale positive trust flag with denied filtering capability, revocation without input, detachment while the main thread is deliberately unavailable, explicit shutdown, stale results after replacement, serialized posting/detachment, and refusing to revive a revoked watcher. Timeout recovery tests verify background probing, rejection after failed capability, and ignoring success after explicit shutdown during a pending query. No test creates a real permission-probe tap. Native event-source tests verify zero suppression interval and mouse/keyboard/system passthrough in both suppression states without posting events. Existing gesture cancellation, replay, settings and quit-policy tests remain passing. These tests do not prove that macOS detaches a real input tap correctly or that the reported mouse restriction is resolved.

The user reported that the input restriction after deleting an enabled Accessibility entry appears resolved in the development preview. This is user-reported manual confirmation, not an instrumented result or full scenario matrix. No app launches, Accessibility changes or input injection were performed by the agent for 0.3.5. Release preparation keeps the same recovery behavior, extracts timeout recovery from the input handler, and checks the final packaged app without launching it.

Remaining manual cases: delete the enabled row separately from switching its toggle off, while idle, scrolling and menu tracking; check cross-window clicks, keyboard input and normal typing overhead. Restore access and retry monitoring, then check a fresh gesture and retained choices. Retry while access is still absent must leave monitoring stopped. See the README for recovery steps on an older build.

## 0.3.5 progressive distance scrolling

The implementation-stage suite passed 179 XCTest cases. Tests cover increasing acceleration with distance, fine motion near the dead zone, continued acceleration beyond the former default speed ceiling, slowing when moving closer, monotonic and symmetric speed across slider/dead-zone settings, diagonal direction, extreme-coordinate bounds, and stationary-pointer travel with smoothing on and off. Existing stop, release, replay and cancellation checks remain passing. The separate Release bundle and strict signature verification pass. Manual app launches and mouse testing remain with the user; perceived feel and comparison with Windows have not been live-tested.

## 0.3.5 bookmark-folder click fix

The implementation-stage suite passed 176 XCTest cases. Metadata regression tests cover normal windows, popup/submenu levels and floating/modal panels, plus dismissed, replaced, moved, resized, reowned, transparent or covered menus. Changing the pinned window's level also invalidates it. The separate Release bundle build and strict signature verification pass. These checks exercise target policy and event construction without posting input. They do not establish browser menu delivery.

Manual app launches and mouse testing remain with the user. With Middle scrolling enabled, check short middle clicks on ordinary bookmarks, bookmarks in folders and nested folders, and page links. Each should open one new tab where the browser supports it. Also check held scrolling in page content and that dismissing or covering a captured popup cannot click through to the parent window. No running-app or physical-input result is claimed for this fix.

## 0.3.0 scrolling timing and icon

Automated checks cover accepted-frame timing across skipped validation ticks, capped gaps without a backlog, resets after stopping, invalid timestamps, uneven frame intervals, and motion integration through 240 Hz. Speed-control tests also cover the extended speed ceiling, bounded delayed output in both smoothing modes, persisted values, corrupt-setting repair, and ignoring the removed smooth-speed preference. The full suite passes 173 XCTest cases; the separate Release bundle build and signature verification pass. The Fold icon is generated from its committed source image in all standard and Retina sizes, with explicit pixel dimensions. Manual app launch and mouse testing were reserved to the user for this release. No new app launches, synthetic input runs, or physical mouse checks are claimed here. Display-link delivery, perceived smoothness, and mixed-display behavior remain for manual testing.

## 0.2.0 smoothing checks

Version 0.2.0 adds motion-policy tests for eased speed changes, diagonal travel across timer frequencies, low-speed fractional accumulation, axis stops and reversals, direct-speed mode, invalid/delayed samples, and clearing motion on dead-zone return, release, cancellation, or reset. Settings tests cover the default-on smoothing choice and its persistence when disabled and relaunched. The local suite passes 165 XCTest cases and the separate Release app build passes.

The signed 0.2.0 candidate additionally passed all 15 native fixture cases: click, wheel, scroll, nested-scroll, escape, pin-target, pause-held, disable-held, toggle-cycles, quit, cancel-close, replacement, remaining-window (minimized survivor), tab-remains, and command-remains. Both features were enabled and smoothing was on. A separate scroll case also passed with smoothing disabled, then smoothing was restored on. The Smooth scrolling control was inspected in dark appearance. These are synthetic native events and UI inspection, not physical mouse evidence. Browser checks below are historical 0.1.0 evidence and have not been rerun for 0.2.0. The 60 Hz timer is not a measured delivery guarantee.

## 0.1.0 compatibility evidence

The initial development environment is Apple silicon running macOS 27.0.1, with Xcode 27.1/Swift 6.4. The deployment target remains macOS 14. CI independently checks macOS 15/Xcode 16.4; CI architecture is not a published app architecture.

For 0.1.0, the complete automated suite passes **157 XCTest cases**: 64 retained quit-policy tests, 19 scroll/session-policy tests, and 74 native adapter/settings tests. The Developer ID Release configuration builds on the development machine. CI separately builds and tests with Xcode 16.4.

Running-app evidence uses native synthetic CGEvents through WindowServer, with both features enabled. The disposable AppKit fixture verifies:

- Short middle-click replay reaches the actual content view once, with paired tagged down/up and no orphan release.
- Vertical/diagonal scrolling, continued movement while the pointer is stationary, dead-zone stop, release stop, Escape cancellation, nested-view routing, and crossing into another window without redirecting output.
- Ordinary wheel input remains untagged and moves the native view.
- Pause/disable while held stops scrolling, consumes the eventual release, cannot revive the canceled gesture on resume, and permits a fresh click. Three disable/enable cycles alternate passthrough and replay without changing CallQuits' enabled setting.
- Graceful last-window red-button quit; native save cancellation beyond the attempt deadline; replacement windows; a minimized remaining window; native tab close and Command-W leaving a tab/window open.

Chrome **156.0.8078.47** was tested with a separate disposable profile and the local browser fixture. Native synthetic input opened exactly one new tab from a short middle click; continuous outer and nested scrolling, stationary-pointer position, dead-zone/release and Escape stops, no leaked clicks, and no unintended extra tabs passed. DOM counters and actual scroll offsets were read through CDP; CDP did not generate input. This is Chrome coverage, not a claim about every Chromium/Electron application.

The settings window was inspected at minimum size in dark appearance. Permission denial followed by a user-granted Accessibility recovery was exercised. Launch-at-login registration and unregistration both succeeded and were restored off. Light appearance uses native adaptive colors; a separate live light-appearance check remains useful.

Native receipt alone was insufficient during development: a same-position `CGEventSetLocation` call erased window-local coordinates. Tests now require content-view actions/viewport movement, and the adapter preserves the original native location. The fixture explicitly disables AppKit's predominant-axis lock so diagonal assertions measure both axes; other apps may apply their own axis locking.

Physical mouse input, actual permission revocation during a gesture, sleep/lock transitions, macOS 14/15 runtime, Intel runtime, multiple displays/mixed scaling, separate-account installation, live Discord, and broad Electron/application compatibility remain unverified. These are explicit preview limits, not inferred successes from compilation, policy tests, or notarization. Do not run another scroll remapper during isolated checks: its inversion/smoothing can alter the synthetic baseline.
