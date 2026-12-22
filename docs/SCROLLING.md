# Middle scrolling

How middle scrolling behaves and why it is built this way. [Architecture](ARCHITECTURE.md) covers how it fits with the other features.

Hold the wheel, move past the dead zone and keep the pointer there to keep scrolling. Returning to the start pauses. Releasing the button or pressing Escape ends the gesture with no momentum. A press with Shift, Control, Option or Command already held stays native. Pressing a modifier, a key or another button during a gesture cancels it. Wheel and trackpad events are never subscribed to or modified.

## Speed

`ScrollGesture` in `MxltCore` is a value type that knows only the anchor, the captured settings, the phase and the motion state. Speed depends on `d`, the distance in points beyond the dead zone:

```text
speed = min(48000, (d × (4 + d / 25) + max(0, d − 200)² / 5) × sensitivity)
```

| Points beyond the dead zone at 1× | 10 | 100 | 200 | 400 | 600 |
| --- | --- | --- | --- | --- | --- |
| Points per second | 44 | 800 | 2,400 | 16,000 | 48,000 |

The extra term starts with zero value and slope, so there is no jump at 200 points. Acceleration depends on distance and not on touching a screen edge, which keeps the response the same wherever the gesture starts. The cap covers total speed, including diagonals. The curve is original tuning for long pages and does not claim to reproduce Windows.

The speed slider runs from 0.2× to 10× and the dead zone from 2 to 40 points, 8 by default. Speed, dead zone, direction and smoothing are captured at each press, so editing them takes effect on the next one without restarting the monitor.

## Motion and frames

Smooth scrolling, on by default, follows speed changes with a 55 ms exponential response and carries fractional points for slow travel. Exact integration makes the distance independent of the frame rate. An axis that stops or reverses drops its velocity and fraction at once, on the pointer sample, while the other axis continues. Returning to the dead zone, releasing or canceling clears everything. With smoothing off the requested speed applies immediately.

A [display link](https://developer.apple.com/documentation/appkit/nsscreen/displaylink(target:selector:)) on the anchor's display drives smooth output at that display's maximum refresh rate. Direct mode, or a display that can't be found, uses a 60 Hz timer. The timer also runs beside the display link to check the button and permission if frames stop arriving.

Every output frame needs a fresh check of the target window. At most one check is pending. Travel uses the time between accepted frames, limited to 1/30 s, so a skipped check loses no distance and a long stall causes no jump.

## Event taps

The feature uses two filtering taps at the annotated session location. Every event a filtering tap subscribes to waits for the app's main thread before it reaches anything else, so what they subscribe to matters more than what the callback does.

| Tap | Events | When it is on |
| --- | --- | --- |
| Button | Other-button down, up and drag | While middle scrolling is on |
| Held | Mouse move, key down, modifier change, left and right down | From a captured press until its scroll or pending click is finished |

Up to version 0.5.2, a single tap covered all eight types all the time. Idle handling ignored seven of them, yet each pointer move still cost a round trip through the app. See the [measurements](TEST-RESULTS.md#idle-input-cost). A stall or a revoked permission could also hold up ordinary clicks and typing. Now only other-button events are exposed while idle.

The button tap keeps the release and the drag, not just the press. A click or scroll therefore never depends on how quickly the held tap comes on. The held tap adds what only matters mid-gesture: Escape, other input that cancels, and pointer moves that WindowServer reports without a button. It comes on before the press is suppressed. If macOS refuses, the press passes through untouched and monitoring reports a failure. It goes off on a later main-queue turn, never inside its own callback.

macOS turns off a tap that answers too slowly. The app cancels the gesture, checks permission on the watchdog's queue and turns the tap back on. One stall can turn off both taps, so notices that arrive during that recovery are ignored. Another timeout within a minute stops the feature and asks for a retry. Notices caused by the app's own switching are recognized by checking whether a tap that should be on is actually off.

## Choosing the window

The annotated event names the process and window that would have received it. The callback passes the press through when that identity is missing, the process is not a regular app, the app is excluded, or it is mxlt-utils itself. Eligible processes are cached outside the callback and refreshed when apps launch, quit or activate and when exceptions change.

Before suppressing the press, the callback reads the owner, bounds and level of that one window. Missing proof passes the press through, and a later lookup never fills it in. Everything else happens after the callback. A serial worker walks the on-screen windows front to back at the anchor and requires the original window, with the same owner, bounds and level, to be the first visible one. Moving, resizing, closing or covering it cancels the gesture. A dismissed menu never falls through to the window behind it. Menus, popups and floating panels are valid targets, so level alone rejects nothing.

Three surfaces may sit above the target:

- The app's own 28 × 28 indicator, matched by exact ID, owner, level and bounds.
- The invisible full-display windows of Dock (layer 20) and Notification Center (layer 21), matched by process, layer and exact display bounds.
- WindowServer's cursor window, which appears during Display Capture, matched by the owner's protected executable path and the exact cursor level.

The last two also need a fresh Accessibility hit at the anchor that lands on the original app. Several overlays share one hit. Any other window cancels.

## Short clicks

The press is held back until the gesture is classified. A release within half a second, inside the dead zone and never having scrolled, becomes a click. The app rechecks the window, then posts a complete down and up pair at the anchor. The pair must go out within 250 ms of the release. A new press, a key, movement beyond the dead zone or a changed window cancels it. If the target can't be verified after the press was captured, the click is dropped and never sent elsewhere.

Quit on Close gets its evidence through a receipt. The original down is forwarded to it before suppression, and the original up only after both halves were posted. Moving more than four points cancels the close intent, independently of the eight-point dead zone, so a five-point drag can click a tab without requesting a quit. Any other-button press cancels a pending quit first, whatever happens to the press afterwards.

## Generated events

Both click halves and every scroll event start as a copy of the original down. The copy keeps WindowServer's routing to the original window, which the public window fields alone do not establish. The copy then gets a private source that was tagged when it was created, and both features ignore tagged events. The position is never assigned again. On macOS 27, assigning even the same point replaced the window-local position with one outside the content.

Scroll events carry pixel deltas, no momentum and no modifiers. They go to the original process at the anchor, so crossing another window redirects nothing. Nested scroll views follow the app's own hit testing at the anchor.

Generated sources permit all local input and use a zero suppression interval, so posting never holds back the real mouse or keyboard.

## Stopping

Release stops the timer before any deferred work. Escape, other input, lost permission, pause, disable, sleep, session changes, Space changes and display changes cancel. Generation checks reject late results.

A canceled press still has its button-up pending. The app consumes that up before it releases the taps, so no app sees half a click. If the button is no longer down and no up arrives within 200 ms, the sequence ends by itself. The app never posts a down without its matching up ready.

## Losing access

`InputTapPermissionWatchdog` runs on its own queue for as long as the taps exist. It checks every 250 ms during a gesture and once a second while idle, when only other-button events are exposed.

Trust alone is not enough: deleting the enabled row in System Settings can leave `AXIsProcessTrusted()` true. `InputTapPermissionProbe` also creates a keyboard-only filtering tap and immediately invalidates it. macOS strips keyboard events from an unauthorized tap and refuses one with nothing left, so creation proves access. Any failed probe counts as lost access.

On loss the watchdog disables and invalidates both taps from its own queue, then asks the main thread to clean up. A busy main thread can't delay that. Callbacks already queued pass input through. Turning taps on and posting events take the same lock as detaching, so neither can happen after it. Permission loss and quitting skip the wait for a button-up. The intervals are requested schedules, not a promised response time.

The research behind this is in [source credits](PROVENANCE.md#accessibility-entry-deletion-research).

## Limits

- Apps can reject events posted to their process. Apps with their own middle drag belong in the exceptions list.
- macOS can revoke filtering at any moment, so a canceled gesture can't promise to catch the next physical event.
- Coordinates are logical Quartz points and are never multiplied by a display's scale. Mixed-scale displays need a live check.
- Unit tests and synthetic events don't establish how a physical mouse feels. [Testing](TESTING.md) lists what has been checked.

LinearMouse issues [1237](https://github.com/linearmouse/linearmouse/issues/1237) and [1367](https://github.com/linearmouse/linearmouse/issues/1367) informed paired replay and the pointer-movement checks. The implementation is original. Apple references: [event taps](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate(tap:place:options:eventsofinterest:callback:userinfo:)), [posting to a process](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid(_:)), [target process](https://developer.apple.com/documentation/coregraphics/cgeventfield/eventtargetunixprocessid), [window metadata](https://developer.apple.com/documentation/coregraphics/cgwindowlistcopywindowinfo(_:_:)), [source filters](https://developer.apple.com/documentation/coregraphics/cgeventsource/setlocaleventsfilterduringsuppressionstate(_:state:)).
