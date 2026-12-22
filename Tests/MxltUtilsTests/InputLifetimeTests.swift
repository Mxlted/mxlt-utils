import AppKit
import CallQuitsCore
import MxltCore
import XCTest
import os
@testable import MxltUtils

final class InputLifetimeTests: XCTestCase {
    @MainActor
    func flush(_ queue: DispatchQueue = .main) async {
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
    }

    private static func pin(_ sequence: MiddleScrollSequence) -> MiddleScrollWindowSnapshot? {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        return MiddleScrollWindowSnapshot(window: [
            kCGWindowNumber as String: NSNumber(value: sequence.windowID),
            kCGWindowOwnerPID as String: NSNumber(value: sequence.processID),
            kCGWindowBounds as String: frame.dictionaryRepresentation,
            kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1
        ], processID: sequence.processID, windowID: sequence.windowID, anchor: sequence.anchor)
    }

    func event(_ type: CGEventType, time: Double = ProcessInfo.processInfo.systemUptime,
               x: Double = 40) -> CGEvent {
        let event = CGEvent(mouseEventSource: nil, mouseType: type,
                            mouseCursorPosition: CGPoint(x: x, y: 40), mouseButton: .center)!
        event.setIntegerValueField(.eventTargetUnixProcessID, value: 999_998)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 37)
        event.timestamp = UInt64(time * 1_000_000_000)
        event.flags = []
        return event
    }

    @MainActor
    func testFailedFastReplayCompletesOnceWithoutPosting() async {
        let gate = InputTapPermissionWatchdog(readPermission: { true }, detach: {}, onRevoked: {})
        let service = MiddleScrollService(gate: gate, eligible: [999_998], readWindow: Self.pin, post: { _, _ in XCTFail() })
        var finished: [UInt64] = []
        service.onMiddleClickBegan = { _, _ in 42 }
        service.onMiddleClickFinished = { token, up in
            XCTAssertNil(up)
            finished.append(token)
        }
        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown)))
        XCTAssertTrue(service.handle(.otherMouseUp, event: event(.otherMouseUp)))
        await flush()
        XCTAssertEqual(finished, [42])
        service.stopImmediately()
        XCTAssertEqual(finished, [42])
    }

    @MainActor
    func testIdleCallbacksDoNoCancellationWork() async {
        let gate = InputTapPermissionWatchdog(readPermission: { true }, detach: {}, onRevoked: {})
        let service = MiddleScrollService(gate: gate, eligible: [], post: { _, _ in XCTFail() })
        let suite = "Idle.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = CloseMonitor(model: QuitModel(defaults: defaults, readAccessibility: { false }))
        let down = event(.otherMouseDown)
        for _ in 0..<25 { XCTAssertNil(monitor.beginInterceptedMiddleClick(down)) }
        let key = CGEvent(source: nil)!
        for _ in 0..<1000 { XCTAssertFalse(service.handle(.keyDown, event: key)) }
        XCTAssertEqual(monitor.generation, 0)
        XCTAssertEqual(service.generation, 0)
        service.stopImmediately()
    }

    /// Stands in for the native taps and records what the service asks of them.
    @MainActor
    private final class Input: MiddleScrollInput {
        var isOn = true
        var works = true
        var changes: [Bool] = []
        var resumes = 0
        var held: Bool { changes.last ?? false }
        func setHeld(_ held: Bool) -> Bool {
            changes.append(held)
            return works
        }
        func resume() -> Bool {
            resumes += 1
            isOn = works
            return works
        }
    }

    @MainActor
    private final class Scenario {
        let input = Input()
        let queue = DispatchQueue(label: "test.replay")
        let gate = InputTapPermissionWatchdog(readPermission: { true }, detach: {}, onRevoked: {})
        let clock = OSAllocatedUnfairLock(initialState: 10.0)
        let checks = OSAllocatedUnfairLock(initialState: 0)
        let valid = OSAllocatedUnfairLock(initialState: true)
        var held = true
        var trusted = true
        var alive = true
        let creation = OSAllocatedUnfairLock(initialState: (fails: false, expires: false))
        var timers: [@MainActor () -> Void] = []
        var completions: [UInt64] = []
        var successes: [UInt64] = []
        var posts: [CGEventType] = []
        var presses = 0
        var pins = 0
        var aux = 0
        var moves = 0

        func service() -> MiddleScrollService {
            let timing = InputTiming(now: { [clock] in clock.withLock { $0 } },
                                     schedule: { _, action in self.timers.append(action) })
            let service = MiddleScrollService(gate: gate, eligible: [999_998], input: input, worker: queue,
                timing: timing, trusted: { self.trusted }, buttonDown: { self.held },
                readWindow: { sequence in self.pins += 1; return InputLifetimeTests.pin(sequence) },
                resolve: { [checks, valid] sequence, pin, _, _ in
                    XCTAssertEqual(pin.bounds.width, 100)
                    return MiddleScrollTarget(processID: sequence.processID, windowID: sequence.windowID,
                        anchor: sequence.anchor, appCheck: { self.alive }, windowIsValid: { _ in
                            checks.withLock { $0 += 1 }
                            return valid.withLock { $0 }
                        })
                }, makeEvent: { [creation, clock] original, template, pid, id, anchor in
                    let plan = creation.withLock { $0 }
                    if plan.fails && original.type == .otherMouseUp { return nil }
                    if plan.expires { clock.withLock { $0 = 11 } }
                    return MiddleScrollEventRouting.replayEvent(original, template: template, processID: pid,
                                                                windowID: id, anchor: anchor)
                }, post: { event, pid in
                    XCTAssertEqual(pid, 999_998)
                    XCTAssertTrue(CloseMonitorInput.isSynthetic(event))
                    self.posts.append(event.type)
                })
            service.onAuxiliaryPress = { self.aux += 1 }
            service.onMiddleClickBegan = { _, _ in self.presses += 1; return UInt64(self.presses) }
            service.onMiddleClickMoved = { _, _ in self.moves += 1 }
            service.onMiddleClickFinished = { token, up in
                self.completions.append(token)
                if let up {
                    XCTAssertEqual(up.type, .otherMouseUp)
                    XCTAssertFalse(CloseMonitorInput.isSynthetic(up))
                    self.successes.append(token)
                }
            }
            return service
        }
    }

    @MainActor
    private func click(_ service: MiddleScrollService, x: Double = 40) {
        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.98)))
        if x != 40 { XCTAssertTrue(service.handle(.otherMouseDragged, event: event(.otherMouseDragged, time: 9.99, x: x))) }
        XCTAssertTrue(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10, x: x)))
    }

    @MainActor
    func testEveryReplayFailureCompletesItsReceiptOnce() async {
        for reason in ["dead", "covered", "revoked", "disabled", "tapLoss", "creation", "expired",
                       "negative", "invalid", "late", "key", "movement", "flags", "exclusion", "deadline", "stop"] {
            let state = Scenario()
            let service = state.service()
            state.queue.suspend()
            switch reason {
            case "expired": state.clock.withLock { $0 = 10.251 }
            case "negative": state.clock.withLock { $0 = 9.9 }
            case "invalid": state.clock.withLock { $0 = .nan }
            default: break
            }
            click(service)
            await flush()
            switch reason {
            case "dead": state.alive = false
            case "covered": state.valid.withLock { $0 = false }
            case "revoked": state.gate.invalidate()
            case "disabled": service.stop()
            case "tapLoss":
                state.input.isOn = false
                _ = service.handle(.tapDisabledByUserInput, event: event(.otherMouseUp))
            case "creation": state.creation.withLock { $0.fails = true }
            case "late": state.creation.withLock { $0.expires = true }
            case "key": _ = service.handle(.keyDown, event: CGEvent(source: nil)!)
            case "flags": _ = service.handle(.flagsChanged, event: CGEvent(source: nil)!)
            case "movement": _ = service.handle(.mouseMoved, event: event(.mouseMoved, x: 80))
            case "exclusion": service.updateExclusions(["test.editor"])
            case "deadline": state.timers.last?()
            case "stop": service.stopImmediately()
            default: break
            }
            state.queue.resume()
            await flush(state.queue)
            XCTAssertFalse(service.hasPendingReplay, reason)
            state.timers.forEach { $0() }
            service.stopImmediately()
            XCTAssertEqual(state.completions, [1], reason)
            XCTAssertTrue(state.posts.isEmpty, reason)
            XCTAssertTrue(state.successes.isEmpty, reason)
            if ["expired", "negative", "invalid"].contains(reason) {
                XCTAssertEqual(state.checks.withLock { $0 }, 0)
            }
        }
    }

    @MainActor
    func testRapidClickAndStaleCallbackCannotCancelNewReceipt() async {
        let state = Scenario()
        let service = state.service()
        state.queue.suspend()
        click(service)
        await flush()
        state.queue.resume()
        state.queue.sync {}
        click(service, x: 45)
        XCTAssertFalse(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10)))
        state.timers.first?()
        await flush()
        await flush(state.queue)
        state.timers.forEach { $0() }
        XCTAssertEqual(state.pins, 2)
        XCTAssertEqual(state.completions, [1, 2])
        XCTAssertEqual(state.successes, [2])
        XCTAssertEqual(state.moves, 1)
        XCTAssertEqual(state.posts, [.otherMouseDown, .otherMouseUp])
        service.stopImmediately()
    }

    @MainActor
    func testPairedClickCanSurviveFivePointDriftWithoutAuthorizingClose() async {
        let state = Scenario()
        let service = state.service()
        let suite = "Bridge.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let quit = QuitModel(defaults: defaults, readAccessibility: { true })
        quit.enabled = true
        quit.setMonitoringState(.running)
        let timing = InputTiming(now: { 10 }, schedule: { _, _ in })
        let monitor = CloseMonitor(model: quit, worker: CloseWorker(now: timing.now, capture: { _ in nil }),
            timing: timing, readPID: { _ in 999_998 }, applicationForPID: { _ in .current },
            eligibility: { _ in true }, terminate: { _, _ in XCTFail(); return false })
        service.onMiddleClickBegan = { event, pin in
            let token = monitor.beginInterceptedMiddleClick(event, pin: pin)
            XCTAssertNotNil(token)
            return token
        }
        service.onMiddleClickMoved = { token, point in
            monitor.moveInterceptedMiddleClick(token, to: point)
            XCTAssertFalse(monitor.hasPendingAttempt)
        }
        service.onMiddleClickFinished = { token, up in monitor.finishInterceptedMiddleClick(token, release: up) }
        click(service, x: 45)
        await flush()
        await flush(state.queue)
        XCTAssertFalse(monitor.hasPendingAttempt)
        XCTAssertEqual(state.posts, [.otherMouseDown, .otherMouseUp])
        service.stopImmediately()
    }

    @MainActor
    private final class Observation: CloseObservation {
        var starts = 0
        var stops = 0
        var onChange: CloseWorker.Change = { _ in }
        var onWindowDestroyed: (@MainActor @Sendable () -> Void)?
        func start() { starts += 1 }
        func stop() { stops += 1 }
    }

    @MainActor
    func testOnlySuccessfulMiddleReplayAndStableLastTabCanRequestOneGracefulQuit() async {
        for allowReplay in [false, true] {
            let suite = "MiddleBridge.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = QuitModel(defaults: defaults, readAccessibility: { true }, readLoginStatus: { .notRegistered })
            model.enabled = true
            model.forceQuitEnabled = true
            model.setMonitoringState(.running)
            let state = Scenario()
            state.valid.withLock { $0 = allowReplay }
            let service = state.service()
            let queue = DispatchQueue(label: "test.middle-quit")
            let observation = Observation()
            let clock = state.clock
            let timing = InputTiming(now: { clock.withLock { $0 } }, schedule: { _, _ in })
            let reads = OSAllocatedUnfairLock(initialState: 0)
            let worker = CloseWorker(queue: queue, now: timing.now, makeClient: {
                AccessibilityClient(readAttribute: { _, attribute in
                    guard attribute as String == kAXWindowsAttribute else { return (.failure, nil) }
                    let count = reads.withLock { $0 += 1; return $0 }
                    clock.withLock { $0 = count == 1 ? 10.02 : 10.26 }
                    return (.success, [] as NSArray)
                }, uptime: timing.now)
            }, observe: { _, focus, _ in
                XCTAssertFalse(focus)
                return observation
            }, capture: { press in
                XCTAssertTrue(press.middleClick && press.includingTabs)
                let window = AXUIElementCreateApplication(999_998)
                return AccessibilityClient.Hit(application: .current, appElement: window, window: window,
                    initialWindows: [window], buttonFrame: CGRect(x: 20, y: 20, width: 60, height: 60),
                    allowsApplicationHide: false, trigger: .middleClickTab)
            })
            var requests = [Bool]()
            let done = allowReplay ? expectation(description: "graceful quit recorded") : nil
            let monitor = CloseMonitor(model: model, worker: worker, timing: timing, readPID: { _ in 999_998 },
                applicationForPID: { _ in .current }, eligibility: { _ in true }, terminate: { _, force in
                    requests.append(force)
                    done?.fulfill()
                    return false
                })
            service.onAuxiliaryPress = monitor.cancelForAuxiliaryInput
            service.onMiddleClickBegan = monitor.beginInterceptedMiddleClick
            service.onMiddleClickFinished = monitor.finishInterceptedMiddleClick
            let down = event(.otherMouseDown, time: 9.98)
            let up = event(.otherMouseUp, time: 10)
            // The stamped PID is sufficient for a release whose surface has already closed.
            up.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 0)
            up.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: 0)
            XCTAssertTrue(service.handle(.otherMouseDown, event: down))
            XCTAssertTrue(monitor.hasPendingAttempt)
            await flush(queue)
            monitor.handle(.otherMouseUp, event: up) // An unmatched raw up cannot complete interception.
            await flush(queue)
            XCTAssertEqual(observation.starts, 0)
            XCTAssertTrue(service.handle(.otherMouseUp, event: up))
            await flush()
            await flush(state.queue)
            await flush(queue)
            if let done { await fulfillment(of: [done], timeout: 2) }
            XCTAssertEqual(requests, allowReplay ? [false] : [])
            XCTAssertEqual(reads.withLock { $0 }, allowReplay ? 2 : 0)
            XCTAssertEqual(observation.starts, allowReplay ? 1 : 0)
            XCTAssertEqual(observation.stops, observation.starts)
            XCTAssertFalse(monitor.hasPendingAttempt)
            XCTAssertEqual(state.posts, allowReplay ? [.otherMouseDown, .otherMouseUp] : [])
            service.stopImmediately()
        }
    }

    @MainActor
    func testPendingMovingCenteredAndDrainingValidationCounts() async {
        let state = Scenario()
        let service = state.service()
        let frame = 1.0 / 60
        service.tick(initialInterval: frame)
        XCTAssertEqual(state.checks.withLock { $0 }, 0)
        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.99)))
        await flush()
        await flush(state.queue)
        for _ in 0..<10 { service.tick(initialInterval: frame) }
        XCTAssertEqual(state.checks.withLock { $0 }, 1)
        XCTAssertTrue(service.handle(.otherMouseDragged, event: event(.otherMouseDragged, time: 10, x: 640)))
        service.tick(initialInterval: frame)
        await flush(state.queue)
        XCTAssertEqual(state.posts, [.scrollWheel])
        XCTAssertTrue(service.handle(.otherMouseDragged, event: event(.otherMouseDragged, time: 10)))
        service.tick(initialInterval: frame)
        await flush(state.queue)
        XCTAssertEqual(state.posts, [.scrollWheel])
        XCTAssertEqual(state.checks.withLock { $0 }, 3)
        service.stop()
        XCTAssertTrue(service.isDraining)
        state.held = false
        service.tick(initialInterval: frame)
        state.clock.withLock { $0 += 0.21 }
        service.tick(initialInterval: frame)
        XCTAssertFalse(service.hasTap)
        XCTAssertEqual(state.checks.withLock { $0 }, 3)
        XCTAssertEqual(state.completions, [1])
        XCTAssertTrue(state.successes.isEmpty)
    }

    @MainActor
    func testKeysMovesAndOtherClicksAreFilteredOnlyWhileAPressNeedsThem() async {
        XCTAssertEqual(MiddleScrollTaps.buttonTypes, [.otherMouseDown, .otherMouseUp, .otherMouseDragged])
        XCTAssertEqual(MiddleScrollTaps.heldTypes, [.mouseMoved, .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown])
        let state = Scenario()
        let service = state.service()
        // Presses that stay native never widen the filter.
        let shifted = event(.otherMouseDown, time: 9.98)
        shifted.flags = .maskShift
        let excluded = event(.otherMouseDown, time: 9.98)
        excluded.setIntegerValueField(.eventTargetUnixProcessID, value: 999_997)
        let fourth = event(.otherMouseDown, time: 9.98)
        fourth.setIntegerValueField(.mouseEventButtonNumber, value: 3)
        for press in [shifted, excluded, fourth] { XCTAssertFalse(service.handle(.otherMouseDown, event: press)) }
        await flush()
        XCTAssertEqual(state.input.changes, [])

        let began = service.onMiddleClickBegan
        service.onMiddleClickBegan = { event, pin in
            XCTAssertEqual(state.input.changes, [true], "Escape is covered before the press is held back")
            return began?(event, pin)
        }
        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.98)))
        XCTAssertTrue(service.handle(.otherMouseDragged, event: event(.otherMouseDragged, time: 9.99, x: 300)))
        await flush()
        XCTAssertEqual(state.input.changes, [true])
        XCTAssertTrue(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10, x: 300)))
        XCTAssertEqual(state.input.changes, [true], "Never switched off inside the callback")
        await flush()
        XCTAssertEqual(state.input.changes, [true, false])
        service.stopImmediately()
    }

    @MainActor
    func testFilterStaysWideThroughPendingClicksAndCanceledPresses() async {
        let state = Scenario()
        let service = state.service()
        state.queue.suspend()
        click(service)
        await flush()
        XCTAssertTrue(service.hasPendingReplay)
        XCTAssertTrue(state.input.held, "A key can still cancel the queued click")
        click(service) // Settles the first click, and must not narrow the filter for the second.
        await flush()
        XCTAssertEqual(state.input.changes, [true])
        state.queue.resume()
        await flush(state.queue)
        await flush()
        XCTAssertFalse(service.hasPendingReplay)
        XCTAssertEqual(state.successes, [2])
        XCTAssertEqual(state.input.changes, [true, false])

        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.98)))
        let escape = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)!
        XCTAssertTrue(service.handle(.keyDown, event: escape))
        XCTAssertFalse(service.handle(.keyDown, event: escape), "Only the first Escape belongs to the gesture")
        await flush()
        XCTAssertEqual(state.completions, [1, 2, 3])
        XCTAssertTrue(state.input.held, "The canceled press still has its release to consume")
        XCTAssertTrue(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10)))
        await flush()
        XCTAssertEqual(state.input.changes, [true, false, true, false])
        XCTAssertEqual(state.successes, [2])
        service.stopImmediately()
    }

    @MainActor
    func testPressStaysNativeWhenTheFilterCannotWiden() async {
        let state = Scenario()
        let service = state.service()
        var failures = 0
        service.onFailure = { failures += 1 }
        state.input.works = false
        XCTAssertFalse(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.98)))
        XCTAssertFalse(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10)))
        await flush()
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(state.presses, 0)
        XCTAssertFalse(service.hasTap)

        // Access lost while the press is being checked: the watchdog reports it, once.
        let gate = InputTapPermissionWatchdog(readPermission: { false }, detach: {}, onRevoked: {})
        let input = Input()
        let revoked = MiddleScrollService(gate: gate, eligible: [999_998], input: input, readWindow: { sequence in
            gate.checkPermission()
            return Self.pin(sequence)
        }, post: { _, _ in XCTFail() })
        revoked.onMiddleClickBegan = { _, _ in XCTFail(); return nil }
        revoked.onFailure = { XCTFail() }
        XCTAssertFalse(revoked.handle(.otherMouseDown, event: event(.otherMouseDown)))
        XCTAssertEqual(input.changes, [])
        revoked.stopImmediately()
    }

    @MainActor
    func testTapNoticesCountOnlyWhenATapIsOffAndRecoveryReplenishes() async {
        let state = Scenario()
        let service = state.service()
        var failures = 0
        var recovering: [Bool] = []
        service.onFailure = { failures += 1 }
        service.onRecovery = { recovering.append($0) }
        XCTAssertTrue(service.handle(.otherMouseDown, event: event(.otherMouseDown, time: 9.98)))
        // Late notices about our own switching leave the gesture alone.
        for notice in [CGEventType.tapDisabledByUserInput, .tapDisabledByTimeout] {
            XCTAssertFalse(service.handle(notice, event: CGEvent(source: nil)!))
        }
        XCTAssertEqual(state.completions, [])
        XCTAssertTrue(service.handle(.otherMouseUp, event: event(.otherMouseUp, time: 10)))
        await flush()
        await flush(state.queue)
        XCTAssertEqual(state.successes, [1])
        XCTAssertEqual(state.input.resumes, 0)

        for attempt in 1...2 {
            state.input.isOn = false
            // One stall can switch off both taps, and each of them sends its own notice.
            for notice in [CGEventType.tapDisabledByTimeout, .tapDisabledByTimeout, .tapDisabledByUserInput] {
                XCTAssertFalse(service.handle(notice, event: CGEvent(source: nil)!))
            }
            for _ in 0..<200 where state.input.resumes < attempt { try? await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(state.input.resumes, attempt)
            XCTAssertTrue(service.hasTap)
            state.clock.withLock { $0 += 61 }
        }
        XCTAssertEqual(recovering, [true, false, true, false])
        XCTAssertEqual(failures, 0)
        state.clock.withLock { $0 -= 60 }
        state.input.isOn = false
        XCTAssertFalse(service.handle(.tapDisabledByTimeout, event: CGEvent(source: nil)!))
        XCTAssertEqual(failures, 1, "Two timeouts within a minute stop the feature")
        XCTAssertFalse(service.hasTap)
    }

    @MainActor
    func testAggregateInputCosts() async {
        guard ProcessInfo.processInfo.environment["MXLT_MEASURE_INPUT"] == "1" else { return }
        _ = NSApplication.shared
        let window = NSPanel(contentRect: NSRect(x: 1, y: 1, width: 4, height: 4),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        try? await Task.sleep(nanoseconds: 40_000_000)
        let state = Scenario()
        let service = state.service()
        let key = CGEvent(source: nil)!
        let now = { ProcessInfo.processInfo.systemUptime }
        let start = now()
        for _ in 0..<10_000 { _ = service.handle(.keyDown, event: key) }
        let idle = now() - start
        guard let id = CGWindowID(exactly: window.windowNumber), id > 0 else { XCTFail("No test surface"); return }
        let lookup = now()
        var matches = 0
        for _ in 0..<100 {
            if let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
               info.contains(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id }) { matches += 1 }
        }
        let cost = now() - lookup
        let down = event(.otherMouseDown, time: 9.99)
        let up = event(.otherMouseUp, time: 10)
        let begin = now()
        for _ in 0..<100 {
            _ = service.handle(.otherMouseDown, event: down)
            _ = service.handle(.otherMouseUp, event: up)
        }
        let pairs = now() - begin
        service.stopImmediately()
        var delays = [Double]()
        for _ in 0..<100 {
            let sent = now()
            await flush(state.queue)
            delays.append(now() - sent)
        }
        print("Aggregate microseconds, idle per callback \(idle * 100), simulated pair \(pairs * 10000), exact window lookup \(cost * 10000) (\(matches)/100), worker round trip mean \(delays.reduce(0, +) * 10000)")
        XCTAssertTrue(state.posts.isEmpty)
    }
}
