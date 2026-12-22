// Adapted from CallQuits. Copyright (c) 2026 CallQuits contributors (MIT).
import AppKit
import ApplicationServices
#if canImport(CallQuitsCore)
import CallQuitsCore
#endif

/// Keep cancellation routing and subscription in sync. Secondary and auxiliary mouse presses
/// supersede a pending close just like typing. Only button 2 can begin native tab proof.
enum CloseMonitorInput {
    private static let interruptions: [CGEventType] = [.keyDown, .rightMouseDown, .otherMouseDown]
    static let eventMask = ([CGEventType.leftMouseDown, .leftMouseUp, .leftMouseDragged,
                            .otherMouseUp, .otherMouseDragged] + interruptions)
        .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    static let localMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]

    static func interrupts(_ type: CGEventType) -> Bool { interruptions.contains(type) }

    static func pointerButton(_ type: CGEventType, event: CGEvent) -> Int? {
        switch type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged: return 0
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return event.getIntegerValueField(.mouseEventButtonNumber) == 2 ? 2 : nil
        default: return nil
        }
    }

    // Shared with the middle-scroll integration. Replayed input is never new close intent.
    static let syntheticEventMarker: Int64 = 0x4D584C54
    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
    }
    static func shouldIgnore(_ type: CGEventType, event: CGEvent) -> Bool {
        type != .tapDisabledByTimeout && type != .tapDisabledByUserInput && isSynthetic(event)
    }
}

/// Observes clicks; never swallows, rewrites, or synthesizes a user's input.
@MainActor
protocol QuitMonitoring: AnyObject {
    func start()
    func stop()
    func retry()
    func invalidateContext()
    func foregroundChanged(_ app: NSRunningApplication?)
    func cancelForAuxiliaryInput()
    func beginInterceptedMiddleClick(_ event: CGEvent, pin: MiddleScrollWindowSnapshot?) -> UInt64?
    func finishInterceptedMiddleClick(_ token: UInt64, release: CGEvent?)
    func moveInterceptedMiddleClick(_ token: UInt64, to point: CGPoint)
}

@MainActor
final class CloseMonitor: QuitMonitoring {
    private let model: QuitModel
    private let worker: CloseWorker
    private let timing: InputTiming
    private let terminate: (NSRunningApplication, Bool) -> Bool
    private let readPID: (NSRunningApplication) -> pid_t
    private let applicationForPID: (pid_t) -> NSRunningApplication?
    private let frontmost: () -> NSRunningApplication?
    private let eligibility: ((NSRunningApplication) -> Bool)?
    private var eventMonitor: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var localMonitor: Any?
    private var started = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private(set) var generation: UInt64 = 0
    private struct Attempt {
        enum Phase { case pressed, released, verified, awaitingHide }
        let identity: EventIdentity
        let application: NSRunningApplication
        var visibility: CloseApplicationVisibility
        let hostedPanel: HostedPanelEventIdentity?
        let button: Int?
        let intercepted: Bool
        var gesture: CloseGesture?
        var deadline: TimeInterval
        var phase: Phase = .pressed
        var awaitingHide: (() -> Void)?
        var observation: (any CloseObservation)?

        init(_ identity: EventIdentity, app: NSRunningApplication, deadline: TimeInterval,
             hostedPanel: HostedPanelEventIdentity? = nil, button: Int? = nil,
             intercepted: Bool = false, gesture: CloseGesture? = nil) {
            self.identity = identity
            application = app
            visibility = CloseApplicationVisibility(identity: identity, bundleIdentifier: app.bundleIdentifier)
            self.hostedPanel = hostedPanel
            self.button = button
            self.intercepted = intercepted
            self.gesture = gesture
            self.deadline = deadline
        }
    }
    private var attempt: Attempt?
    var hasPendingAttempt: Bool { attempt != nil }
    private var verifiedCloseApplication: NSRunningApplication? {
        guard let attempt, attempt.phase == .verified || attempt.phase == .awaitingHide else { return nil }
        return attempt.application
    }
    private var tapRecovery = TapRecovery()
    private var shortcutIntent: CloseShortcutIntent?
    private var shortcutHit: (proof: CloseProof, match: AccessibilityClient.ShortcutMatch)?
    private var shortcutDestroyed = false
    private var shortcutReadyToCheck = false
    private var shortcutConfirmationStarted = false
    private var candidateGeneration: UInt64 = 0
    private var shortcutCandidate: (value: CloseWorker.Candidate, observedAt: TimeInterval)?
    /// Set while the front app has no window ⌘W could close.
    private var shortcutWatch: (any CloseObservation)?

    init(model: QuitModel, worker: CloseWorker? = nil, timing: InputTiming = InputTiming(),
         readPID: @escaping (NSRunningApplication) -> pid_t = { $0.processIdentifier },
         applicationForPID: @escaping (pid_t) -> NSRunningApplication? = { NSRunningApplication(processIdentifier: $0) },
         frontmost: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
         eligibility: ((NSRunningApplication) -> Bool)? = nil,
         terminate: @escaping (NSRunningApplication, Bool) -> Bool = { app, force in
             force ? app.forceTerminate() : app.terminate()
         }) {
        self.model = model
        self.timing = timing
        self.worker = worker ?? CloseWorker(now: timing.now)
        self.readPID = readPID
        self.applicationForPID = applicationForPID
        self.frontmost = frontmost
        self.eligibility = eligibility
        self.terminate = terminate
    }

    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didHideApplicationNotification,
                                                     object: nil, queue: .main) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.applicationDidHide(pid) }
        })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didUnhideApplicationNotification,
                                                     object: nil, queue: .main) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.attempt?.visibility.owns(processID: pid) == true else { return }
                if let verified = self.verifiedCloseApplication { self.cancelClose(verified, reason: .windowSetChanged) }
                else { self.invalidate() }
            }
        })
        reconfigure()
    }

    func retry() {
        guard started else { return }
        reconfigure()
    }

    func foregroundChanged(_ app: NSRunningApplication?) {
        // A queued notification cannot clear a newer observation or transfer
        // its authority to another app. The key handler checks identity again.
        guard started, app == frontmost() else { return }
        refreshShortcutCandidate(app)
    }

    func invalidateContext() {
        guard started else { return }
        invalidate(replenishShortcutCandidate: false)
        refreshShortcutCandidate(frontmost())
    }

    func stop() {
        guard started else { return }
        started = false
        invalidate(replenishShortcutCandidate: false)
        removeMonitors()
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        model.setMonitoringState(.paused)
    }

    private func reconfigure() {
        invalidate(replenishShortcutCandidate: false)
        removeMonitors()
        tapRecovery = TapRecovery()
        guard model.effectiveEnabled, model.system.accessibilityGranted else {
            model.setMonitoringState(model.effectiveEnabled ? .permissionNeeded : .paused)
            return
        }
        model.setMonitoringState(.starting)
        // AppKit's reconstructed CGEvent can identify the observing app as its recipient.
        // Read the original annotated mouse event instead. A listen-only tap cannot modify input.
        eventMonitor = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap,
                                        options: .listenOnly, eventsOfInterest: CloseMonitorInput.eventMask, callback: { _, type, event, context in
            guard let context, !CloseMonitorInput.shouldIgnore(type, event: event) else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<CloseMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if type == .tapDisabledByUserInput {
                    monitor.monitoringFailed()
                    monitor.model.system.refreshPermission()
                    if monitor.model.system.accessibilityGranted {
                        monitor.model.system.record("macOS stopped click monitoring. Retry monitoring in Settings.")
                    }
                } else if type == .tapDisabledByTimeout {
                    monitor.resumeAfterTimeout()
                } else if type == .keyDown {
                    monitor.handleKeyDown(event)
                } else if CloseMonitorInput.pointerButton(type, event: event) == 2 {
                    monitor.handle(type, event: event)
                } else if CloseMonitorInput.interrupts(type) {
                    // Only the existence of an intervening press matters. Never inspect
                    // its contents or recipient; idle typing and secondary clicks do no work.
                    monitor.interruptPendingClose()
                } else { monitor.handle(type, event: event) }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        if let eventMonitor {
            eventSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventMonitor, 0)
            if let eventSource {
                CFRunLoopAddSource(CFRunLoopGetMain(), eventSource, .commonModes)
                CGEvent.tapEnable(tap: eventMonitor, enable: true)
            }
        }
        guard let eventMonitor, eventSource != nil, CGEvent.tapIsEnabled(tap: eventMonitor) else {
            monitoringFailed()
            return
        }
        // Local interaction also cancels pending work, including secondary/auxiliary presses.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: CloseMonitorInput.localMask) { [weak self] event in
            if event.cgEvent.map(CloseMonitorInput.isSynthetic) != true {
                MainActor.assumeIsolated { self?.interruptPendingClose() }
            }
            return event
        }
        model.setMonitoringState(.running)
        refreshShortcutCandidate(frontmost())
    }

    private func resumeAfterTimeout() {
        invalidate(replenishShortcutCandidate: false)
        clearShortcutCandidate()
        model.system.refreshPermission()
        guard model.effectiveEnabled, model.system.accessibilityGranted else { return }
        guard let tap = eventMonitor,
              tapRecovery.shouldRetry(enabled: model.effectiveEnabled, trusted: model.system.accessibilityGranted,
                                      now: timing.now()) else {
            monitoringFailed()
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { monitoringFailed(); return }
        model.setMonitoringState(.running)
        refreshShortcutCandidate(frontmost())
    }

    private func monitoringFailed() {
        invalidate(replenishShortcutCandidate: false)
        removeMonitors()
        model.setMonitoringState(.unavailable)
    }

    private func removeMonitors() {
        if let eventMonitor {
            CGEvent.tapEnable(tap: eventMonitor, enable: false)
            CFMachPortInvalidate(eventMonitor)
        }
        if let eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), eventSource, .commonModes) }
        clearShortcutCandidate()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        eventMonitor = nil
        eventSource = nil
        localMonitor = nil
    }

    private func invalidate(replenishShortcutCandidate: Bool = true) {
        generation &+= 1
        attempt?.observation?.stop()
        attempt = nil
        shortcutIntent = nil
        shortcutHit = nil
        shortcutDestroyed = false
        shortcutReadyToCheck = false
        shortcutConfirmationStarted = false
        worker.cancel(generation: generation)
        guard replenishShortcutCandidate else { return }
        // A shortcut consumes its cached window. Refill after the attempt ends so
        // repeated tab closes work without switching away and back to the app.
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation, self.shortcutCandidate == nil,
                  self.attempt == nil, self.started else { return }
            self.refreshShortcutCandidate(self.frontmost())
        }
    }

    /// Called synchronously before the scrolling tap suppresses an auxiliary press.
    /// The passive quit tap might otherwise never receive that original event.
    func cancelForAuxiliaryInput() {
        interruptPendingClose()
    }

    /// The scroll filter forwards the original down before suppressing it. Its generation
    /// receipt is completed only after that exact short-click pair has actually been posted.
    /// Synthetic event tags remain ignored by the passive tap.
    func beginInterceptedMiddleClick(_ event: CGEvent, pin: MiddleScrollWindowSnapshot? = nil) -> UInt64? {
        guard model.monitorRunning, model.effectiveEnabled, model.additionalCloseMethods,
              !CloseMonitorInput.isSynthetic(event), event.type == .otherMouseDown,
              CloseMonitorInput.pointerButton(event.type, event: event) == 2 else { return nil }
        handle(.otherMouseDown, event: event, intercepted: true, pin: pin)
        return attempt?.gesture == nil ? nil : generation
    }

    func finishInterceptedMiddleClick(_ token: UInt64, release: CGEvent?) {
        guard token == generation, attempt?.intercepted == true, attempt?.gesture != nil else { return }
        guard let release, !CloseMonitorInput.isSynthetic(release), release.type == .otherMouseUp,
              CloseMonitorInput.pointerButton(release.type, event: release) == 2 else { invalidate(); return }
        handle(.otherMouseUp, event: release, intercepted: true)
    }

    func moveInterceptedMiddleClick(_ token: UInt64, to point: CGPoint) {
        guard token == generation, attempt?.intercepted == true, let gesture = attempt?.gesture else { return }
        if !gesture.allowsDrag(toX: point.x, y: point.y) { invalidate() }
    }

    private func interruptPendingClose() {
        if hasPendingAttempt { invalidate() }
    }

    private func clearShortcutCandidate() {
        candidateGeneration &+= 1
        shortcutCandidate?.value.observation.stop()
        shortcutCandidate = nil
        shortcutWatch?.stop()
        shortcutWatch = nil
        worker.cancelCandidate(generation: candidateGeneration)
    }

    /// Finds the window ⌘W would close, before anyone presses it. An app that was just opened
    /// often has no window yet, so this ends in a window, a wait for one, or a later try.
    private func refreshShortcutCandidate(_ app: NSRunningApplication?, failures: Int = 0) {
        clearShortcutCandidate()
        guard started, attempt == nil, model.additionalCloseMethods, let app, isEligible(app),
              app == frontmost() else { return }
        let token = candidateGeneration
        worker.prepareCandidate(targetPID: app.processIdentifier, generation: token, onChange: { [weak self] _ in
            guard let self, token == self.candidateGeneration else { return }
            self.refreshShortcutCandidate(self.frontmost())
        }) { [weak self] result in
            guard let self, token == self.candidateGeneration, self.isEligible(app), self.frontmost() == app else { return }
            switch result {
            case .ready(let candidate):
                guard app == candidate.hit.application else { return }
                candidate.observation.start()
                self.shortcutCandidate = (candidate, self.timing.now())
            case .waiting(let watch):
                watch.start()
                self.shortcutWatch = watch
            case .unavailable:
                guard let delay = CloseShortcutRetry.delay(afterFailures: failures) else { return }
                self.timing.schedule(delay) { [weak self] in
                    guard let self, token == self.candidateGeneration else { return }
                    self.refreshShortcutCandidate(self.frontmost(), failures: failures + 1)
                }
            }
        }
    }

    func handleKeyDown(_ event: CGEvent) {
        guard model.additionalCloseMethods, event.flags.contains(.maskCommand) else { interruptPendingClose(); return }
        // Inspect text only for a Command chord; never retain or log keyboard contents.
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: characters.count, actualStringLength: &length,
                                       unicodeString: &characters)
        let character = length > 0 && length <= characters.count
            ? String(utf16CodeUnits: characters, count: length)
            : NSEvent(cgEvent: event)?.charactersIgnoringModifiers
        guard CloseShortcut.matches(character: character, command: true,
                                    shift: event.flags.contains(.maskShift), option: event.flags.contains(.maskAlternate),
                                    control: event.flags.contains(.maskControl),
                                    isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0),
              let identity = EventIdentity(nativeProcessID: event.getIntegerValueField(.eventTargetUnixProcessID),
                                           eventWindowID: 0, windowOwnerProcessID: nil) else { interruptPendingClose(); return }
        let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
        guard let (candidate, observedAt) = shortcutCandidate, candidate.processID == identity.processID,
              candidate.hit.application.processIdentifier == candidate.processID,
              candidate.hit.application.bundleIdentifier == candidate.bundleIdentifier,
              let app = applicationForPID(identity.processID),
              candidate.hit.application == app, app == frontmost(),
              isEligible(app, checkTrust: false),
              var intent = CloseShortcutIntent(processID: identity.processID, startedAt: timestamp, observedAt: observedAt),
              intent.request(processID: identity.processID, at: timestamp), intent.isReady(at: timing.now()) else {
            // Without a pre-key target, capturing later could select a newly focused window.
            clearShortcutCandidate()
            invalidate()
            return
        }
        invalidate()
        let token = generation
        shortcutCandidate = nil
        shortcutIntent = intent
        let deadline = timestamp + CloseSession.maximumDuration
        attempt = Attempt(identity, app: app, deadline: deadline)
        attempt?.phase = .released
        attempt?.observation = candidate.observation
        candidate.observation.onChange = { [weak self] reason in
            guard let self, token == self.generation, reason != .windowSetChanged else { return }
            self.cancelClose(app, reason: reason)
        }
        observeShortcutDestruction(candidate.observation, token: token)
        expireAttempt(token, deadline: deadline)
        worker.takeCandidate(candidateGeneration, generation: token) { [weak self] match in
            guard let self, token == self.generation else { return }
            guard match != .invalid else { self.invalidate(); return }
            self.shortcutHit = (candidate.hit, match)
            self.completeShortcutIfReady()
        }
    }

    private func expireAttempt(_ token: UInt64, deadline: TimeInterval) {
        timing.schedule(deadline - timing.now()) { [weak self] in
            guard let self, token == self.generation, self.attempt?.deadline == deadline else { return }
            self.invalidate()
        }
    }

    private func completeShortcutIfReady() {
        guard let (hit, match) = shortcutHit, let requestedAt = shortcutIntent?.requestedAt,
              !shortcutConfirmationStarted, match.permitsConfirmation(observedDestruction: shortcutDestroyed) else { return }
        guard matchesAttemptApplication(hit.application), isEligible(hit.application) else { invalidate(); return }
        if verifiedCloseApplication == nil {
            guard shortcutIntent?.isReady(at: timing.now()) == true else { invalidate(); return }
            attempt?.phase = .verified
            // Some apps retain closed NSWindows and do not promptly emit destroyed.
            // Use the existing sampling cadence as a fallback, after native key handling.
            let token = generation
            timing.schedule(0.1) { [weak self] in
                guard let self, token == self.generation else { return }
                self.shortcutReadyToCheck = true
                self.completeShortcutIfReady()
            }
        }
        guard shortcutReadyToCheck else { return }
        shortcutConfirmationStarted = true
        startConfirmation(hit: hit, token: generation, validUntil: requestedAt + CloseSession.maximumDuration)
    }

    private func observeShortcutDestruction(_ observation: any CloseObservation, token: UInt64) {
        observation.onWindowDestroyed = { [weak self] in
            guard let self, token == self.generation else { return }
            self.shortcutDestroyed = true
            self.shortcutReadyToCheck = true
            self.completeShortcutIfReady()
        }
    }

    private func applicationDidHide(_ pid: pid_t?) {
        switch attempt?.visibility.applicationDidHide(processID: pid,
                                                         at: timing.now()) {
        case .preserveMatchedRelease:
            // Native release has matched, but a positive AX hit is still mandatory. Keeping
            // this evidence lets a hide notification arrive before the worker's hit callback.
            let resume = attempt?.awaitingHide
            attempt?.awaitingHide = nil
            if resume != nil { attempt?.phase = .verified }
            resume?()
        case .cancel:
            if let app = verifiedCloseApplication { cancelClose(app, reason: .applicationHidden) }
            else { invalidate() }
        case .unrelated, nil:
            break
        }
    }

    private func allowsHiddenClose(_ app: NSRunningApplication) -> Bool {
        attempt?.visibility.allowsHiddenState(processID: app.processIdentifier,
                                                  bundleIdentifier: app.bundleIdentifier,
                                                  at: timing.now()) == true
    }

    func handle(_ type: CGEventType, event: CGEvent, intercepted: Bool = false, pin: MiddleScrollWindowSnapshot? = nil) {
        guard let button = CloseMonitorInput.pointerButton(type, event: event) else { return }
        // CGEvent already uses the same top-left global display coordinates as Accessibility.
        let point = event.location
        let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
        let targetValue = event.getIntegerValueField(.eventTargetUnixProcessID)
        let handlerWindow = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
        let eventWindow = handlerWindow > 0 ? handlerWindow : event.getIntegerValueField(.mouseEventWindowUnderMousePointer)
        let modifiers = event.flags.intersection([.maskShift, .maskAlternate, .maskCommand, .maskControl])
        let intent: CloseGestureModifiers = modifiers.isEmpty ? .normal :
            (button == 0 && modifiers == .maskShift && model.forceQuitEnabled ? .force : .bypass)
        switch type {
        case .leftMouseDown, .otherMouseDown:
            guard intent != .bypass, model.effectiveEnabled, model.monitorRunning,
                  button == 0 || model.additionalCloseMethods else { interruptPendingClose(); return }
            invalidate(replenishShortcutCandidate: false)
            clearShortcutCandidate()
            // Read only this stamped ID while a fast close can still identify its owner.
            let owner: Int64?
            if let pin {
                guard intercepted, Int64(pin.windowID) == eventWindow, Int64(pin.ownerPID) == targetValue else { return }
                owner = Int64(pin.ownerPID)
            } else { owner = windowOwner(eventWindow) }
            var hostedPanelIdentity: HostedPanelEventIdentity?
            let directIdentity = EventIdentity(nativeProcessID: targetValue, eventWindowID: eventWindow,
                                               windowOwnerProcessID: owner)
            if directIdentity == nil, button == 0, intent == .normal,
               let owner, owner > 1, owner <= Int64(Int32.max), targetValue > 1, targetValue <= Int64(Int32.max),
               let recipient = NSRunningApplication(processIdentifier: pid_t(targetValue)), !recipient.isTerminated,
               let host = NSRunningApplication(processIdentifier: pid_t(owner)) {
                hostedPanelIdentity = HostedPanelEventIdentity(nativeProcessID: targetValue, eventWindowID: eventWindow,
                    windowOwnerProcessID: owner, ownerBundleIdentifier: host.bundleIdentifier,
                    recipientBundleIdentifier: recipient.bundleIdentifier, recipientExecutable: recipient.executableURL?.path)
            }
            guard let identity = directIdentity ?? hostedPanelIdentity?.host,
                  let app = applicationForPID(identity.processID),
                  isEligible(app, checkTrust: false),
                  let gesture = CloseGesture(x: point.x, y: point.y, timestamp: timestamp,
                                             targetProcessID: identity.processID, modifiers: intent)
            else { invalidate(); return }
            let deadline = timestamp + CloseGesture.maximumDuration
            attempt = Attempt(identity, app: app, deadline: deadline, hostedPanel: hostedPanelIdentity,
                              button: button, intercepted: intercepted, gesture: gesture)
            let press = CloseWorker.Press(point: point, eventTime: timestamp, targetPID: identity.processID,
                includingTabs: model.additionalCloseMethods && intent == .normal, middleClick: button == 2,
                includingDialogCancel: button == 0 && intent == .normal, verifiedHostedPanel: hostedPanelIdentity != nil)
            worker.mouseDown(press, generation: generation)
            expireAttempt(generation, deadline: deadline)
        case .leftMouseDragged, .otherMouseDragged:
            guard let attempt, let gesture = attempt.gesture else { return }
            if attempt.button != button || !gesture.allowsDrag(toX: point.x, y: point.y) { invalidate() }
        case .leftMouseUp, .otherMouseUp:
            guard let press = attempt, press.phase == .pressed, press.intercepted == intercepted else { return }
            guard press.button == button, let action = press.gesture?.actionOnRelease(
                x: point.x, y: point.y, timestamp: timestamp, targetProcessID: press.identity.processID, modifiers: intent)
            else { invalidate(); return }
            let owner = windowOwner(eventWindow)
            let matches = press.hostedPanel?.matchesRelease(nativeProcessID: targetValue, eventWindowID: eventWindow,
                                                            windowOwnerProcessID: owner)
                ?? press.identity.matchesRelease(nativeProcessID: targetValue, eventWindowID: eventWindow,
                                                windowOwnerProcessID: owner)
            guard matches else { invalidate(); return }
            let force = action == .force
            let token = generation
            let validUntil = timestamp + (force ? 0.8 : CloseSession.maximumDuration)
            attempt?.gesture = nil
            attempt?.phase = .released
            attempt?.deadline = validUntil
            attempt?.visibility.recordMatchedRelease(at: timestamp, permitsHiddenClose: !force && button == 0)
            expireAttempt(token, deadline: validUntil)
            worker.mouseUp(point: point, eventTime: timestamp, generation: token, force: force) { [weak self] result in
                guard let self, token == self.generation, self.attempt?.phase == .released else { return }
                guard case let .hit(hit) = result, self.matchesAttemptApplication(hit.application) else {
                    self.invalidate()
                    return
                }
                self.attempt?.phase = .verified
                if !force && hit.allowsApplicationHide && hit.application.isHidden && !self.allowsHiddenClose(hit.application) {
                    self.attempt?.phase = .awaitingHide
                    self.attempt?.awaitingHide = { [weak self] in
                        self?.confirmVerifiedClose(hit: hit, force: false, token: token, validUntil: validUntil)
                    }
                    return
                }
                self.confirmVerifiedClose(hit: hit, force: force, token: token, validUntil: validUntil)
            }
        default: break
        }
    }

    private func confirmVerifiedClose(hit: CloseProof, force: Bool, token: UInt64, validUntil: TimeInterval) {
        guard token == generation else { return }
        guard matchesAttemptApplication(hit.application) else { invalidate(); return }
        guard timing.now() < validUntil else {
            cancelClose(hit.application, reason: .expired)
            return
        }
        let allowHidden = !force && hit.allowsApplicationHide && self.allowsHiddenClose(hit.application)
        guard self.isEligible(hit.application, allowsVerifiedHiddenClose: allowHidden) else {
            if hit.application.isHidden { self.cancelClose(hit.application, reason: .applicationHidden) }
            else { self.invalidate() }
            return
        }
        if force {
            guard hit.trigger.allowsForceQuit else { invalidate(); return }
            self.requestQuit(hit.application, force: true, generation: token, validUntil: validUntil)
        } else {
            self.worker.prepareObservation(generation: token, onChange: { [weak self] reason in
                guard let self, self.generation == token else { return }
                self.cancelClose(hit.application, reason: reason)
            }) { [weak self] observation in
                guard let self, self.generation == token else { return }
                guard self.timing.now() < validUntil else {
                    self.cancelClose(hit.application, reason: .expired)
                    return
                }
                guard let observation else {
                    self.model.system.record("Skipped quit for \(hit.application.localizedName ?? "the app"): window observation is unavailable.")
                    self.invalidate()
                    return
                }
                self.attempt?.observation = observation
                observation.start()
                self.startConfirmation(hit: hit, token: token, validUntil: validUntil)
            }
        }
    }

    private func startConfirmation(hit: CloseProof, token: UInt64, validUntil: TimeInterval) {
        worker.confirm(behavior: hit.trigger.behavior(configured: model.behavior), generation: token, deadline: validUntil) { [weak self] decision, checkedAt, confirmedHidden in
            guard let self, self.generation == token else { return }
            switch decision {
            case .quit:
                self.requestQuit(hit.application, force: false, generation: token,
                                 validUntil: min(validUntil, checkedAt + 0.25), confirmedHidden: confirmedHidden)
            case .cancel(let reason): self.cancelClose(hit.application, reason: reason)
            case .wait: break
            }
        }
    }

    private func windowOwner(_ eventWindow: Int64) -> Int64? {
        // Only an event-stamped WindowServer ID is accepted. NSEvent.windowNumber is not a CGWindowID.
        // Exact-ID lookup reads owner metadata, never a screen image, title, or guessed frontmost app.
        guard eventWindow > 0, eventWindow <= Int64(UInt32.max),
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(eventWindow)) as? [[String: Any]],
              let window = windows.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.int64Value == eventWindow })
        else { return nil }
        return (window[kCGWindowOwnerPID as String] as? NSNumber)?.int64Value
    }

    private func isEligible(_ app: NSRunningApplication, allowsVerifiedHiddenClose: Bool = false, checkTrust: Bool = true) -> Bool {
        guard model.effectiveEnabled, model.system.accessibilityGranted, model.monitorRunning else { return false }
        if let eligibility { return eligibility(app) }
        return (!checkTrust || AXIsProcessTrusted()) &&
        AppProtection.isEligible(bundleIdentifier: app.bundleIdentifier,
                                 processID: app.processIdentifier,
                                 ownProcessID: ProcessInfo.processInfo.processIdentifier,
                                 isTerminated: app.isTerminated, isHidden: app.isHidden,
                                 isRegular: app.activationPolicy == .regular,
                                 isFinishedLaunching: app.isFinishedLaunching,
                                 isExcluded: app.bundleIdentifier.map { model.isExcluded($0) } ?? true,
                                 allowsVerifiedHiddenClose: allowsVerifiedHiddenClose)
    }

    private func matchesAttemptApplication(_ app: NSRunningApplication) -> Bool {
        // AppKit recommends object equality for process identity. Also pin the native PID:
        // automatic termination can change the PID represented by a retained application.
        guard let attempt, app == attempt.application else { return false }
        return attempt.visibility.matchesApplication(processID: readPID(app),
                                                          bundleIdentifier: app.bundleIdentifier) == true
    }

    private func cancelClose(_ app: NSRunningApplication, reason: CloseCancellationReason) {
        model.system.record("Skipped quit for \(app.localizedName ?? "the app"): \(reason.activityExplanation).")
        invalidate()
    }

    private func requestQuit(_ app: NSRunningApplication, force: Bool, generation token: UInt64,
                             validUntil: TimeInterval, confirmedHidden: Bool = false) {
        guard token == generation else { return }
        guard matchesAttemptApplication(app) else { invalidate(); return }
        guard timing.now() < validUntil else {
            cancelClose(app, reason: .expired)
            return
        }
        // Recheck the confirmed state and transition evidence immediately before graceful quit.
        // Force quit never receives the hidden-app exception.
        if !force && app.isHidden != confirmedHidden { cancelClose(app, reason: .windowSetChanged); return }
        let allowHidden = !force && confirmedHidden && allowsHiddenClose(app)
        guard isEligible(app, allowsVerifiedHiddenClose: allowHidden), !force || model.forceQuitEnabled
        else { invalidate(); return }
        invalidate() // One request per click. A rejected/canceled graceful quit is never retried.
        let name = app.localizedName ?? "Application"
        let sent = terminate(app, force)
        model.system.record(sent ? (force ? "Requested force quit for \(name)." : "Asked \(name) to quit.")
                          : "\(name) did not accept the quit request.")
    }
}

extension CloseCancellationReason {
    var activityExplanation: String {
        switch self {
        case .remainingWindows: "other windows remain"
        case .blockingUI: "a sheet or modal dialog was observed"
        case .replacementWindow: "a new or replacement window was observed"
        case .unreliableSnapshot: "Accessibility could not reliably confirm the window state"
        case .windowSetChanged: "the window set changed during confirmation"
        case .expired: "the close attempt expired before it could be confirmed"
        case .invalidTiming: "the close timing could not be verified"
        case .alreadyFinished: "the close attempt had already finished"
        case .applicationHidden: "an application was hidden without a verified hide-on-close confirmation"
        }
    }
}
