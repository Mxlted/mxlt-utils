import Foundation
import MxltCore

/// One worker per active session. All Finder, filesystem and eject requests
/// stay off the main actor. A cancelled session cannot start another eject.
actor InstallerMonitor {
    static let queueLabel = "com.mxlted.mxlt-utils.installers"
    /// These requests block, so they get a queue of their own instead of a shared Swift thread.
    private let queue = DispatchSerialQueue(label: queueLabel, qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    struct System: Sendable {
        var access: @Sendable (Bool) -> FinderAccess = { FinderWindows.access(request: $0) }
        var mounted: @Sendable () -> Set<InstallerDisk>? = { InstallerDisk.mounted() }
        var windows: @Sendable () -> FinderWindows? = { FinderWindows.read() }
        var inUse: @Sendable (InstallerDisk) -> Bool = { $0.inUse }
        var eject: @Sendable (InstallerDisk) throws -> Void = { try $0.eject() }
    }

    private let system: System
    private var policies: [InstallerDisk: InstallerEjection] = [:]
    private var finderPID: pid_t?

    init(system: System) { self.system = system }

    var isTracking: Bool { policies.values.contains(where: \.isTracking) }

    func scan(requestAccess: Bool) -> (access: FinderAccess, hasInstallers: Bool) {
        guard !Task.isCancelled else { return (.unavailable, false) }
        let access = system.access(requestAccess)
        guard access == .allowed, !Task.isCancelled, let mounted = system.mounted() else {
            policies = [:]
            return (access == .allowed ? .unavailable : access, false)
        }
        policies = Dictionary(uniqueKeysWithValues: mounted.map { ($0, policies[$0] ?? InstallerEjection()) })
        return (.allowed, !policies.isEmpty)
    }

    enum Event: Equatable {
        case ejected, failed, accessChanged(FinderAccess)
    }

    func poll(now: TimeInterval? = nil) async -> [Event] {
        guard !Task.isCancelled else { return [] }
        var snapshot = system.windows()
        if snapshot == nil {
            // A close can land between the two ID reads. Give Finder one
            // chance to settle without treating a partial list as empty.
            let access = system.access(false)
            guard access == .allowed else {
                resetEvidence()
                return [.accessChanged(access)]
            }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return [] }
            snapshot = system.windows()
        }
        guard let windows = snapshot else {
            resetEvidence()
            return []
        }
        if windows.pid != finderPID {
            resetEvidence()
            finderPID = windows.pid
        }
        let allIDs = Set(windows.volumes.keys)
        let timestamp = now ?? ProcessInfo.processInfo.systemUptime
        var events: [Event] = []
        for disk in policies.keys {
            guard !Task.isCancelled else { break }
            let open = Set(windows.volumes.compactMap { $0.value == disk.mount.path ? $0.key : nil })
            guard policies[disk]?.observe(openIDs: open, allIDs: allIDs,
                                          inUse: system.inUse(disk), now: timestamp) == true else { continue }
            if let result = ejectIfClosed(disk, finderPID: windows.pid) { events.append(result) }
        }
        return events
    }

    private func resetEvidence() {
        policies = policies.mapValues { _ in InstallerEjection() }
    }

    private func ejectIfClosed(_ disk: InstallerDisk, finderPID: pid_t) -> Event? {
        // Check the image inventory again before the final, fresh window read.
        guard !Task.isCancelled, system.mounted()?.contains(disk) == true,
              let windows = system.windows(), windows.pid == finderPID,
              !windows.volumes.values.contains(disk.mount.path),
              !system.inUse(disk), !Task.isCancelled else { return nil }
        do {
            try system.eject(disk)
            return .ejected
        } catch is CancellationError {
            return nil
        } catch {
            // A busy disk stays mounted. Only another observed close can retry.
            return .failed
        }
    }
}
