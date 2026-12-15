// Adapted from CallQuits. Copyright (c) 2026 CallQuits contributors (MIT).
import AppKit
import ApplicationServices
#if canImport(CallQuitsCore)
import CallQuitsCore
#endif
import ServiceManagement
import SwiftUI

enum MonitoringState: Equatable {
    case permissionNeeded, paused, starting, running, unavailable

    var message: String {
        switch self {
        case .permissionNeeded: "Accessibility access needed"
        case .paused: "Paused"
        case .starting: "Starting…"
        case .running: "Ready for your next close"
        case .unavailable: "Couldn’t start click monitoring"
        }
    }
}

@MainActor
final class QuitModel: ObservableObject {
    let system: SystemModel

    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "quit.enabled")
            onConfigurationChange?()
        }
    }
    /// Global pause/session suspension is transient and never rewrites the feature preference.
    @Published var suspended = false {
        didSet {
            guard suspended != oldValue else { return }
            onConfigurationChange?()
        }
    }
    var effectiveEnabled: Bool { enabled && !suspended && !needsExceptionReview }

    @Published var behavior: CloseBehavior {
        didSet {
            guard behavior != oldValue else { return }
            defaults.set(behavior == .everyWindow, forKey: "quit.quitOnAnyWindow")
            onConfigurationChange?()
        }
    }
    @Published var forceQuitEnabled: Bool {
        didSet {
            guard forceQuitEnabled != oldValue else { return }
            defaults.set(forceQuitEnabled, forKey: "quit.forceQuitEnabled")
            onConfigurationChange?()
        }
    }
    @Published var additionalCloseMethods: Bool {
        didSet {
            guard additionalCloseMethods != oldValue else { return }
            defaults.set(additionalCloseMethods, forKey: "quit.additionalCloseMethods")
            onConfigurationChange?()
        }
    }
    @Published private(set) var needsExceptionReview: Bool

    func confirmExceptions() {
        guard needsExceptionReview,
              SavedExceptions.recover(exclusions, defaults: defaults, key: "quit.excludedApplications") else { return }
        needsExceptionReview = false
        onConfigurationChange?()
    }

    @Published var exclusions: [AppException] {
        didSet {
            guard !needsExceptionReview, exclusions != oldValue else { return }
            if let data = try? JSONEncoder().encode(exclusions) {
                defaults.set(data, forKey: "quit.excludedApplications")
            }
            onConfigurationChange?()
        }
    }
    @Published private(set) var monitoringState: MonitoringState = .paused
    var monitorRunning: Bool { monitoringState == .running }
    var statusMessage: String { monitoringState.message }
    var canRetryMonitoring: Bool { effectiveEnabled && system.accessibilityGranted && monitoringState == .unavailable }
    var onConfigurationChange: (() -> Void)?
    var onMonitoringRetry: (() -> Void)?
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard,
         readAccessibility: @escaping () -> Bool = { AXIsProcessTrusted() },
         readLoginStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status }) {
        self.defaults = defaults
        system = SystemModel(readAccessibility: readAccessibility, readLoginStatus: readLoginStatus)
        enabled = defaults.storedFlag("quit.enabled")
        behavior = defaults.storedFlag("quit.quitOnAnyWindow") ? .everyWindow : .lastWindow
        forceQuitEnabled = defaults.storedFlag("quit.forceQuitEnabled")
        additionalCloseMethods = defaults.storedFlag("quit.additionalCloseMethods", absent: true)
        let saved = SavedExceptions(defaults, key: "quit.excludedApplications", initial: Self.defaultExceptions)
        exclusions = saved.rows
        needsExceptionReview = saved.needsReview
    }

    static let defaultExceptions = [
        AppException(bundleID: "com.apple.Music", name: "Music"),
        AppException(bundleID: "com.spotify.client", name: "Spotify"),
        AppException(bundleID: "com.apple.mail", name: "Mail"),
        AppException(bundleID: "com.apple.MobileSMS", name: "Messages"),
        AppException(bundleID: "com.apple.FaceTime", name: "FaceTime"),
        AppException(bundleID: "com.apple.Terminal", name: "Terminal"),
        AppException(bundleID: "com.googlecode.iterm2", name: "iTerm")
    ]

    func retryMonitoring() {
        system.refreshPermission()
        guard canRetryMonitoring else { return }
        onMonitoringRetry?()
    }

    func setMonitoringState(_ state: MonitoringState) {
        guard monitoringState != state else { return }
        monitoringState = state
        switch state {
        case .running: system.record("Click monitoring is ready.")
        case .unavailable: system.record("Click monitoring is unavailable. Retry monitoring in Settings.")
        case .paused: system.record("Click monitoring is paused.")
        case .starting, .permissionNeeded: break // The permission transition already has an Activity entry.
        }
    }

    func isExcluded(_ bundleID: String) -> Bool {
        exclusions.contains(bundleID: bundleID)
    }

    func addException() {
        let chosen = AppException.choose(title: "Keep an application running",
                                         message: "Quit on Close will leave this app running.", prompt: "Add exception")
        exclusions.addApplications(chosen)
    }
}
