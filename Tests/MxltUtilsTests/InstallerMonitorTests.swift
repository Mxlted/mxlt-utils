import AppKit
import XCTest
import os
@testable import MxltUtils

final class InstallerMonitorTests: XCTestCase, @unchecked Sendable {
    private let disk = InstallerDisk(mount: .init(path: "/Volumes/Example", device: "/dev/disk9s1"),
                                     mediaID: 10, kind: .application)
    private let empty = FinderWindows(pid: 42, volumes: [:])

    private struct Fixture: Sendable {
        var mounted: Set<InstallerDisk> = []
        var windows: FinderWindows?
        var access = FinderAccess.allowed
        var requests: [Bool] = []
        var scans = 0
        var reads = 0
        var failures = false
        var attempts: [InstallerDisk] = []
    }

    private let fixture = OSAllocatedUnfairLock(initialState: Fixture())

    private var checks: InstallerMonitor.System {
        InstallerMonitor.System(
            access: { [fixture] request in
                fixture.withLock { $0.requests.append(request); return $0.access }
            },
            mounted: { [fixture] in fixture.withLock { $0.scans += 1; return $0.mounted } },
            windows: { [fixture] in fixture.withLock { $0.reads += 1; return $0.windows } },
            inUse: { _ in false },
            eject: { [fixture] disk in
                let fail = fixture.withLock { $0.attempts.append(disk); return $0.failures }
                if fail { throw CocoaError(.fileWriteUnknown) }
            }
        )
    }

    func testTracksTwoInstallersIndependentlyAndAttemptsOnceOnFailure() async {
        let other = InstallerDisk(mount: .init(path: "/Volumes/Example 1", device: "/dev/disk10s1"),
                                  mediaID: 11, kind: .package)
        let monitor = InstallerMonitor(system: checks)
        fixture.withLock {
            $0.mounted = [disk, other]
            $0.windows = FinderWindows(pid: 42, volumes: [1: disk.mount.path, 2: other.mount.path])
        }
        _ = await monitor.scan(requestAccess: false)
        _ = await monitor.poll(now: 0)
        fixture.withLock {
            $0.windows = FinderWindows(pid: 42, volumes: [2: other.mount.path])
            $0.failures = true
        }
        _ = await monitor.poll(now: 1)
        let events = await monitor.poll(now: 2)
        XCTAssertEqual(events, [.failed])
        fixture.withLock { $0.windows = empty; $0.failures = false }
        _ = await monitor.poll(now: 3)
        let final = await monitor.poll(now: 4)
        XCTAssertEqual(final, [.ejected])
        XCTAssertEqual(fixture.withLock { $0.attempts }, [disk, other])
    }

    func testBlockingRequestsRunOnTheirOwnQueue() async {
        fixture.withLock { $0.mounted = [disk]; $0.windows = FinderWindows(pid: 42, volumes: [1: disk.mount.path]) }
        let labels = OSAllocatedUnfairLock(initialState: Set<String>())
        let note: @Sendable () -> Void = {
            let label = String(cString: __dispatch_queue_get_label(nil))
            labels.withLock { _ = $0.insert(label) }
        }
        var system = checks
        system.mounted = { [mounted = checks.mounted] in note(); return mounted() }
        system.windows = { [windows = checks.windows] in note(); return windows() }
        let monitor = InstallerMonitor(system: system)
        _ = await monitor.scan(requestAccess: false)
        _ = await monitor.poll(now: 0)
        let tracking = await monitor.isTracking
        XCTAssertTrue(tracking)
        XCTAssertEqual(labels.withLock { $0 }, [InstallerMonitor.queueLabel])
    }

    func testFailedReadFinderRelaunchAndPermissionLossDiscardClose() async {
        let monitor = InstallerMonitor(system: checks)
        fixture.withLock { $0.mounted = [disk] }
        _ = await monitor.scan(requestAccess: false)
        for change in ["unreadable", "relaunch", "permission"] {
            fixture.withLock {
                $0.windows = FinderWindows(pid: 42, volumes: [1: disk.mount.path])
            }
            _ = await monitor.poll(now: 0)
            fixture.withLock { $0.windows = empty }
            _ = await monitor.poll(now: 1)
            fixture.withLock {
                $0.windows = change == "relaunch" ? FinderWindows(pid: 43, volumes: [:]) : nil
                if change == "permission" { $0.access = .denied }
            }
            let events = await monitor.poll(now: 2)
            XCTAssertEqual(events, change == "permission" ? [.accessChanged(.denied)] : [])
            fixture.withLock { $0.windows = empty; $0.access = .allowed }
            _ = await monitor.poll(now: 3)
            _ = await monitor.poll(now: 4)
        }
        XCTAssertTrue(fixture.withLock { $0.attempts.isEmpty })
    }

    func testRechecksIdentityAndWindowsRightBeforeEject() async {
        for change in ["remount", "reopened", "busy", "unreadable"] {
            let open = FinderWindows(pid: 42, volumes: [1: disk.mount.path])
            fixture.withLock { $0 = Fixture(mounted: [disk], windows: open) }
            var system = checks
            system.windows = { [fixture, empty] in
                let read = fixture.withLock { $0.reads += 1; return $0.reads }
                if read == 1 { return open }
                if read == 4, change == "reopened" { return open }
                if read == 4, change == "unreadable" { return nil }
                return empty
            }
            system.inUse = { [fixture] _ in change == "busy" && fixture.withLock { $0.reads == 4 } }
            let monitor = InstallerMonitor(system: system)
            _ = await monitor.scan(requestAccess: false)
            _ = await monitor.poll(now: 0)
            _ = await monitor.poll(now: 1)
            if change == "remount" {
                fixture.withLock { $0.mounted = [InstallerDisk(mount: disk.mount, mediaID: 22, kind: disk.kind)] }
            }
            _ = await monitor.poll(now: 2)
            XCTAssertTrue(fixture.withLock { $0.attempts.isEmpty }, change)
        }
    }

    func testOneInconsistentFinderReadIsRetriedBeforeStartingConfirmation() async {
        fixture.withLock { $0.mounted = [disk] }
        var system = checks
        system.windows = { [fixture, disk, empty] in
            let read = fixture.withLock { $0.reads += 1; return $0.reads }
            if read == 1 { return FinderWindows(pid: empty.pid, volumes: [1: disk.mount.path]) }
            return read == 2 ? nil : empty
        }
        let monitor = InstallerMonitor(system: system)
        _ = await monitor.scan(requestAccess: false)
        _ = await monitor.poll(now: 0)
        _ = await monitor.poll(now: 1)
        XCTAssertTrue(fixture.withLock { $0.attempts.isEmpty })
        let final = await monitor.poll(now: 2)
        XCTAssertEqual(final, [.ejected])
    }

    func testCancellationDuringFinalVerificationStopsEjection() async {
        fixture.withLock {
            $0.mounted = [disk]
            $0.windows = FinderWindows(pid: 42, volumes: [1: disk.mount.path])
        }
        var system = checks
        system.mounted = { [fixture] in
            let state = fixture.withLock { $0.scans += 1; return $0 }
            if state.scans == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            return state.mounted
        }
        let monitor = InstallerMonitor(system: system)
        _ = await monitor.scan(requestAccess: false)
        _ = await monitor.poll(now: 0)
        fixture.withLock { $0.windows = empty }
        _ = await monitor.poll(now: 1)
        let result = await Task { await monitor.poll(now: 2) }.value
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(fixture.withLock { $0.scans }, 2)
        XCTAssertTrue(fixture.withLock { $0.attempts.isEmpty })
    }

    @MainActor
    func testConsentPauseAndRecoveryAreIndependentOfInputMonitoring() async throws {
        let name = "InstallerMonitoring.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("true", forKey: "eject.enabled")
        let quit = QuitModel(defaults: defaults, readAccessibility: { false }, readLoginStatus: { .notRegistered })
        let model = UtilityModel(defaults: defaults, quit: quit, ejectChecks: checks)
        model.start()
        defer { model.stop() }
        func waitFor(_ status: UtilityModel.Status) async throws {
            for _ in 0..<100 where model.state != status { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(model.state, status)
        }
        XCTAssertFalse(model.eject.enabled)
        XCTAssertEqual(model.state, .idle)
        fixture.withLock { $0.access = .denied }
        model.eject.enabled = true
        try await waitFor(.finderAccess)
        XCTAssertEqual(fixture.withLock { $0.requests }, [true])
        XCTAssertEqual(fixture.withLock { $0.scans }, 0)
        XCTAssertFalse(model.accessNeeded)
        XCTAssertNil(model.pollInterval)
        fixture.withLock { $0.access = .allowed }
        model.refresh()
        try await waitFor(.ready)
        XCTAssertNil(model.pollInterval)
        XCTAssertEqual(fixture.withLock { $0.reads }, 0)
        model.paused = true
        XCTAssertNil(model.eject.access)
        XCTAssertTrue(defaults.storedFlag("eject.enabled"))
        model.setSuspended(.systemSleep, true)
        model.paused = false
        XCTAssertEqual(model.state, .inactive)
        model.setSuspended(.systemSleep, false)
        try await waitFor(.ready)
        XCTAssertEqual(fixture.withLock { $0.requests }, [true, false, false])
        model.eject.enabled = false
        XCTAssertNil(model.eject.access)
        XCTAssertEqual(model.state, .idle)
        XCTAssertFalse(defaults.storedFlag("eject.enabled"))
        model.eject.scan(requestAccess: true)
        XCTAssertEqual(fixture.withLock { $0.scans }, 2)
    }
}
