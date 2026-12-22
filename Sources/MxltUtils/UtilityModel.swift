import AppKit
import Combine
import MxltCore
import SwiftUI

/// Owns desired feature state and shared session transitions. Native services
/// own their taps and drain state. Publishing UI changes never starts a service.
@MainActor
final class UtilityModel: ObservableObject {
    static let shared = UtilityModel()
    let quit: QuitModel
    let scroll: ScrollModel
    let eject: AutoEjectModel
    let system: SystemModel
    @Published private(set) var menuApplication: MenuApplication?
    private let defaults: UserDefaults
    private let foregroundChanges: AnyPublisher<NSRunningApplication?, Never>
    private let quitMonitor: QuitMonitoring
    private let scrollService: MiddleScrollService
    private var quitStarted = false
    private var started = false
    private var applyingSuspension = false
    private enum ScrollMonitoring { case stopped, starting, running, failed }
    @Published private var scrollMonitoring = ScrollMonitoring.stopped
    @Published private var suspension = SessionSuspension()
    private var permissionTimer: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    /// Set while the app in front is still launching or still hidden.
    private var readiness: ForegroundReadiness?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var displayObserver: NSObjectProtocol?
    var sessionSuspended: Bool { suspension.isSuspended }
    var pollInterval: TimeInterval? { permissionTimer?.timeInterval }
    var observerCount: Int { workspaceObservers.count + (displayObserver == nil ? 0 : 1) }

    @Published var paused: Bool {
        didSet {
            guard paused != oldValue else { return }
            defaults.set(paused, forKey: "paused")
            applySession()
        }
    }

    init(defaults: UserDefaults = .standard, quit: QuitModel? = nil,
         scrollService: MiddleScrollService? = nil, quitMonitor: QuitMonitoring? = nil,
         ejectChecks: InstallerMonitor.System = .init(),
         foregroundChanges: AnyPublisher<NSRunningApplication?, Never>? = nil) {
        let preferences = quit ?? QuitModel(defaults: defaults)
        self.defaults = defaults
        self.foregroundChanges = foregroundChanges ?? NSWorkspace.shared.publisher(
            for: \.frontmostApplication, options: [.new]
        ).eraseToAnyPublisher()
        self.quit = preferences
        self.system = preferences.system
        self.scroll = ScrollModel(defaults: defaults)
        self.eject = AutoEjectModel(defaults: defaults, system: preferences.system, checks: ejectChecks)
        self.scrollService = scrollService ?? MiddleScrollService()
        self.quitMonitor = quitMonitor ?? CloseMonitor(model: preferences)
        self.paused = defaults.storedFlag("paused")
    }

    private var suspended: Bool { paused || sessionSuspended }
    private var wantsQuit: Bool { quit.enabled && !quit.needsExceptionReview }
    private var wantsScroll: Bool { scroll.enabled && !scroll.needsExceptionReview }
    var accessNeeded: Bool { !suspended && (wantsQuit || wantsScroll) && !system.accessibilityGranted }
    var inputAccessNeedsRetry: Bool {
        wantsScroll && scrollMonitoring == .failed && scrollService.inputAccessUnavailable
    }
    var scrollNeedsRetry: Bool { canRetry && scrollMonitoring == .failed }
    var canRetry: Bool {
        !suspended && system.accessibilityGranted && (quit.canRetryMonitoring || scrollMonitoring == .failed)
    }
    var quitStatus: String {
        if !quit.enabled { return "Off" }
        if paused { return "Paused" }
        if sessionSuspended { return "Session inactive" }
        if quit.needsExceptionReview { return "Review exceptions" }
        return quit.statusMessage
    }
    enum Status: Equatable {
        case paused, inactive, idle, reviewQuit, reviewScroll, accessNeeded, inputUnavailable
        case bothStopped, quitStopped, scrollStopped, finderAccess, ejectUnavailable, starting, ready

        var message: String {
            switch self {
            case .paused: "Paused"
            case .inactive: "Session inactive"
            case .idle: "Choose a feature to begin"
            case .reviewQuit: "Review Quit on Close exceptions"
            case .reviewScroll: "Review middle scrolling exceptions"
            case .accessNeeded: "Accessibility access needed"
            case .inputUnavailable: "Middle scrolling needs input access"
            case .bothStopped: "Quit on Close and middle scrolling stopped"
            case .quitStopped: "Quit on Close stopped"
            case .scrollStopped: "Middle scrolling stopped"
            case .finderAccess: "Auto-eject needs Finder access"
            case .ejectUnavailable: "Auto-eject unavailable"
            case .starting: "Starting…"
            case .ready: "Ready"
            }
        }
    }

    var status: String { state.message }

    var state: Status {
        if paused { return .paused }
        if sessionSuspended { return .inactive }
        if !quit.enabled && !scroll.enabled && !eject.enabled { return .idle }
        if quit.enabled && quit.needsExceptionReview { return .reviewQuit }
        if scroll.enabled && scroll.needsExceptionReview { return .reviewScroll }
        if accessNeeded { return .accessNeeded }
        if inputAccessNeedsRetry { return .inputUnavailable }
        if quit.canRetryMonitoring && scrollMonitoring == .failed { return .bothStopped }
        if quit.canRetryMonitoring { return .quitStopped }
        if scrollMonitoring == .failed { return .scrollStopped }
        if eject.access == .unavailable { return .ejectUnavailable }
        if eject.needsAttention { return .finderAccess }
        if !started || (wantsQuit && !quit.monitorRunning) || (wantsScroll && scrollMonitoring != .running)
            || (eject.enabled && eject.access == nil) {
            return .starting
        }
        return .ready
    }

    func hasAmbiguousName(_ app: AppException) -> Bool {
        (quit.exclusions + scroll.exclusions).contains { $0.name == app.name && !$0.matches(bundleID: app.bundleID) }
            || NSWorkspace.shared.runningApplications.contains {
                $0.localizedName == app.name && $0.bundleIdentifier.map { !app.matches(bundleID: $0) } == true
            }
    }

    /// Reports the app in front, and once more when it is ready if it isn't yet.
    private func foregroundChanged(_ app: NSRunningApplication?) {
        guard started else { return }
        readiness = ForegroundReadiness(app) { [weak self] app in
            guard self?.readiness?.app == app else { return } // Another app came to the front first.
            self?.foregroundChanged(app)
        }
        let menu = MenuApplication(app)
        if menuApplication != menu { menuApplication = menu }
        if quit.monitorRunning && quit.additionalCloseMethods { quitMonitor.foregroundChanged(app) }
    }

    func start() {
        guard !started else { return }
        started = true
        foregroundChanged(NSWorkspace.shared.frontmostApplication)
        // didActivate can run before frontmostApplication has changed. Share
        // the actual property updates with the menu and keep the exact process.
        foregroundChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] app in self?.foregroundChanged(app) }
            .store(in: &subscriptions)
        for changes in [quit.objectWillChange, scroll.objectWillChange, eject.objectWillChange, system.objectWillChange] {
            changes.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
        system.onPermissionChange = { [weak self] in self?.reconcile() }
        quit.onConfigurationChange = { [weak self] in
            guard let self, !self.applyingSuspension else { return }
            if self.quitStarted && self.wantsQuit {
                self.quitMonitor.invalidateContext()
            } else if self.wantsQuit && !self.suspended {
                self.system.refreshPermission()
            }
            self.reconcile()
        }
        quit.onMonitoringRetry = { [weak self] in
            guard let self, self.quitStarted else { return }
            self.quit.setMonitoringState(.starting)
            self.quitMonitor.retry()
        }
        scroll.onEnabledChange = { [weak self] in
            guard let self else { return }
            if self.wantsScroll && !self.suspended { self.system.refreshPermission() }
            self.reconcile()
        }
        scroll.onExclusionsChange = { [weak self] in
            guard let self, self.scrollMonitoring == .running || self.scrollMonitoring == .starting else { return }
            self.scrollService.updateExclusions(self.scroll.excludedBundleIDs)
        }
        scrollService.onAuxiliaryPress = { [weak self] in
            guard let self, self.quit.monitorRunning else { return }
            self.quitMonitor.cancelForAuxiliaryInput()
        }
        scrollService.onMiddleClickBegan = { [weak self] event, pin in
            guard let self, self.quit.monitorRunning, self.quit.additionalCloseMethods else { return nil }
            return self.quitMonitor.beginInterceptedMiddleClick(event, pin: pin)
        }
        scrollService.onMiddleClickFinished = { [weak self] token, release in
            self?.quitMonitor.finishInterceptedMiddleClick(token, release: release)
        }
        scrollService.onMiddleClickMoved = { [weak self] token, point in
            self?.quitMonitor.moveInterceptedMiddleClick(token, to: point)
        }
        observeSession()
        refresh()
    }

    private func observeSession() {
        let center = NSWorkspace.shared.notificationCenter
        let notifications: [(Notification.Name, SessionSuspension.Reason, Bool)] = [
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false)
        ]
        for (name, reason, value) in notifications {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSuspended(reason, value) }
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                      object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.contextChanged() }
        })
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.contextChanged() }
        }
    }

    private func contextChanged() {
        if quitStarted { quitMonitor.invalidateContext() }
        if scrollMonitoring == .running || scrollMonitoring == .starting { scrollService.cancel() }
    }

    func setSuspended(_ reason: SessionSuspension.Reason, _ value: Bool) {
        let previous = suspended
        suspension.set(reason, suspended: value)
        if suspended != previous { applySession() }
    }

    private func applySession() {
        guard started else { return }
        if !suspended && (wantsQuit || wantsScroll) { system.refreshPermission() }
        reconcile()
    }

    func refresh() {
        system.refreshPermission()
        system.refreshLoginStatus()
        if eject.needsAttention { eject.scan() }
        reconcile()
    }

    func retry() {
        guard started, canRetry else { return }
        let retryScroll = scrollMonitoring == .failed
        quit.retryMonitoring() // One fresh shared trust read, even for a scroll-only retry.
        if retryScroll && scrollMonitoring == .failed { scrollMonitoring = .stopped }
        reconcile()
    }

    /// Check often while access or a retry is needed, so the app reacts as soon as System Settings
    /// does. Once everything runs this is only a backstop: scrolling watches its own taps.
    private func updatePolling() {
        let needed = started && !suspended && (wantsQuit || wantsScroll)
        let interval: TimeInterval? = !needed ? nil : accessNeeded || canRetry ? 0.5 : 2
        guard interval != pollInterval else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.system.refreshPermission()
                self?.updatePolling() // A monitor can fail without any other change.
            }
        }
        timer.tolerance = interval / 10
        permissionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func reconcile() {
        guard started else { return }
        defer { updatePolling() }
        eject.setActive(!suspended)
        if quit.suspended != suspended {
            applyingSuspension = true
            quit.suspended = suspended
            applyingSuspension = false
        }
        let runQuit = quit.effectiveEnabled && system.accessibilityGranted
        if runQuit && !quitStarted {
            quitStarted = true
            quit.setMonitoringState(.starting)
            quitMonitor.start()
        } else if !runQuit {
            if quitStarted { quitStarted = false; quitMonitor.stop() }
            quit.setMonitoringState(quit.effectiveEnabled && !system.accessibilityGranted ? .permissionNeeded : .paused)
        }
        reconcileScrolling()
    }

    private var scrollSession: UInt64 = 0
    private func reconcileScrolling() {
        guard wantsScroll, !suspended, system.accessibilityGranted else {
            let active = scrollMonitoring == .running || scrollMonitoring == .starting
            if scrollMonitoring != .stopped {
                scrollSession &+= 1
                scrollMonitoring = .stopped
            }
            if !system.accessibilityGranted && (active || scrollService.hasTap) {
                scrollService.stopImmediately()
            } else if active { scrollService.stop() }
            if !scroll.enabled { setScrollStatus("Off") }
            else if paused { setScrollStatus("Paused") }
            else if sessionSuspended { setScrollStatus("Session inactive") }
            else if scroll.needsExceptionReview { setScrollStatus("Review exceptions") }
            else { setScrollStatus("Accessibility access needed") }
            return
        }
        guard scrollMonitoring == .stopped else { return }
        scrollSession &+= 1
        let token = scrollSession
        scrollService.onFailure = { [weak self] in
            guard let self, self.scrollSession == token, self.started, self.scrollMonitoring != .failed else { return }
            self.system.refreshPermission()
            guard self.scrollSession == token else { return }
            self.scrollFailed()
        }
        scrollService.onRecovery = { [weak self] starting in
            guard let self, self.scrollSession == token, self.started, self.scrollMonitoring != .failed else { return }
            self.scrollMonitoring = starting ? .starting : .running
            self.setScrollStatus(starting ? "Starting…" : "Ready — hold the mouse wheel")
        }
        scrollMonitoring = .starting
        setScrollStatus("Starting…")
        let running = scrollService.start(readSettings: { [scroll] in scroll.settings }, exclusions: scroll.excludedBundleIDs)
        guard token == scrollSession, scrollMonitoring == .starting else { return }
        if running {
            scrollMonitoring = .running
            setScrollStatus("Ready — hold the mouse wheel")
        } else { scrollFailed() }
    }

    private func scrollFailed() {
        scrollMonitoring = .failed
        let detail = inputAccessNeedsRetry ? "Input access unavailable" : "Monitoring stopped"
        setScrollStatus(detail)
        system.record(inputAccessNeedsRetry
            ? "Middle scrolling needs input access. Restore Accessibility access, then retry monitoring."
            : "Middle scrolling stopped. Retry monitoring in Settings.")
    }

    private func setScrollStatus(_ value: String) { if scroll.status != value { scroll.status = value } }

    func stop() {
        guard started else { return }
        started = false
        eject.setActive(false)
        scrollSession &+= 1
        if quitStarted { quitMonitor.stop(); quitStarted = false }
        if scrollMonitoring != .stopped || scrollService.hasTap { scrollService.stopImmediately() }
        scrollMonitoring = .stopped
        quit.setMonitoringState(.paused)
        setScrollStatus("Off")
        system.onPermissionChange = nil
        quit.onConfigurationChange = nil
        quit.onMonitoringRetry = nil
        scroll.onEnabledChange = nil
        scroll.onExclusionsChange = nil
        scrollService.onRecovery = nil
        scrollService.onFailure = nil
        scrollService.onAuxiliaryPress = nil
        scrollService.onMiddleClickBegan = nil
        scrollService.onMiddleClickFinished = nil
        scrollService.onMiddleClickMoved = nil
        updatePolling()
        subscriptions.removeAll()
        readiness = nil
        menuApplication = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
    }
}
