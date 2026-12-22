import AppKit
import Combine
import ServiceManagement
import MxltCore
import XCTest
import os
@testable import MxltUtils

@MainActor
private final class TestScrollService: MiddleScrollService {
    var canStart = false
    var filterDenied = false
    var tapPresent = false
    var contexts = 0
    override var hasTap: Bool { tapPresent }
    override var inputAccessUnavailable: Bool { filterDenied }
    override func cancel() { contexts += 1 }
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var immediateStops = 0
    private(set) var currentExclusions: Set<String> = []
    private(set) var readSettings: (() -> ScrollSettings)?

    override func start(readSettings: @escaping () -> ScrollSettings, exclusions: Set<String>) -> Bool {
        starts += 1
        self.readSettings = readSettings
        currentExclusions = exclusions
        return canStart
    }

    override func updateExclusions(_ exclusions: Set<String>) { currentExclusions = exclusions }
    override func stop() { stops += 1 }
    override func stopImmediately() { immediateStops += 1; tapPresent = false }
}

@MainActor
private final class TestQuitService: QuitMonitoring {
    weak var model: QuitModel?
    var starts = 0, stops = 0, retries = 0, invalidations = 0, aux = 0, begins = 0
    var startState: MonitoringState = .running
    func start() { starts += 1; model?.setMonitoringState(startState) }
    func stop() { stops += 1; model?.setMonitoringState(.paused) }
    func retry() { retries += 1; model?.setMonitoringState(startState) }
    func invalidateContext() { invalidations += 1 }
    var foregroundUpdates: [NSRunningApplication?] = []
    func foregroundChanged(_ app: NSRunningApplication?) { foregroundUpdates.append(app) }
    func cancelForAuxiliaryInput() { aux += 1 }
    func beginInterceptedMiddleClick(_ event: CGEvent, pin: MiddleScrollWindowSnapshot?) -> UInt64? {
        begins += 1
        return 1
    }
    func finishInterceptedMiddleClick(_ token: UInt64, release: CGEvent?) {}
    func moveInterceptedMiddleClick(_ token: UInt64, to point: CGPoint) {}
}

final class UtilityModelTests: XCTestCase {
    @MainActor
    private func makeModel(_ service: TestScrollService, monitor: TestQuitService? = nil, trusted: @escaping () -> Bool = { true },
                           foreground: AnyPublisher<NSRunningApplication?, Never>? = nil) -> UtilityModel {
        let suite = "MxltUtilsCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let quit = QuitModel(defaults: defaults, readAccessibility: trusted, readLoginStatus: { .notRegistered })
        let monitor = monitor ?? TestQuitService()
        monitor.model = quit
        return UtilityModel(defaults: defaults, quit: quit, scrollService: service, quitMonitor: monitor, foregroundChanges: foreground)
    }

    @MainActor
    func testSettledForegroundChangesRefreshOnlyAnActiveShortcutMonitor() async {
        let suite = "DelayedFocus.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let quit = QuitModel(defaults: defaults, readAccessibility: { true }, readLoginStatus: { .notRegistered })
        let monitor = TestQuitService()
        monitor.model = quit
        let events = PassthroughSubject<NSRunningApplication?, Never>()
        let model = UtilityModel(defaults: defaults, quit: quit, scrollService: TestScrollService(),
                                 quitMonitor: monitor, foregroundChanges: events.eraseToAnyPublisher())
        model.start()
        defer { model.stop() }
        func settle() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        events.send(nil)
        await settle()
        XCTAssertTrue(monitor.foregroundUpdates.isEmpty)
        quit.enabled = true
        events.send(.current)
        await settle()
        XCTAssertEqual(monitor.foregroundUpdates, [.current])
        events.send(nil)
        await settle()
        XCTAssertEqual(monitor.foregroundUpdates, [.current, nil])
        quit.additionalCloseMethods = false
        events.send(.current)
        await settle()
        quit.additionalCloseMethods = true
        events.send(nil)
        model.paused = true
        await settle()
        XCTAssertEqual(monitor.foregroundUpdates.count, 2)
        XCTAssertEqual(monitor.starts, 1)
    }

    /// An app that has come to the front before macOS reports it as launched, or as visible again.
    private final class ArrivingApp: NSRunningApplication, @unchecked Sendable {
        private let state: OSAllocatedUnfairLock<(launched: Bool, hidden: Bool)>
        /// Says whether something still observed the app when it was released. A real one crashes.
        var onRelease: @Sendable (Bool) -> Void = { _ in }
        init(launched: Bool = false, hidden: Bool = false) { state = .init(initialState: (launched, hidden)) }
        deinit { onRelease(observationInfo != nil) }
        override var isFinishedLaunching: Bool { state.withLock { $0.launched } }
        override var isHidden: Bool { state.withLock { $0.hidden } }
        func finishLaunching() {
            willChangeValue(for: \.isFinishedLaunching)
            state.withLock { $0.launched = true }
            didChangeValue(for: \.isFinishedLaunching)
        }
        func unhide() {
            willChangeValue(for: \.isHidden)
            state.withLock { $0.hidden = false }
            didChangeValue(for: \.isHidden)
        }
    }

    @MainActor
    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    @MainActor
    func testFrontAppIsReportedAgainOnceItIsReady() async {
        let monitor = TestQuitService()
        let events = PassthroughSubject<NSRunningApplication?, Never>()
        let model = makeModel(TestScrollService(), monitor: monitor, foreground: events.eraseToAnyPublisher())
        model.start()
        defer { model.stop() }
        model.quit.enabled = true
        let arrivals: [(ArrivingApp, [@MainActor (ArrivingApp) -> Void])] = [
            (ArrivingApp(), [{ $0.finishLaunching() }]),
            (ArrivingApp(launched: true, hidden: true), [{ $0.unhide() }]),
            (ArrivingApp(hidden: true), [{ $0.unhide() }, { $0.finishLaunching() }]),
            (ArrivingApp(hidden: true), [{ $0.finishLaunching() }, { $0.unhide() }]),
            (ArrivingApp(launched: true), []),
        ]
        for (app, steps) in arrivals {
            monitor.foregroundUpdates = []
            events.send(app)
            await settle()
            for step in steps {
                XCTAssertEqual(monitor.foregroundUpdates, [app])
                step(app)
                await settle()
            }
            XCTAssertEqual(monitor.foregroundUpdates, steps.isEmpty ? [app] : [app, app])
        }
    }

    @MainActor
    func testAppThatLeftTheFrontIsNotReportedWhenItIsReady() async {
        let monitor = TestQuitService()
        let events = PassthroughSubject<NSRunningApplication?, Never>()
        let model = makeModel(TestScrollService(), monitor: monitor, foreground: events.eraseToAnyPublisher())
        model.start()
        defer { model.stop() }
        model.quit.enabled = true
        let left = ArrivingApp(), overtaken = ArrivingApp()
        events.send(left)
        events.send(nil)
        await settle()
        monitor.foregroundUpdates = []
        left.finishLaunching()
        await settle()
        XCTAssertTrue(monitor.foregroundUpdates.isEmpty)
        events.send(overtaken)
        await settle()
        events.send(nil)
        overtaken.finishLaunching() // Its report comes after the one about the next app.
        await settle()
        XCTAssertEqual(monitor.foregroundUpdates, [overtaken, nil])
    }

    @MainActor
    func testAppIsNeverReleasedWhileItIsObserved() async {
        let released = OSAllocatedUnfairLock(initialState: [Bool]())
        let events = PassthroughSubject<NSRunningApplication?, Never>()
        let endings: [@MainActor (UtilityModel) -> Void] = [
            { _ in events.send(nil) }, { _ in events.send(ArrivingApp()) }, { $0.stop() },
        ]
        for end in endings {
            released.withLock { $0 = [] }
            let model = makeModel(TestScrollService(), foreground: events.eraseToAnyPublisher())
            model.start()
            do {
                let app = ArrivingApp()
                app.onRelease = { observed in released.withLock { $0.append(observed) } }
                events.send(app)
            }
            await settle()
            XCTAssertEqual(released.withLock { $0 }, [], "The app is in front and still launching")
            end(model)
            await settle()
            XCTAssertEqual(released.withLock { $0 }, [false])
            model.stop()
        }
    }

    @MainActor
    func testRepeatedUntrustedIdleRefreshDoesNotTearDown() async {
        let service = TestScrollService()
        let model = makeModel(service, trusted: { false })
        model.start()
        for _ in 0..<10 { model.refresh() }
        XCTAssertEqual(service.immediateStops, 0)
        model.stop()
    }

    @MainActor
    func testReenablingFailedScrollingMakesOneFreshStartAttempt() async {
        let service = TestScrollService()
        let monitor = TestQuitService()
        monitor.startState = .starting
        let model = makeModel(service, monitor: monitor)
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        XCTAssertEqual(model.status, "Middle scrolling stopped")
        XCTAssertEqual(service.starts, 1)
        model.refresh()
        XCTAssertEqual(service.starts, 1)

        model.scroll.enabled = false
        XCTAssertEqual(model.scroll.status, "Off")
        model.quit.enabled = true
        XCTAssertEqual(monitor.starts, 1)
        XCTAssertEqual(model.status, "Starting…")
        monitor.model?.setMonitoringState(.running)
        XCTAssertEqual(model.status, "Ready")
        model.quit.enabled = false

        service.canStart = true
        model.scroll.enabled = true
        model.refresh()
        XCTAssertEqual(service.starts, 2)
        XCTAssertEqual(model.status, "Ready")
    }

    @MainActor
    func testExplicitRetryIsScopedToFailedMonitoring() async {
        let service = TestScrollService()
        let model = makeModel(service)
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        service.canStart = true
        model.retry()
        XCTAssertEqual(service.starts, 2)
        let stops = service.stops
        model.retry()
        XCTAssertEqual(model.status, "Ready")
        XCTAssertEqual(service.starts, 2)
        XCTAssertEqual(service.stops, stops)
        XCTAssertEqual(service.immediateStops, 0)
    }

    @MainActor
    func testFailureAfterStartupWaitsForRetryAndADisabledDrainCannotReportFailure() async {
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service)
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        service.onFailure?()
        model.refresh()
        XCTAssertEqual(model.status, "Middle scrolling stopped")
        XCTAssertEqual(service.starts, 1)
        model.scroll.enabled = false
        service.onFailure?()
        XCTAssertEqual(model.scroll.status, "Off")
        model.scroll.enabled = true
        XCTAssertEqual(service.starts, 2)
        XCTAssertEqual(model.status, "Ready")
    }

    @MainActor
    func testEnableChecksCurrentTrustAndWaitsForPermissionAndResume() async {
        var trusted = true
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service, trusted: { trusted })
        model.start()
        defer { model.stop() }
        trusted = false
        model.scroll.enabled = true
        XCTAssertEqual(service.starts, 0)
        XCTAssertEqual(model.scroll.status, "Accessibility access needed")
        model.paused = true
        trusted = true
        model.refresh()
        XCTAssertEqual(model.scroll.status, "Paused")
        XCTAssertEqual(service.starts, 0)
        model.paused = false
        XCTAssertEqual(service.starts, 1)
        XCTAssertEqual(model.status, "Ready")
    }

    @MainActor
    func testGlobalPauseStopsPollingAndResumeChecksTrustBeforeEitherMonitorStarts() async throws {
        var trusted = true
        var reads = 0
        var nextPoll: XCTestExpectation?
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service) {
            reads += 1
            nextPoll?.fulfill()
            nextPoll = nil
            return trusted
        }
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        XCTAssertEqual(service.starts, 1)
        model.paused = true
        model.quit.enabled = true
        let atPause = reads
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(reads, atPause)
        model.refresh() // Opening Settings still refreshes permission during pause.
        XCTAssertEqual(reads, atPause + 1)

        trusted = false
        model.paused = false
        XCTAssertEqual(model.quit.monitoringState, .permissionNeeded)
        XCTAssertEqual(model.scroll.status, "Accessibility access needed")
        XCTAssertEqual(service.starts, 1)
        model.quit.enabled = false
        trusted = true
        let polled = expectation(description: "Permission polling resumes")
        nextPoll = polled
        await fulfillment(of: [polled], timeout: 3)
        XCTAssertEqual(service.starts, 2)
    }

    @MainActor
    func testTrustIsCheckedOftenOnlyWhileSomethingIsWaitingForIt() async {
        var trusted = false
        let service = TestScrollService()
        let model = makeModel(service) { trusted }
        model.start()
        defer { model.stop() }
        XCTAssertNil(model.pollInterval)
        model.scroll.enabled = true
        XCTAssertEqual(model.state, .accessNeeded)
        XCTAssertEqual(model.pollInterval, 0.5)
        trusted = true
        model.refresh() // The first start fails, so a retry is waiting.
        XCTAssertEqual(model.state, .scrollStopped)
        XCTAssertEqual(model.pollInterval, 0.5)
        service.canStart = true
        model.retry()
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.pollInterval, 2)
        trusted = false
        model.refresh()
        XCTAssertEqual(model.pollInterval, 0.5)
        model.paused = true
        XCTAssertNil(model.pollInterval)
    }

    @MainActor
    func testResumeWhileSessionIsInactiveWaitsForFreshTrustAtActivation() async throws {
        var trusted = true
        var reads = 0
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service) { reads += 1; return trusted }
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        model.paused = true
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        trusted = false
        let whileInactive = reads
        model.paused = false
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertEqual(reads, whileInactive)
        XCTAssertEqual(service.starts, 1)

        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertFalse(model.sessionSuspended)
        XCTAssertFalse(model.system.accessibilityGranted)
        XCTAssertEqual(model.scroll.status, "Accessibility access needed")
        XCTAssertEqual(service.starts, 1)
    }

    @MainActor
    func testSettingsApplyOnNextPressAndExclusionsUpdateWithoutRestarting() async throws {
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service)
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        let readSettings = try XCTUnwrap(service.readSettings)
        let anchor = ScrollPoint(x: 0, y: 0)
        var gesture = ScrollGesture()
        XCTAssertTrue(gesture.begin(at: anchor, timestamp: 1, settings: readSettings()))
        for speed in [1.2, 1.4, 1.6] {
            model.scroll.sensitivity = speed
            model.refresh()
        }
        model.scroll.deadZone = 20
        model.scroll.reversed = true
        model.scroll.smooth = false
        XCTAssertEqual(gesture.settings, ScrollSettings())
        XCTAssertTrue(gesture.move(to: ScrollPoint(x: 12, y: 0)))
        _ = gesture.release(at: anchor, timestamp: 1.3, targetIsValid: true)
        XCTAssertTrue(gesture.begin(at: anchor, timestamp: 2, settings: readSettings()))
        XCTAssertEqual(gesture.settings, ScrollSettings(sensitivity: 1.6, deadZone: 20, reversed: true, smooth: false))
        XCTAssertFalse(gesture.move(to: ScrollPoint(x: 12, y: 0)))
        XCTAssertTrue(gesture.move(to: ScrollPoint(x: 25, y: 0)))
        XCTAssertLessThan(gesture.velocity.x, 0)

        model.scroll.exclusions = [AppException(bundleID: "example.CAD", name: "CAD")]
        XCTAssertEqual(service.currentExclusions, ["example.cad"])
        model.scroll.exclusions.setExcluded(false, application: AppException(bundleID: "example.cad", name: "CAD"))
        XCTAssertTrue(service.currentExclusions.isEmpty)
        XCTAssertEqual(service.starts, 1)
        XCTAssertEqual(service.stops, 0)
        XCTAssertEqual(service.immediateStops, 0)
    }
    @MainActor
    func testLifecycleIsIdempotentAcrossOverlappingReasonsAndShutdown() async {
        let monitor = TestQuitService()
        let service = TestScrollService()
        service.canStart = true
        var trustChecks = 0
        let model = makeModel(service, monitor: monitor) { trustChecks += 1; return true }
        model.start()
        model.start()
        XCTAssertNil(model.pollInterval)
        XCTAssertEqual(model.observerCount, 8)
        model.quit.enabled = true
        model.scroll.enabled = true
        XCTAssertEqual([monitor.starts, service.starts], [1, 1])
        XCTAssertEqual(model.pollInterval, 2)
        model.setSuspended(.systemSleep, true)
        model.setSuspended(.displaySleep, true)
        model.setSuspended(.inactiveSession, true)
        model.setSuspended(.systemSleep, false)
        model.setSuspended(.displaySleep, false)
        XCTAssertNil(model.pollInterval)
        XCTAssertEqual(model.status, "Session inactive")
        model.paused = true
        let reads = trustChecks
        model.setSuspended(.inactiveSession, false)
        XCTAssertEqual(trustChecks, reads)
        XCTAssertEqual([monitor.stops, service.stops], [1, 1])
        XCTAssertEqual([monitor.starts, service.starts], [1, 1])
        model.paused = false
        XCTAssertEqual(trustChecks, reads + 1)
        XCTAssertEqual([monitor.starts, service.starts], [2, 2])
        model.quit.behavior = .everyWindow
        model.quit.forceQuitEnabled = true
        model.quit.additionalCloseMethods = false
        XCTAssertEqual(monitor.invalidations, 3)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(monitor.invalidations, 5)
        XCTAssertEqual(service.contexts, 2)
        XCTAssertEqual([monitor.starts, service.starts], [2, 2])
        let recovery = service.onRecovery
        recovery?(true)
        XCTAssertEqual(model.status, "Starting…")
        model.stop()
        model.stop()
        recovery?(false)
        XCTAssertNil(model.pollInterval)
        XCTAssertEqual(model.observerCount, 0)
        XCTAssertEqual([monitor.stops, service.immediateStops], [2, 1])
        XCTAssertFalse(model.quit.monitorRunning)
        XCTAssertEqual(model.scroll.status, "Off")
    }

    @MainActor
    func testHealthyMonitorSurvivesFilteringDenialAndScopedRetries() async {
        let monitor = TestQuitService()
        let service = TestScrollService()
        service.filterDenied = true
        let model = makeModel(service, monitor: monitor)
        model.start()
        defer { model.stop() }
        model.quit.enabled = true
        model.scroll.enabled = true
        XCTAssertEqual(model.status, "Middle scrolling needs input access")
        XCTAssertTrue(model.inputAccessNeedsRetry)
        XCTAssertTrue(model.canRetry)
        let staleFailure = service.onFailure
        model.refresh()
        XCTAssertEqual(service.starts, 1)
        service.filterDenied = false
        service.canStart = true
        model.retry()
        staleFailure?()
        XCTAssertEqual(model.status, "Ready")
        XCTAssertEqual([monitor.retries, monitor.starts, service.starts], [0, 1, 2])
        model.quit.setMonitoringState(.unavailable)
        XCTAssertEqual(model.status, "Quit on Close stopped")
        model.retry()
        model.retry()
        XCTAssertEqual([monitor.retries, service.starts, service.stops], [1, 2, 0])
        XCTAssertFalse(model.canRetry)
    }

    @MainActor
    func testDisabledDrainDetachesOnceWhenTrustIsLost() async {
        var trust = true
        let service = TestScrollService()
        service.canStart = true
        let model = makeModel(service) { trust }
        model.start()
        defer { model.stop() }
        model.scroll.enabled = true
        service.tapPresent = true
        model.scroll.enabled = false
        XCTAssertNil(model.pollInterval)
        XCTAssertEqual(service.stops, 1)
        trust = false
        model.refresh()
        model.refresh()
        XCTAssertEqual(service.immediateStops, 1)
    }

    @MainActor
    func testBridgeChecksActualMonitoringButAlwaysCancelsAnActiveQuitAttempt() async throws {
        let monitor = TestQuitService()
        let service = TestScrollService()
        let model = makeModel(service, monitor: monitor)
        model.start()
        defer { model.stop() }
        let event = try XCTUnwrap(CGEvent(source: nil))
        let snapshot = try XCTUnwrap(MiddleScrollWindowSnapshot(window: [
            kCGWindowNumber as String: 10, kCGWindowOwnerPID as String: 42,
            kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1,
            kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 200, height: 200).dictionaryRepresentation
        ], processID: 42, windowID: 10, anchor: ScrollPoint(x: 1, y: 1)))
        service.onAuxiliaryPress?()
        XCTAssertNil(service.onMiddleClickBegan?(event, snapshot))
        model.quit.enabled = true
        model.quit.additionalCloseMethods = false
        service.onAuxiliaryPress?()
        XCTAssertNil(service.onMiddleClickBegan?(event, snapshot))
        model.quit.additionalCloseMethods = true
        service.onAuxiliaryPress?()
        XCTAssertEqual(service.onMiddleClickBegan?(event, snapshot), 1)
        XCTAssertEqual([monitor.aux, monitor.begins], [2, 1])
    }

    @MainActor
    func testLoginWritesOnlyOnExplicitChangesAndRestoresDeniedChoice() async {
        var status = SMAppService.Status.notRegistered
        var writes: [Bool] = []
        var settings = 0
        let system = SystemModel(readAccessibility: { false }, readLoginStatus: { status },
            writeLogin: { enabled in
                writes.append(enabled)
                if writes.count == 3 { throw CocoaError(.fileWriteNoPermission) }
                status = enabled ? .requiresApproval : .notRegistered
            }, openLogin: { settings += 1 })
        system.refreshLoginStatus()
        XCTAssertTrue(writes.isEmpty)
        system.launchAtLogin = true
        XCTAssertEqual(settings, 1)
        XCTAssertTrue(system.loginMessage?.contains("Approve") == true)
        status = .enabled
        system.refreshLoginStatus()
        system.launchAtLogin = false
        system.launchAtLogin = true
        XCTAssertFalse(system.launchAtLogin)
        XCTAssertNotNil(system.loginMessage)
        XCTAssertEqual(writes, [true, false, true])
        XCTAssertEqual(settings, 1)
    }
}
