import AppKit
import ApplicationServices
import Combine
import MxltCore
import SwiftUI

@MainActor
final class ScrollModel: ObservableObject {
    private let defaults: UserDefaults
    var onEnabledChange: (() -> Void)?
    var onExclusionsChange: (() -> Void)?
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "scroll.enabled")
            onEnabledChange?()
        }
    }
    @Published var sensitivity: Double {
        didSet {
            let value = ScrollSettings(sensitivity: sensitivity).sensitivity
            if sensitivity != value { sensitivity = value }
            defaults.set(value, forKey: "scroll.sensitivity")
        }
    }
    @Published var deadZone: Double {
        didSet {
            let value = ScrollSettings(deadZone: deadZone).deadZone
            if deadZone != value { deadZone = value }
            defaults.set(value, forKey: "scroll.deadZone")
        }
    }
    @Published var reversed: Bool { didSet { defaults.set(reversed, forKey: "scroll.reversed") } }
    @Published var smooth: Bool { didSet { defaults.set(smooth, forKey: "scroll.smooth") } }
    @Published private(set) var needsExceptionReview: Bool

    func confirmExceptions() {
        guard needsExceptionReview,
              SavedExceptions.recover(exclusions, defaults: defaults, key: "scroll.exclusions") else { return }
        needsExceptionReview = false
        onEnabledChange?()
    }

    @Published var exclusions: [AppException] {
        didSet {
            guard !needsExceptionReview, exclusions != oldValue else { return }
            if let data = try? JSONEncoder().encode(exclusions) { defaults.set(data, forKey: "scroll.exclusions") }
            onExclusionsChange?()
        }
    }
    var excludedBundleIDs: Set<String> { Set(exclusions.map { $0.bundleID.lowercased() }) }
    @Published var status = "Off"
    var settings: ScrollSettings {
        ScrollSettings(sensitivity: sensitivity, deadZone: deadZone, reversed: reversed,
                       smooth: smooth)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["scroll.sensitivity": 1.0, "scroll.deadZone": 8.0,
                                     "scroll.smooth": true])
        enabled = defaults.storedFlag("scroll.enabled")
        let savedSettings = ScrollSettings(sensitivity: defaults.double(forKey: "scroll.sensitivity"),
                                           deadZone: defaults.double(forKey: "scroll.deadZone"),
                                           reversed: defaults.storedFlag("scroll.reversed"))
        sensitivity = savedSettings.sensitivity
        deadZone = savedSettings.deadZone
        reversed = savedSettings.reversed
        smooth = defaults.storedFlag("scroll.smooth")
        if defaults.double(forKey: "scroll.sensitivity") != savedSettings.sensitivity {
            defaults.set(savedSettings.sensitivity, forKey: "scroll.sensitivity")
        }
        if defaults.double(forKey: "scroll.deadZone") != savedSettings.deadZone {
            defaults.set(savedSettings.deadZone, forKey: "scroll.deadZone")
        }
        let saved = SavedExceptions(defaults, key: "scroll.exclusions", initial: [
            AppException(bundleID: "org.blenderfoundation.blender", name: "Blender")
        ])
        exclusions = saved.rows
        needsExceptionReview = saved.needsReview
    }

    func addException() {
        let chosen = AppException.choose(title: "Keep middle-drag unchanged",
                                         message: "Middle scrolling will leave these apps alone.")
        exclusions.addApplications(chosen)
    }
}

@MainActor
final class UtilityModel: ObservableObject {
    static let shared = UtilityModel()
    let quit: QuitModel
    let scroll: ScrollModel
    @Published private(set) var menuApplication: MenuApplication?
    private let defaults: UserDefaults
    @Published var paused: Bool {
        didSet {
            guard paused != oldValue else { return }
            defaults.set(paused, forKey: "paused")
            if started, !paused, !sessionSuspended, quit.enabled || scroll.enabled {
                quit.refreshPermission()
            }
            reconcile()
        }
    }
    @Published private var suspension = SessionSuspension()
    var sessionSuspended: Bool { suspension.isSuspended }
    private lazy var quitMonitor = CloseMonitor(model: quit)
    private let scrollService: MiddleScrollService
    private var quitStarted = false
    private enum ScrollMonitoring { case stopped, running, failed }
    private var scrollMonitoring = ScrollMonitoring.stopped
    private var permissionTimer: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var updateQueued = false
    private var started = false

    init(defaults: UserDefaults = .standard, quit: QuitModel? = nil, scrollService: MiddleScrollService? = nil) {
        self.defaults = defaults
        self.quit = quit ?? QuitModel(defaults: defaults)
        self.scroll = ScrollModel(defaults: defaults)
        self.scrollService = scrollService ?? MiddleScrollService()
        self.paused = defaults.bool(forKey: "paused")
    }

    var inputAccessNeedsRetry: Bool { scroll.enabled && scrollMonitoring == .failed && scrollService.inputAccessUnavailable }
    private var scrollFailureStatus: String {
        inputAccessNeedsRetry ? "Input access unavailable — retry" : "Monitoring unavailable — retry"
    }

    var status: String {
        if paused { return "Paused" }
        if sessionSuspended { return "Session inactive" }
        if !quit.enabled && !scroll.enabled { return "Choose a feature to begin" }
        if quit.enabled && quit.needsExceptionReview { return "Review Quit on Close exceptions" }
        if scroll.enabled && scroll.needsExceptionReview { return "Review middle scrolling exceptions" }
        if !quit.accessibilityGranted { return "Accessibility access needed" }
        if (quit.enabled && quit.monitoringState == .unavailable) || (scroll.enabled && scrollMonitoring == .failed) {
            return "Some features need attention"
        }
        return "Ready"
    }

    func start() {
        guard !started else { return }; started = true
        NSWorkspace.shared.publisher(for: \.frontmostApplication, options: [.initial, .new])
            .receive(on: DispatchQueue.main)
            .map { MenuApplication($0) }
            .removeDuplicates()
            .sink { [weak self] in self?.menuApplication = $0 }
            .store(in: &subscriptions)
        quit.objectWillChange.sink { [weak self] _ in self?.queueUpdate() }.store(in: &subscriptions)
        scroll.objectWillChange.sink { [weak self] _ in self?.queueUpdate() }.store(in: &subscriptions)
        // Observe both edges even when SwiftUI coalesces an off/on pair into one update.
        scroll.onEnabledChange = { [weak self] in
            guard let self else { return }
            if self.scrollMonitoring == .failed { self.scrollMonitoring = .stopped }
            if self.scroll.enabled { self.quit.refreshPermission() }
            self.reconcile()
        }
        scroll.onExclusionsChange = { [weak self] in
            guard let self, self.scrollMonitoring == .running else { return }
            self.scrollService.updateExclusions(self.scroll.excludedBundleIDs)
        }
        scrollService.onAuxiliaryPress = { [weak self] in self?.quitMonitor.cancelForAuxiliaryInput() }
        scrollService.onMiddleClickBegan = { [weak self] in self?.quitMonitor.beginInterceptedMiddleClick($0, pin: $1) }
        scrollService.onMiddleClickFinished = { [weak self] token, release in
            self?.quitMonitor.finishInterceptedMiddleClick(token, release: release)
        }
        scrollService.onMiddleClickMoved = { [weak self] token, point in
            self?.quitMonitor.moveInterceptedMiddleClick(token, to: point)
        }
        scrollService.onFailure = { [weak self] in
            guard let self else { return }
            self.quit.refreshPermission()
            self.scrollMonitoring = .stopped
            guard self.scroll.enabled, !self.paused, !self.sessionSuspended else { self.reconcile(); return }
            guard self.quit.accessibilityGranted else { self.reconcile(); return }
            self.scrollMonitoring = .failed
            self.setScrollStatus(self.scrollFailureStatus)
            if self.inputAccessNeedsRetry {
                self.quit.record("Middle scrolling stopped because input access is unavailable. Restore Accessibility access, then retry monitoring.")
            } else { self.quit.record("Middle scrolling stopped. Retry monitoring in Settings.") }
        }
        let center = NSWorkspace.shared.notificationCenter
        let suspensionNotifications: [(Notification.Name, SessionSuspension.Reason, Bool)] = [
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false)
        ]
        for (name, reason, suspended) in suspensionNotifications {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.suspension.set(reason, suspended: suspended)
                    if suspended { self.reconcile() } else { self.refresh() }
                }
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollService.cancel() }
        })
        refresh()
    }

    private func queueUpdate() {
        guard !updateQueued else { return }; updateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; self.updateQueued = false
            self.objectWillChange.send(); self.reconcile()
        }
    }

    func refresh() {
        quit.refreshPermission(); quit.refreshLoginStatus(); reconcile()
    }

    func retry() {
        if scrollMonitoring == .failed { scrollMonitoring = .stopped }
        quit.retryMonitoring()
        reconcile()
    }

    private func reconcile() {
        guard started else { return }
        let suspended = paused || sessionSuspended
        let shouldPoll = !suspended && (quit.enabled || scroll.enabled)
        if shouldPoll && permissionTimer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.quit.refreshPermission(); self?.reconcile() }
            }
            timer.tolerance = 0.05
            permissionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if !shouldPoll {
            permissionTimer?.invalidate(); permissionTimer = nil
        }
        if quit.suspended != suspended { quit.suspended = suspended }
        let runQuit = quit.effectiveEnabled && quit.accessibilityGranted
        if runQuit && !quitStarted { quitStarted = true; quitMonitor.start() }
        if !runQuit && quitStarted { quitMonitor.stop(); quitStarted = false }
        if !runQuit {
            quit.setMonitoringState(quit.effectiveEnabled && !quit.accessibilityGranted ? .permissionNeeded : .paused)
        }
        reconcileScrolling(suspended: suspended)
    }

    private func reconcileScrolling(suspended: Bool) {
        guard scroll.enabled, !scroll.needsExceptionReview, !suspended, quit.accessibilityGranted else {
            if !quit.accessibilityGranted {
                // A stopped service may still be draining an intercepted release.
                scrollService.stopImmediately()
                scrollMonitoring = .stopped
            } else if scrollMonitoring == .running {
                scrollService.stop()
                scrollMonitoring = .stopped
            }
            setScrollStatus(!scroll.enabled ? "Off" : scroll.needsExceptionReview ? "Review exceptions" : suspended ? "Paused" : "Accessibility access needed")
            return
        }
        if scrollMonitoring == .stopped {
            let running = scrollService.start(readSettings: { [scroll] in scroll.settings }, exclusions: scroll.excludedBundleIDs)
            scrollMonitoring = running ? .running : .failed
        }
        setScrollStatus(scrollMonitoring == .running ? "Ready — hold the mouse wheel" : scrollFailureStatus)
    }
    private func setScrollStatus(_ value: String) { if scroll.status != value { scroll.status = value } }

    func stop() {
        started = false
        quitMonitor.stop(); quitStarted = false
        scrollService.stopImmediately(); scrollMonitoring = .stopped
        scroll.onEnabledChange = nil
        scroll.onExclusionsChange = nil
        permissionTimer?.invalidate(); permissionTimer = nil
        subscriptions.removeAll()
        menuApplication = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; workspaceObservers.removeAll()
    }
}
