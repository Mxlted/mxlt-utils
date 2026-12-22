# Disposable native fixture

The fixture is adapted from CallQuits under MIT. It uses only in-memory documents and deliberately remains running when its last window closes. Its bundle identifier is `com.mxlted.mxlt-utils.fixture`; it never impersonates Discord or a user application.

Use an isolated test account with a single matching candidate, its access grants and disposable preferences. Keep production utilities out of this session. These runners post global input and the lifecycle cases operate Settings. Never run a force-quit check against a live app.

Build into a new directory from the project root. The dispatch check sends local NSEvents directly to an unshown fixture window without posting input. Leave the last command running for one manual case.

```sh
mkdir -p build
export FIXTURE_BUNDLE_PATH="$(mktemp -d "$PWD/build/native-fixture.XXXXXX")/mxlt-utils Fixture.app"
./scripts/build-fixture.sh
"$FIXTURE_BUNDLE_PATH/Contents/MacOS/MxltUtilsFixture" --check-tab-dispatch
"$FIXTURE_BUNDLE_PATH/Contents/MacOS/MxltUtilsFixture" \
  --state-path "$PWD/build/fixture-state.json"
```

Run the single case in another terminal.

```sh
swift scripts/run-native-checks.swift \
  --state-path build/fixture-state.json --case scroll \
  > build/native-scroll-result.json
```

Enable the relevant feature in the running mxlt-utils app first, use the default scrolling direction, grant its Accessibility permission, and ensure another quit monitor is stopped. The runner also requires Accessibility and permission to post events through its invoking terminal/app. It checks the fixture identity, native window owner, foreground app, and the exact window ID at a click point and the parent of a sheet before injecting input. It refuses to click another application. Avoid interacting with the mouse or keyboard during a case. With Display Capture active, the runner skips only a verified WindowServer cursor at the system cursor level after a positive AX hit on the fixture; other overlays still block input.

The state file atomically records at most 80 lifecycle messages, window IDs, fixed fixture-control coordinates, and aggregate middle-button and scroll counters, including counts tagged as mxlt-utils replay/output. Application-level scroll counters distinguish delivery to the expected window from delivery inside its content. One last scroll coordinate sample and the fixture content frame help diagnose coordinate conversion; there is no input stream. The fixture never records document contents, window titles, or keystrokes. Results identify their evidence as synthetic CGEvents through the running app. They do not establish physical mouse behavior, browser link behavior, or general application compatibility.

| Case | Launch flags | What it checks |
| --- | --- | --- |
| `click` | none | With scrolling enabled, one short middle click produces exactly one mxlt-utils-tagged paired down/up replay and no scroll. |
| `passthrough-click` | none | With scrolling disabled or the fixture excluded, one native paired click arrives without replay. |
| `wheel` | none | Ordinary untagged wheel input reaches and moves the native view unchanged. |
| `scroll` | none | Scroll begins outside the dead zone, continues without pointer movement, stops on return and release, and produces no middle click. |
| `fast-scroll` | none | Far-distance scrolling delivers more than the former 8,000 pt/s limit, continues while stationary, then stops on dead-zone return/release without a click. Needs 650 points of down/right display travel. |
| `nested-scroll` | none | The inner scroll view receives the gesture without redirecting it to the outer grid. |
| `escape` | none | The first Escape stops scrolling. A second press reaches the fixture while the middle button is held, and release produces no click. |
| `pin-target` | `--windows=2` | Crossing into the other fixture window never redirects scroll to it. |
| `pause-held` | none | The public Pause control stops an active held gesture; resuming cannot revive it, and a fresh click works. |
| `disable-held` | none | Disabling middle scrolling stops an active gesture without leaking a button half or replaying a canceled click. |
| `toggle-cycles` | none | Three disable/enable cycles alternate native passthrough and tagged replay while Quit on Close retains its setting. |
| `quit` | none | Final red-button close causes a graceful quit, witnessed by the fixture. |
| `cancel-close` | `--dirty` | Canceling the native save sheet keeps the window alive beyond the close-attempt deadline. On macOS 27 another window of the fixture covers the sheet, so the runner refuses the click. |
| `cancel-close-escape` | `--dirty` | The same, with Escape instead of the mouse. |
| `replacement` | `--replace` | A replacement window prevents a quit request. |
| `remaining-window` | `--windows=2` | Closing one window preserves the other. Add `--minimize-first` for a minimized survivor. |
| `tab-remains` | `--tabs=2` | Clicking a native tab Close button leaves the remaining tab/window open. |
| `command-remains` | `--tabs=2` | Command-W leaves the remaining tab/window open. |
| `tab-last`, `command-last` | none | The last tab closes once via the requested control or ⌘W and the fixture requests one graceful quit. Run `command-last` on a fixture opened with `open -n` as well: its window then appears after it comes to the front. |
| `middle-tab-last`, `middle-tab-remains`, `middle-tab-window` | none, `--tabs=2`, `--windows=2` respectively | A real fixture tab action occurs once. Only closing the last window permits a quit. |
| `shift-bypass` | none | Shift + middle button reaches the tab untagged and leaves it open. |
| `fast-click` | none | A 5 ms hold delivers one tagged pair and a view action. |
| `stale-replay` | none | Backdated input must not cause a late replay. Record whether the host preserved event timestamps. |
| `covered-target`, `moved-target` | `--windows=2` for cover | Raise the other fixture window or move the original via AX during a short press. Neither window gets a button half. |
| `rapid-cancel` | none | Escape cancels a press and the next press gets one fresh paired replay. |

For acceptance use the paired runner **instead of** a manually running fixture. It launches separate disposable processes, records independent JSON results under `build/native-pair.*`, and stops only its own children. A negative result alone cannot prove monitoring was active. Enable last-window behavior and additional methods. Repeat quit cases with scrolling off (add `--scroll-disabled` to expect untagged middle-tab delivery), then both on. Repeat scrolling cases alone and with Quit on Close. The disabled flag describes the setup and never changes preferences.

~~~sh
set -e
for scenario in cancel-close replacement remaining-window minimized-window \
  tab-remains command-remains middle-tab-remains middle-tab-window shift-bypass \
  stale-replay covered-target moved-target rapid-cancel; do
  ./scripts/run-fixture-pair.py --fixture "$FIXTURE_BUNDLE_PATH" --case "$scenario"
done
~~~

Each negative close case waits at least 3.4 seconds, checks for a quit request, then runs its matching last-window control. The runner compares original window IDs and minimized states or requires a new replacement ID. Replay rejection cases use a successful tagged click as their control.

Relaunch a fresh fixture between cases, especially scrolling cases whose view offsets change. The `quit` case is expected to terminate only this disposable process. For manual checks, its controls also provide dirty documents, replacement windows, hide-on-close behavior, blocking sheets, and more windows/tabs. The hide case must remain protected because the fixture does not have Discord's identity. Move a fixture window to another Space or display for the corresponding manual checks. The grid is a real two-axis `NSScrollView`, so visible scrolling and delivered scroll events can be checked separately.

The runner releases its injected middle-button state even after a failed assertion. A failed case remains a failure. The `click` case requires the utility marker on both replayed events and one paired action in the actual content view, beyond window-level event receipt. Scrolling cases require tagged events plus actual native viewport movement; ordinary successful fixture input alone does not prove utility interception.

## Lifecycle checks

For `pause-held`, `disable-held`, and `toggle-cycles`, open mxlt-utils Settings on **General** first. Launch the fixture with `--left-for-settings` to place it near the display's left edge, then ensure Settings does not cover its center. Start with middle scrolling enabled and global pause off. The runner prefers stable identifiers and checks exact roles and labels, rejecting ambiguous controls. It changes no defaults directly and uses no product test hooks. It restores the initial scrolling and pause choices, reports restoration failures, and verifies the Quit on Close setting. Keep the mouse and keyboard idle until the result prints.

The held cases first require tagged scrolling to begin. They change the setting while the pointer remains away from the anchor, check that scroll delivery stops and that Escape reaches the fixture, then resume while the button is still held. A new movement must leave the gesture canceled. They finally release and check a new short click.

## Disposable browser fixture

`BrowserFixture.html` has an outer and nested two-axis scroll area and a link back to the local fixture. It makes no network requests, stores nothing, and does not prevent normal input. `window.fixtureEvidence()` returns aggregate DOM event counters, scroll offsets, and element rectangles in viewport coordinates. The page displays the same data. Reload the page between cases.

For Chrome, use a fresh profile under the ignored `build/` directory. Launch the browser executable directly so the flags do not get handed to an existing personal-profile instance:

```sh
mkdir -p build
CHROME_FIXTURE_PROFILE=$(mktemp -d "$PWD/build/chrome-fixture.XXXXXX")
CHROME_FIXTURE_URL=$(python3 -c 'import pathlib; print(pathlib.Path("scripts/fixtures/BrowserFixture.html").resolve().as_uri())')
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --user-data-dir="$CHROME_FIXTURE_PROFILE" \
  --remote-debugging-port=0 \
  --no-first-run --no-default-browser-check --disable-sync \
  --disable-background-networking --new-window "$CHROME_FIXTURE_URL"
```

This is a separate test profile; do not sign in or open personal sites in it. The random local debugging port is recorded in that profile's `DevToolsActivePort`. The optional read-only collector (Node.js 22 or newer) checks the exact fixture URL, reads `window.fixtureEvidence()`, and counts fixture tabs:

```sh
node scripts/read-browser-evidence.mjs --profile "$CHROME_FIXTURE_PROFILE" \
  > build/browser-before.json
```

Use another output name for the snapshot after a gesture. The collector accepts only `build/chrome-fixture.*` profiles and never dispatches input. Drive gestures through real native CGEvents or a physical mouse, so the mxlt-utils tap is exercised. `isTrusted` counts alone do not prove physical input or mxlt-utils interception. For cleanup, quit only the process verified to use this exact profile, then remove that disposable profile if it is no longer needed.

Use these checks with a baseline copy of the page's evidence:

- Short middle click on the link: exactly one additional tab with `openedLink: true`, one paired down/up, and one auxiliary click. Compare against scrolling disabled if needed.
- Hold and drag over the outer grid: wheel delivery and both offsets advance while the pointer stays still, then stop on dead-zone return and release. No middle-click events should leak from the consumed gesture.
- Start inside the nested area: only the nested offsets advance until the inner view reaches an edge.
- Escape, pause, or disable during a hold: scrolling stops, no delayed click opens a tab, and a fresh gesture works afterward.

DOM rectangles use CSS viewport coordinates, not macOS global event coordinates. Verify the native browser window and point before injecting events; do not guess global coordinates from a browser rectangle. Keep Chrome's own built-in behavior separate from utility behavior by comparing the disabled baseline and requiring continuous held movement plus cancellation. A passing native fixture test does not replace this browser check.

The isolated profile also follows Chrome's current debugging requirement: since Chrome 136, remote debugging flags require a nondefault user-data directory. See [Chrome's announcement](https://developer.chrome.com/blog/remote-debugging-port) and [Chromium's profile guide](https://www.chromium.org/developers/creating-and-using-profiles/).

### Native Chrome runner

Keep exactly one original page open and note its disposable Chrome PID. Inspect before posting. Reload between runs and repeat all four cases with scrolling disabled, adding the runner flag `--scroll-disabled`. The disabled hold must pass a middle down and up without wheel or viewport movement. The disabled link must still open once.

~~~sh
swift scripts/run-browser-checks.swift --pid "$CHROME_PID" --profile "$CHROME_FIXTURE_PROFILE" --case click --inspect
swift scripts/run-browser-checks.swift --pid "$CHROME_PID" --profile "$CHROME_FIXTURE_PROFILE" --case click
# Repeat with scroll, nested-scroll and escape, after reloading.
~~~

The runner checks the profile, local URL, page title, focused AX window, native ID, frames and point ownership. Both runners require the system cursor level, verified WindowServer executable and a positive fixture AX hit to ignore a Display Capture cursor. Unknown coverage or a blocking overlay is inconclusive. Clear the obstruction in the disposable session before repeating the case. Keep the failed evidence.
