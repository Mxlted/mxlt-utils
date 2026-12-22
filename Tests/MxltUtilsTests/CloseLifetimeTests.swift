import AppKit
import CallQuitsCore
import MxltCore
import XCTest
import os
@testable import MxltUtils

final class CloseLifetimeTests: XCTestCase {
    @MainActor
    func testWorkerCompletesMissingHit() async {
        let queue = DispatchQueue(label: "test.release")
        let worker = CloseWorker(queue: queue)
        var callbacks = 0
        worker.mouseUp(point: .zero, eventTime: ProcessInfo.processInfo.systemUptime, generation: 0) { _ in
            callbacks += 1
        }
        await flush(queue)
        XCTAssertEqual(callbacks, 1)
    }

    @MainActor
    func testSupersededCandidatesNeverEnterCapture() async {
        for keepLatest in [false, true] {
            let queue = DispatchQueue(label: "test.candidates")
            let captured = OSAllocatedUnfairLock(initialState: [pid_t]())
            let worker = CloseWorker(queue: queue, watch: { _, _ in nil }, candidateCapture: { _, pid in
                captured.withLock { $0.append(pid) }
                return nil
            })
            queue.suspend()
            for i in 1...24 {
                worker.cancelCandidate(generation: UInt64(i))
                worker.prepareCandidate(targetPID: pid_t(i), generation: UInt64(i), onChange: { _ in }) { _ in }
            }
            if !keepLatest { worker.cancelCandidate(generation: 25) }
            queue.resume()
            await flush(queue)
            XCTAssertEqual(captured.withLock { $0 }, keepLatest ? [24] : [])
        }
    }

    /// The app may be slow to answer, and a click can already be waiting for the worker.
    @MainActor
    func testLookupThatGoesOutOfDateHalfwayAsksTheAppNothingMore() async {
        for found in [false, true] {
            let queue = DispatchQueue(label: "test.outdated")
            let entered = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
            let questions = OSAllocatedUnfairLock(initialState: 0)
            let worker = CloseWorker(queue: queue, observe: { _, _, _ in questions.withLock { $0 += 1 }; return nil },
                                     watch: { _, _ in questions.withLock { $0 += 1 }; return nil }, candidateCapture: { _, _ in
                entered.signal()
                _ = finish.wait(timeout: .now() + 2)
                let window = AXUIElementCreateApplication(900_001)
                return found ? .init(application: .current, appElement: window, window: window, initialWindows: [window],
                                     buttonFrame: .zero, allowsApplicationHide: false, trigger: .keyboardShortcut) : nil
            })
            worker.cancelCandidate(generation: 1)
            worker.prepareCandidate(targetPID: 900_002, generation: 1, onChange: { _ in }) { _ in XCTFail("Out of date") }
            XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
            worker.cancelCandidate(generation: 2)
            finish.signal()
            await flush(queue)
            XCTAssertEqual(questions.withLock { $0 }, 0)
        }
    }

    @MainActor
    func flush(_ queue: DispatchQueue = .main) async {
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
    }

    private func mouse(_ type: CGEventType, time: Double, shift: Bool = false) -> CGEvent {
        let event = CGEvent(mouseEventSource: nil, mouseType: type,
                            mouseCursorPosition: CGPoint(x: 5, y: 5), mouseButton: .left)!
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(getpid()))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: 0)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 0)
        event.timestamp = UInt64(time * 1_000_000_000)
        event.flags = shift ? .maskShift : []
        XCTAssertEqual(event.getIntegerValueField(.eventTargetUnixProcessID), Int64(getpid()))
        XCTAssertEqual(event.timestamp, UInt64(time * 1_000_000_000))
        return event
    }

    @MainActor
    private func model() -> QuitModel {
        let suite = "CloseLifetime.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = QuitModel(defaults: defaults, readAccessibility: { true }, readLoginStatus: { .notRegistered })
        model.enabled = true
        model.forceQuitEnabled = true
        model.setMonitoringState(.running)
        return model
    }

    @MainActor
    func testMonitorMissAndStalledReleaseClearSilentlyAndLateJobsCannotAffectNextAttempt() async {
        let queue = DispatchQueue(label: "test.close")
        var timers = [@MainActor () -> Void]()
        let clock = InputTiming(now: { 10 }, schedule: { _, callback in timers.append(callback) })
        let worker = CloseWorker(queue: queue, now: clock.now, capture: { _ in nil })
        let quit = model()
        let monitor = CloseMonitor(model: quit, worker: worker, timing: clock, readPID: { _ in getpid() }, applicationForPID: { _ in .current }, eligibility: { _ in true },
                                   terminate: { _, _ in XCTFail(); return false })
        let initialCount = quit.system.activity.count
        for stalled in [false, true] {
            if stalled { queue.suspend() }
            monitor.handle(.leftMouseDown, event: mouse(.leftMouseDown, time: 9.9))
            monitor.handle(.leftMouseUp, event: mouse(.leftMouseUp, time: 10))
            XCTAssertTrue(monitor.hasPendingAttempt)
            if stalled {
                timers.last?()
                XCTAssertFalse(monitor.hasPendingAttempt)
                monitor.handle(.leftMouseDown, event: mouse(.leftMouseDown, time: 10))
                queue.resume()
            }
            await flush(queue)
            XCTAssertEqual(monitor.hasPendingAttempt, stalled)
            monitor.cancelForAuxiliaryInput()
            XCTAssertFalse(monitor.hasPendingAttempt)
            XCTAssertEqual(quit.system.activity.count, initialCount)
        }
    }

    @MainActor
    func testOnlyTimelyInFrameShiftRedProofCanReachRecordingSink() async {
        for (trigger, delay, inside, alive, expected) in [
            (CloseTrigger.windowButton, 0.0, true, true, true),
            (.windowButton, 0.01, true, true, false),
            (.middleClickTab, 0, true, true, false),
            (.dialogCancel, 0, true, true, false),
            (.windowButton, 0, false, true, false),
            (.windowButton, 0, true, false, false)
        ] {
            let queue = DispatchQueue(label: "test.force")
            let now = OSAllocatedUnfairLock(initialState: 10.0)
            let timing = InputTiming(now: { now.withLock { $0 } }, schedule: { _, _ in })
            let worker = CloseWorker(queue: queue, now: timing.now, capture: { _ in
                let element = AXUIElementCreateApplication(900_001)
                now.withLock { $0 += delay }
                return AccessibilityClient.Hit(application: .current, appElement: element, window: element,
                    initialWindows: [element], buttonFrame: inside ? CGRect(x: 0, y: 0, width: 10, height: 10) : .zero,
                    allowsApplicationHide: false, trigger: trigger)
            })
            var requests: [Bool] = []
            var eligible = true
            let monitor = CloseMonitor(model: model(), worker: worker, timing: timing, readPID: { _ in getpid() }, applicationForPID: { _ in .current }, eligibility: { _ in eligible },
                                       terminate: { _, force in requests.append(force); return false })
            monitor.handle(.leftMouseDown, event: mouse(.leftMouseDown, time: 9.9, shift: true))
            XCTAssertTrue(monitor.hasPendingAttempt)
            eligible = alive
            monitor.handle(.leftMouseUp, event: mouse(.leftMouseUp, time: 10, shift: true))
            monitor.handle(.leftMouseUp, event: mouse(.leftMouseUp, time: 10, shift: true))
            await flush(queue)
            XCTAssertEqual(requests, expected ? [true] : [])
            XCTAssertFalse(monitor.hasPendingAttempt)
        }
    }

    @MainActor
    func testCancelDuringCaptureAndAfterWorkerDispatch() async {
        for cancelDuringCapture in [true, false] {
            let queue = DispatchQueue(label: "test.cancellation")
            let entered = DispatchSemaphore(value: 0)
            let finish = DispatchSemaphore(value: 0)
            let worker = CloseWorker(queue: queue, now: { 10 }, capture: { _ in
                entered.signal()
                _ = finish.wait(timeout: .now() + 2)
                return nil
            })
            let monitor = CloseMonitor(model: model(), worker: worker, timing: InputTiming(now: { 10 }),
                                       readPID: { _ in getpid() }, applicationForPID: { _ in .current }, eligibility: { _ in true }, terminate: { _, _ in XCTFail(); return false })
            monitor.handle(.leftMouseDown, event: mouse(.leftMouseDown, time: 9.9))
            monitor.handle(.leftMouseUp, event: mouse(.leftMouseUp, time: 10))
            XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
            if cancelDuringCapture { monitor.cancelForAuxiliaryInput() }
            finish.signal()
            queue.sync {}
            if !cancelDuringCapture { monitor.cancelForAuxiliaryInput() }
            monitor.handle(.leftMouseDown, event: mouse(.leftMouseDown, time: 10))
            finish.signal()
            await flush(queue)
            XCTAssertTrue(monitor.hasPendingAttempt)
            monitor.cancelForAuxiliaryInput()
        }
    }
}
