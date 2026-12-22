import AppKit
import Combine
import MxltCore

@MainActor
final class AutoEjectModel: ObservableObject {
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "eject.enabled")
            reconcile(requestAccess: enabled)
        }
    }
    @Published private(set) var access: FinderAccess?
    private let defaults: UserDefaults
    private let system: SystemModel
    private let checks: InstallerMonitor.System
    private var active = false
    private var worker: InstallerMonitor?
    private var task: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults, system: SystemModel, checks: InstallerMonitor.System = .init()) {
        self.defaults = defaults
        self.system = system
        self.checks = checks
        enabled = defaults.storedFlag("eject.enabled")
    }

    var needsAttention: Bool { access != nil && access != .allowed }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        reconcile(requestAccess: false)
    }

    private func reconcile(requestAccess: Bool) {
        let center = NSWorkspace.shared.notificationCenter
        guard active && enabled else {
            task?.cancel()
            task = nil
            worker = nil
            observers.forEach(center.removeObserver)
            observers.removeAll()
            access = nil
            return
        }
        guard worker == nil else { return }
        worker = InstallerMonitor(system: checks)
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if name == NSWorkspace.didLaunchApplicationNotification || name == NSWorkspace.didTerminateApplicationNotification {
                    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.bundleIdentifier == "com.apple.finder" else { return }
                }
                MainActor.assumeIsolated { self?.scan() }
            })
        }
        scan(requestAccess: requestAccess)
    }

    func scan(requestAccess: Bool = false) {
        guard let worker else { return }
        task?.cancel()
        task = Task { [weak self] in
            let result = await worker.scan(requestAccess: requestAccess)
            guard !Task.isCancelled else { return }
            self?.access = result.access
            // Mount notifications wake us. No Finder polling without an installer.
            guard result.hasInstallers else { return }
            var pause = 0.5
            while !Task.isCancelled {
                let events = await worker.poll()
                // Our own unmount notification may already have started a rescan.
                // Keep the result for this session, never for a later enable.
                guard self?.worker === worker else { return }
                for event in events {
                    switch event {
                    case .ejected: self?.system.record("Ejected an installer disk image.")
                    case .failed: self?.system.record("Couldn’t eject an installer. Try ejecting it in Finder.")
                    case .accessChanged(let access):
                        if !Task.isCancelled { self?.access = access }
                        return
                    }
                }
                pause = InstallerEjection.pause(after: pause, tracking: await worker.isTracking)
                do { try await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause / 5)) } catch { return }
            }
        }
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}
