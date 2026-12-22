import AppKit
import ApplicationServices
import CallQuitsCore
import XCTest
import os
@testable import MxltUtils

/// ⌘W can only close a window that was seen before the key. These cover when the monitor looks for
/// one. The app, its windows and the clock are fake: nothing is posted, tapped or quit.
final class CloseShortcutTargetTests: XCTestCase {
    @MainActor
    private final class Observation: CloseObservation {
        var onChange: CloseWorker.Change
        var onWindowDestroyed: (@MainActor @Sendable () -> Void)?
        private(set) var running = false
        nonisolated init(_ onChange: @escaping CloseWorker.Change) { self.onChange = onChange }
        func start() { running = true }
        func stop() { running = false }
        /// macOS delivers nothing once an observation has stopped.
        func report() { if running { onChange(.windowSetChanged) } }
    }

    /// Has an identity but no process. `NSRunningApplication.current` has none under XCTest.
    private final class FakeApplication: NSRunningApplication, @unchecked Sendable {
        private let pid: pid_t
        init(pid: pid_t) { self.pid = pid }
        override var processIdentifier: pid_t { pid }
        override var bundleIdentifier: String? { "test.mxlt-utils.front" }
        override func isEqual(_ object: Any?) -> Bool { (object as? FakeApplication)?.pid == pid }
    }

    /// The app in front, as far as the monitor can tell.
    private struct App {
        var hasWindow = false
        var answers = true
        var canBeWatched = true
        /// Something the app does while it is being asked to report windows.
        var whileListening: @Sendable (inout App) -> Void = { _ in }
        var now = 10.0
        var lookups = 0
        var watchRequests = 0
        var watches: [Observation] = []
    }

    @MainActor
    private final class Desk {
        let app = OSAllocatedUnfairLock(initialState: App())
        let queue = DispatchQueue(label: "test.shortcut")
        var front: NSRunningApplication?
        var scheduled: [(delay: TimeInterval, action: @MainActor @Sendable () -> Void)] = []
        var quits: [Bool] = []
        let model: QuitModel
        private(set) var monitor: CloseMonitor!

        init(defaults: UserDefaults) {
            var trusted = true
            model = QuitModel(defaults: defaults, readAccessibility: { trusted }, readLoginStatus: { .notRegistered })
            model.enabled = true
            model.additionalCloseMethods = true
            let app = app, application = FakeApplication(pid: 900_002)
            front = application
            let now: @Sendable () -> TimeInterval = { app.withLock { $0.now } }
            let worker = CloseWorker(queue: queue, now: now, makeClient: {
                AccessibilityClient(readAttribute: { _, attribute in
                    let window = AXUIElementCreateApplication(900_001)
                    switch attribute as String {
                    case kAXWindowsAttribute:
                        // Confirming a close takes several reads over a fifth of a second.
                        let open = app.withLock { state -> Bool in
                            if !state.hasWindow { state.now += 0.25 }
                            return state.hasWindow
                        }
                        return (.success, (open ? [window] : []) as NSArray)
                    case kAXFocusedWindowAttribute: return (.success, window)
                    default: return (.failure, nil)
                    }
                }, uptime: now)
            }, observe: { _, _, change in Observation(change) }, watch: { _, change in
                app.withLock { state in
                    state.watchRequests += 1
                    guard state.answers, state.canBeWatched else { return nil }
                    state.whileListening(&state)
                    let watch = Observation(change)
                    state.watches.append(watch)
                    return watch
                }
            }, candidateCapture: { _, _ in
                let (answers, found) = app.withLock { state in
                    state.lookups += 1
                    return (state.answers, state.hasWindow)
                }
                guard answers else { throw AccessibilityClient.NoAnswer() }
                guard found else { return nil }
                let window = AXUIElementCreateApplication(900_001)
                return AccessibilityClient.Hit(application: application, appElement: window, window: window,
                                               initialWindows: [window], buttonFrame: .zero,
                                               allowsApplicationHide: false, trigger: .keyboardShortcut)
            })
            monitor = CloseMonitor(model: model, worker: worker, timing: InputTiming(now: now, schedule: { [unowned self] delay, action in
                scheduled.append((delay, action))
            }), applicationForPID: { $0 == application.processIdentifier ? application : nil }, frontmost: { [unowned self] in front }, eligibility: { _ in true },
                                   terminate: { [unowned self] _, force in quits.append(force); return true })
            // Starting without access installs no tap. Nothing after this creates one.
            trusted = false
            model.system.refreshPermission()
            monitor.start()
            trusted = true
            model.system.refreshPermission()
            model.setMonitoringState(.running)
        }

        var lookups: Int { app.withLock { $0.lookups } }
        var watches: [Observation] { app.withLock { $0.watches } }

        func settle() async {
            for _ in 0..<2 {
                await withCheckedContinuation { done in
                    queue.async { DispatchQueue.main.async { done.resume() } }
                }
            }
        }

        func comesToFront() async {
            monitor.foregroundChanged(front)
            await settle()
        }

        /// Runs what the monitor scheduled last, as if that much time had passed.
        func waitOutLastDelay() async {
            let last = scheduled.removeLast()
            app.withLock { $0.now += last.delay }
            last.action()
            await settle()
        }

        /// ⌘W reaches the app, which closes its window.
        func pressCommandW() async {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: true)!
            event.flags = .maskCommand
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: Array("w".utf16))
            event.setIntegerValueField(.eventTargetUnixProcessID, value: 900_002)
            event.timestamp = UInt64(app.withLock { $0.now } * 1_000_000_000)
            monitor.handleKeyDown(event)
            await settle()
            app.withLock { $0.hasWindow = false }
            guard monitor.hasPendingAttempt else { return }
            await waitOutLastDelay()
            for _ in 0..<100 where monitor.hasPendingAttempt { try? await Task.sleep(for: .milliseconds(20)) }
        }
    }

    @MainActor
    private func desk() -> Desk {
        let suite = "CloseShortcut.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return Desk(defaults: defaults)
    }

    @MainActor
    func testCommandWQuitsAnAppThatAlreadyHasItsWindow() async {
        let desk = desk()
        desk.app.withLock { $0.hasWindow = true }
        await desk.comesToFront()
        XCTAssertEqual(desk.lookups, 1)
        XCTAssertTrue(desk.watches.isEmpty, "An app with a window needs no second observation")
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testCommandWQuitsAnAppWhoseFirstWindowOpensLater() async {
        let desk = desk()
        await desk.comesToFront()
        XCTAssertEqual(desk.watches.map(\.running), [true])
        XCTAssertTrue(desk.scheduled.isEmpty, "Waiting for a window must not poll")
        desk.app.withLock { $0.hasWindow = true }
        desk.watches.last?.report()
        await desk.settle()
        XCTAssertEqual(desk.watches.map(\.running), [false], "The window is found, so the wait is over")
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testWindowThatOpensWhileListeningBeginsIsNotMissed() async {
        let desk = desk()
        desk.app.withLock { $0.whileListening = { $0.hasWindow = true } }
        await desk.comesToFront()
        XCTAssertEqual(desk.lookups, 2)
        XCTAssertEqual(desk.watches.map(\.running), [false])
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testCommandWBeforeAWindowIsSeenNeverQuits() async {
        let desk = desk()
        await desk.comesToFront()
        desk.app.withLock { $0.hasWindow = true } // Opened, but not reported yet.
        await desk.pressCommandW()
        XCTAssertTrue(desk.quits.isEmpty)
        desk.monitor.stop()
    }

    @MainActor
    func testAppThatCannotBeReadOrWatchedIsAskedAgainWithLongerWaitsAndThenLeftAlone() async {
        for answers in [false, true] {
            let desk = desk()
            desk.app.withLock { $0.answers = answers; $0.canBeWatched = false }
            await desk.comesToFront()
            var waits: [TimeInterval] = []
            while let next = desk.scheduled.last, waits.count < 20 {
                waits.append(next.delay)
                await desk.waitOutLastDelay()
            }
            XCTAssertEqual(waits, [0.25, 0.5, 1, 2, 4, 8])
            XCTAssertEqual(desk.lookups, 7)
            XCTAssertEqual(desk.app.withLock { $0.watchRequests }, answers ? 7 : 0,
                           "An app that doesn't answer would only hold up the worker again")
            await desk.comesToFront()
            XCTAssertEqual(desk.scheduled.map(\.delay), [0.25], "Coming to the front again starts over")
            desk.monitor.stop()
        }
    }

    @MainActor
    func testAppThatStopsAnsweringHalfwayIsAskedAgainInsteadOfWaitedFor() async {
        let desk = desk()
        desk.app.withLock { $0.whileListening = { $0.hasWindow = true; $0.answers = false } }
        await desk.comesToFront()
        XCTAssertEqual(desk.watches.map(\.running), [false], "Its window is open, so no report would come")
        XCTAssertEqual(desk.scheduled.map(\.delay), [0.25])
        desk.app.withLock { $0.answers = true }
        if !desk.scheduled.isEmpty { await desk.waitOutLastDelay() }
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testBusyAppIsWatchedOnceItAnswers() async {
        let desk = desk()
        desk.app.withLock { $0.answers = false }
        await desk.comesToFront()
        desk.app.withLock { $0.answers = true }
        XCTAssertEqual(desk.scheduled.count, 1)
        if !desk.scheduled.isEmpty { await desk.waitOutLastDelay() }
        XCTAssertTrue(desk.scheduled.isEmpty)
        XCTAssertEqual(desk.watches.map(\.running), [true])
        desk.app.withLock { $0.hasWindow = true }
        desk.watches.last?.report()
        await desk.settle()
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testLookupDelayedByABusyWorkerIsRepeated() async {
        let desk = desk()
        desk.app.withLock { $0.hasWindow = true }
        desk.queue.suspend()
        desk.monitor.foregroundChanged(desk.front)
        desk.app.withLock { $0.now += 0.6 }
        desk.queue.resume()
        await desk.settle()
        XCTAssertEqual(desk.lookups, 0, "An old request is not worth a slow read")
        XCTAssertEqual(desk.scheduled.map(\.delay), [0.25])
        if !desk.scheduled.isEmpty { await desk.waitOutLastDelay() }
        await desk.pressCommandW()
        XCTAssertEqual(desk.quits, [false])
        desk.monitor.stop()
    }

    @MainActor
    func testNothingIsKeptOnceAnotherAppIsInFront() async {
        for hasWindow in [true, false] {
            let desk = desk(), app = desk.front
            desk.app.withLock { $0.hasWindow = hasWindow }
            desk.queue.suspend()
            desk.monitor.foregroundChanged(app)
            desk.front = FakeApplication(pid: 900_003) // Its own report is still on its way.
            desk.queue.resume()
            await desk.settle()
            XCTAssertNotEqual(desk.watches.last?.running, true)
            desk.front = app
            await desk.pressCommandW()
            XCTAssertTrue(desk.quits.isEmpty)
            desk.monitor.stop()
        }
    }

    @MainActor
    func testLeavingTheAppOrTurningOffEndsTheWait() async {
        let endings: [(String, @MainActor (Desk) -> Void)] = [
            ("no app", { $0.front = nil; $0.monitor.foregroundChanged(nil) }),
            ("another app", { $0.front = FakeApplication(pid: 900_003); $0.monitor.foregroundChanged($0.front) }),
            ("off", { $0.monitor.stop() }),
        ]
        for (name, end) in endings {
            for answers in [true, false] {
                let desk = desk()
                desk.app.withLock { $0.answers = answers }
                await desk.comesToFront()
                let watch = desk.watches.last
                XCTAssertEqual(watch?.running, answers ? true : nil, name)
                XCTAssertEqual(desk.scheduled.count, answers ? 0 : 1, name)
                desk.app.withLock { $0.hasWindow = true; $0.answers = true }
                end(desk)
                await desk.settle()
                XCTAssertNotEqual(watch?.running, true, name)
                let before = desk.lookups
                watch?.onChange(.windowSetChanged) // One that was already on its way.
                if !desk.scheduled.isEmpty { await desk.waitOutLastDelay() }
                await desk.settle()
                XCTAssertEqual(desk.lookups, before, "A late report or retry must not disturb what is in front now: \(name)")
                desk.monitor.stop()
            }
        }
    }
}
