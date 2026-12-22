import AppKit
import ApplicationServices
import MxltCore
import QuartzCore

/// Filters only a held middle-button sequence. Wheel and trackpad events never enter this tap.
@MainActor
class MiddleScrollService {
    static let syntheticEventTag = MiddleScrollEventRouting.syntheticTag
    var onAuxiliaryPress: (() -> Void)?
    var onMiddleClickBegan: ((CGEvent, MiddleScrollWindowSnapshot) -> UInt64?)?
    var onMiddleClickFinished: ((UInt64, CGEvent?) -> Void)?
    var onMiddleClickMoved: ((UInt64, CGPoint) -> Void)?
    var onRecovery: ((Bool) -> Void)?
    var onFailure: (() -> Void)?
    private var filterDenied = false
    var inputAccessUnavailable: Bool { filterDenied }

    private var input: (any MiddleScrollInput)?
    private var holdingInput = false
    private var permissionWatchdog: InputTapPermissionWatchdog?
    private var timer: Timer?
    private var displayLink: CADisplayLink?
    private var lastDisplayCheck: TimeInterval?
    private var observers: [NSObjectProtocol] = []
    private var readSettings: () -> ScrollSettings = { ScrollSettings() }
    private var exclusions: Set<String> = []
    private var enabled = false
    private var eligibleProcesses: Set<pid_t> = []
    private var applications: [pid_t: NSRunningApplication] = [:]
    private struct Pin {
        let window: MiddleScrollWindowSnapshot
        let app: NSRunningApplication?
    }
    private var pin: Pin?
    private struct Replay {
        let generation: UInt64
        let sequence: MiddleScrollSequence
        let pin: Pin
        let prepared: MiddleScrollTarget?
        let release: CGEvent
        let releasedAt: TimeInterval
        let receipt: UInt64?
        let deadZone: Double

        func fresh(at now: TimeInterval) -> Bool {
            let age = now - releasedAt
            return age.isFinite && (0...0.25).contains(age)
        }
    }
    private var replay: Replay?
    var hasPendingReplay: Bool { replay != nil }
    var isDraining: Bool { !enabled && sequence != nil }
    var hasTap: Bool { permissionWatchdog != nil }
    private var timing = InputTiming()
    private var trusted: () -> Bool = { AXIsProcessTrusted() }
    private var buttonDown: () -> Bool = { CGEventSource.buttonState(.combinedSessionState, button: .center) }
    private var readWindow: (MiddleScrollSequence) -> MiddleScrollWindowSnapshot? = { $0.pinWindow() }
    private var resolve: @MainActor (MiddleScrollSequence, MiddleScrollWindowSnapshot, NSRunningApplication?, Set<String>) -> MiddleScrollTarget? = MiddleScrollTarget.resolve
    private var makeEvent: (CGEvent, CGEvent, pid_t, CGWindowID, ScrollPoint) -> CGEvent? = MiddleScrollEventRouting.replayEvent
    private var automaticFrames = true
    private var recovery = TapRecovery()
    private var recovering = false
    private var gesture = ScrollGesture()
    private var sequence: MiddleScrollSequence?
    private var middleClickToken: UInt64?
    private var target: MiddleScrollTarget?
    private(set) var generation: UInt64 = 0
    private var validationWork: DispatchWorkItem?
    private var frameClock = ScrollFrameClock()
    private var missingReleaseSince: TimeInterval?
    private var worker = DispatchQueue(label: "com.mxlted.mxlt-utils.scroll-target", qos: .userInteractive)
    private var indicator: MiddleScrollIndicator?
    private var indicatorVisible = false
#if DEBUG
    private static var debugMessageCount = 0
    private var debugEmissionReported = false
    private var debugStaleValidationReported = false
#endif

    private func debugLog(_ message: String) {
#if DEBUG
        guard Self.debugMessageCount < 30 else { return }
        Self.debugMessageCount += 1
        NSLog("mxlt-scroll: %@", message)
#endif
    }

    /// A restart never reinterprets a button that was already held as a new gesture.
    @discardableResult
    func start(readSettings: @escaping () -> ScrollSettings, exclusions: Set<String>) -> Bool {
        debugLog("start requested")
        self.readSettings = readSettings
        self.exclusions = exclusions
        refreshEligibleProcesses()
        cancel(reason: "restart")
        enabled = true
        guard InputTapPermissionProbe.check() else {
            filterDenied = true
            debugLog("start denied input access")
            stopImmediately()
            return false
        }
        filterDenied = false
        if let input, permissionWatchdog?.allowsInput == true, input.isOn {
            installObservers()
            return true
        }
        removeTaps()
        recovery = TapRecovery()
        let taps = MiddleScrollTaps(callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<MiddleScrollService>.fromOpaque(context).takeUnretainedValue()
            let consume = MainActor.assumeIsolated {
                let watchdog = service.permissionWatchdog
                // Normal drain completion removes the taps while consuming the paired up.
                // Revocation instead fails open, including when it races this callback.
                return service.handle(type, event: event) && watchdog?.wasRevoked == false
            }
            return consume ? nil : Unmanaged.passUnretained(event)
        }, context: Unmanaged.passUnretained(self).toOpaque())
        guard let taps else {
            stopImmediately()
            return false
        }
        let watchdog = InputTapPermissionWatchdog(readPermission: { InputTapPermissionProbe.check() },
                                                  detach: taps.close, onRevoked: { [weak self] in
            DispatchQueue.main.async {
                // A watchdog that was replaced meanwhile has nothing left to report.
                guard let self, self.permissionWatchdog?.wasRevoked == true else { return }
                self.permissionLost()
            }
        })
        input = taps
        permissionWatchdog = watchdog
        let resumed = watchdog.performIfAllowed { taps.resume() }
        watchdog.start()
        guard resumed, watchdog.allowsInput else {
            stopImmediately()
            return false
        }
        installObservers()
        debugLog("taps ready")
        return true
    }

    func updateExclusions(_ exclusions: Set<String>) {
        guard self.exclusions != exclusions else { return }
        self.exclusions = exclusions
        // Invalidate held gestures and any released click still awaiting validation.
        cancel(reason: "exclusions changed")
        refreshEligibleProcesses()
    }

    func stop() {
        guard trusted(), permissionWatchdog?.allowsInput != false, input?.isOn != false else {
            stopImmediately()
            return
        }
        enabled = false
        cancel(reason: "stop")
        removeObservers()
        // If down was suppressed, consume its matching up before releasing the taps.
        // No synthetic down has been sent, so permission loss cannot leave a held synthetic button.
        removeTapsIfIdle()
    }

    /// Revocation and process shutdown must never wait for another input event.
    func stopImmediately() {
        enabled = false
        removeTaps()
        finishSequence()
        removeObservers()
    }

    private func permissionLost() {
        let wasActive = input != nil || enabled || sequence != nil
        filterDenied = true
        stopImmediately()
        if wasActive { onFailure?() }
    }

    /// Schedule one recovery attempt without querying permission in the input callback.
    private func recoverAfterTimeout() -> Bool {
        guard input != nil, let watchdog = permissionWatchdog,
              recovery.shouldRetry(enabled: enabled, trusted: true, now: timing.now()) else { return false }
        recovering = true
        onRecovery?(true)
        // Only the permission result crosses queues. Use the taps on main after
        // checking that the originating watchdog is still installed.
        let resume: @MainActor @Sendable (Bool) -> Void = { [weak self] allowed in
            guard let self, self.permissionWatchdog === watchdog else { return }
            self.recovering = false
            guard self.enabled, let input = self.input else { return }
            guard allowed else { self.permissionLost(); return }
            let resumed = watchdog.performIfAllowed { input.resume() }
            guard !resumed else { self.onRecovery?(false); return }
            if watchdog.wasRevoked {
                self.permissionLost()
            } else {
                self.stopImmediately()
                self.onFailure?()
            }
        }
        watchdog.checkBeforeRecovery { allowed in
            DispatchQueue.main.async { resume(allowed) }
        }
        return true
    }

    func cancel() {
        cancel(reason: "lifecycle")
    }

    private func cancel(reason: String) {
        cancelReplay()
        discardMiddleClick()
        if sequence != nil, gesture.phase != .cancelled { debugLog("cancel: \(reason)") }
        generation &+= 1
        cancelValidationWork()
        target = nil
        pin = nil
        stopDisplayLink()
        frameClock.reset()
        hideIndicator()
        if sequence != nil {
            gesture.cancel()
            ensureTimer()
        } else {
            gesture.reset()
            stopTimer()
        }
    }

    init() {}

    /// In-memory event source with a supplied permission gate, no event tap installed.
    init(gate: InputTapPermissionWatchdog, eligible: Set<pid_t>, input: (any MiddleScrollInput)? = nil,
         worker: DispatchQueue = DispatchQueue(label: "test.scroll"),
         timing: InputTiming = InputTiming(), trusted: @escaping () -> Bool = { true },
         buttonDown: @escaping () -> Bool = { true },
         readWindow: @escaping (MiddleScrollSequence) -> MiddleScrollWindowSnapshot? = { $0.pinWindow() },
         resolve: @escaping @MainActor (MiddleScrollSequence, MiddleScrollWindowSnapshot, NSRunningApplication?, Set<String>) -> MiddleScrollTarget? = MiddleScrollTarget.resolve,
         makeEvent: @escaping (CGEvent, CGEvent, pid_t, CGWindowID, ScrollPoint) -> CGEvent? = MiddleScrollEventRouting.replayEvent,
         post: @escaping (CGEvent, pid_t) -> Void) {
        self.worker = worker
        self.timing = timing
        self.trusted = trusted
        self.buttonDown = buttonDown
        self.readWindow = readWindow
        self.resolve = resolve
        self.makeEvent = makeEvent
        automaticFrames = false
        self.input = input
        permissionWatchdog = gate
        eligibleProcesses = eligible
        enabled = true
        self.post = post
    }

    private var post: (CGEvent, pid_t) -> Void = { $0.postToPid($1) }

    func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        // The watchdog can detach from its queue even while this run loop is busy.
        // Any callback already queued after revocation must pass input through.
        guard permissionWatchdog?.allowsInput == true else { return false }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Switching our own tap off can send this notice too, even after the next press turned
            // it on again. Believe the state of the taps, not the notice.
            // One stall can also switch off both taps. The recovery it started covers them both.
            if recovering || input?.isOn == true { return false }
            cancel(reason: "tap disabled")
            if type == .tapDisabledByTimeout, recoverAfterTimeout() { return false }
            stopImmediately()
            onFailure?()
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticEventTag else { return false }
        if type != .otherMouseDown, sequence == nil, replay == nil, middleClickToken == nil { return false }
        if let replay, type == .mouseMoved || type == .otherMouseDragged {
            let anchor = replay.sequence.anchor
            let distance = hypot(event.location.x - anchor.x, event.location.y - anchor.y)
            if !distance.isFinite || distance > replay.deadZone { cancelReplay() }
            return false
        }
        if type == .flagsChanged {
            cancel(reason: "modifier changed")
            return false
        }
        if type == .keyDown {
            // Once cancelled, the held sequence only drains its mouse release. Later keys pass through.
            if gesture.isActive, event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                // The passive quit monitor will not receive this intercepted Escape.
                onAuxiliaryPress?()
                cancel(reason: "Escape")
                return true
            }
            cancel(reason: "key press") // Also invalidates a short click queued for replay.
            return false
        }
        if type == .leftMouseDown || type == .rightMouseDown {
            cancel(reason: "other mouse press")
            return false
        }
        if type == .otherMouseDown {
            cancelReplay()
            discardMiddleClick()
            onAuxiliaryPress?() // Must run before suppression, independently of target validation.
            // Even an excluded or otherwise uncaptured press supersedes an older queued click.
            if sequence == nil { generation &+= 1; cancelValidationWork() }
        }
        let middle = event.getIntegerValueField(.mouseEventButtonNumber) == 2
        if type == .otherMouseDown, !middle { cancel(reason: "auxiliary press"); return false }
        if type == .otherMouseDown, middle {
            guard sequence == nil else { cancel(reason: "duplicate middle down"); return true }
            guard enabled else { debugLog("down bypass: disabled"); return false }
            guard event.flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]).isEmpty
            else { debugLog("down bypass: modifiers"); return false }
            guard let sequence = MiddleScrollSequence(event: event)
            else { debugLog("down bypass: native identity unavailable"); return false }
            guard eligibleProcesses.contains(sequence.processID)
            else { debugLog("down bypass: ineligible process"); return false }
            guard let snapshot = readWindow(sequence) else { return false }
            guard gesture.begin(at: sequence.anchor, timestamp: sequence.timestamp, settings: readSettings())
            else { debugLog("down bypass: invalid gesture"); return false }
            // Escape and other cancelling input must be covered before this press is held back.
            guard holdInput() else { return false }
            debugLog("down captured")
#if DEBUG
            debugEmissionReported = false
            debugStaleValidationReported = false
#endif
            self.sequence = sequence
            pin = Pin(window: snapshot, app: applications[sequence.processID])
            middleClickToken = onMiddleClickBegan?(event, snapshot)
            missingReleaseSince = nil
            target = nil
            generation &+= 1
            let token = generation
            ensureTimer()
            // Display, process and coverage checks are deferred. Never recapture the initial geometry.
            DispatchQueue.main.async { [weak self] in self?.prepareTarget(sequence, generation: token) }
            return true
        }
        if type == .otherMouseDragged, middle, sequence != nil {
            updatePointer(event.location)
            return true
        }
        if type == .mouseMoved, sequence != nil {
            updatePointer(event.location)
            return false // Pointer movement remains native, including at display edges.
        }
        if type == .otherMouseUp, middle, let sequence {
            stopTimer() // Stop continuously generated scroll before any deferred validation.
            hideIndicator()
            let release = event.copy()
            let point = ScrollPoint(x: event.location.x, y: event.location.y)
            let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
            let deadZone = gesture.settings.deadZone
            let disposition = gesture.release(at: point, timestamp: timestamp, targetIsValid: enabled)
            let receipt = middleClickToken
            let pin = self.pin
            let prepared = target
            generation &+= 1
            self.sequence = nil
            self.pin = nil
            middleClickToken = nil
            target = nil
            missingReleaseSince = nil
            cancelValidationWork()
            if disposition == .replayClick, let release, let pin {
                let pending = Replay(generation: generation, sequence: sequence, pin: pin, prepared: prepared,
                                     release: release, releasedAt: timestamp, receipt: receipt, deadZone: deadZone)
                replay = pending
                scheduleReplay(pending.generation)
            } else if let receipt { onMiddleClickFinished?(receipt, nil) }
            inputFinished()
            return true
        }
        return false
    }

    private func updatePointer(_ point: CGPoint) {
        if let token = middleClickToken { onMiddleClickMoved?(token, point) }
        let activated = gesture.move(to: ScrollPoint(x: point.x, y: point.y))
        if activated || gesture.velocity == .zero { frameClock.reset() }
        if gesture.phase == .cancelled { cancel(reason: "invalid pointer"); return }
        guard activated, let sequence else { return }
        discardMiddleClick()
        debugLog("gesture activated")
        guard automaticFrames else { return }
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation, self.gesture.phase == .scrolling else { return }
            self.showIndicator(at: sequence.anchor)
        }
    }

    private func prepareTarget(_ sequence: MiddleScrollSequence, generation token: UInt64) {
        guard token == generation, self.sequence != nil, enabled else { return }
        guard let pin, let target = resolve(sequence, pin.window, pin.app, exclusions), target.applicationIsValid else {
            // A vanished/ambiguous target cannot safely receive either half of the gesture.
            debugLog("target preparation failed")
            cancel(reason: "target unavailable")
            return
        }
        debugLog("target prepared")
        self.target = target
        startDisplayLink(at: sequence.anchor)
        validateAndScroll(generation: token, initialInterval: 0)
    }

    private func ensureTimer() {
        guard automaticFrames, timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A recent display frame already checked the button and trust. Keep the
                // fallback armed if the display stops delivering frames.
                if self.displayLink != nil, let last = self.lastDisplayCheck,
                   (0..<(1.0 / 60)).contains(self.timing.now() - last) { return }
                self.tick(initialInterval: self.displayLink == nil ? 1.0 / 60 : 0)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func startDisplayLink(at anchor: ScrollPoint) {
        guard automaticFrames, gesture.settings.smooth, displayLink == nil else { return }
        // Use Quartz display bounds, matching the captured anchor even on screens
        // above or left of the main display. Do not follow the moving pointer.
        let point = CGPoint(x: anchor.x, y: anchor.y)
        guard let screen = NSScreen.screens.first(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value).contains(point)
        }) else { return } // The existing timer is the fallback.
        let receiver = ScrollDisplayReceiver { [weak self] link in
            guard let self, self.displayLink === link else { return }
            self.lastDisplayCheck = self.timing.now()
            self.tick(initialInterval: link.duration > 0 ? link.duration : 1.0 / 60)
        }
        let link = screen.displayLink(target: receiver, selector: #selector(ScrollDisplayReceiver.frame(_:)))
        let maximum = Float(max(1, screen.maximumFramesPerSecond))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum,
                                                       preferred: maximum)
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastDisplayCheck = nil
    }

    private func stopTimer() {
        stopDisplayLink()
        timer?.invalidate()
        timer = nil
        frameClock.reset()
    }

    func tick(initialInterval: TimeInterval) {
        guard sequence != nil else { stopTimer(); return }
        guard permissionWatchdog?.allowsInput == true, trusted() else {
            permissionLost()
            return
        }
        // Recovers from a lost native up, including session transitions. The tap normally handles
        // up synchronously; this check never creates a replay or synthetic button release.
        let now = timing.now()
        guard buttonDown() else {
            frameClock.reset()
            // HID state can change before the queued up reaches this run loop. Stop scrolling
            // immediately, but give that matching up a short drain interval before teardown.
            if let since = missingReleaseSince, now - since >= 0.2 {
                debugLog("missing button state: drain finished")
                finishSequence()
            } else if missingReleaseSince == nil {
                debugLog("missing button state: drain started")
                missingReleaseSince = now
            }
            return
        }
        missingReleaseSince = nil
        // Once consumed, continue checking coverage in the center. A transient
        // replacement here must cancel even if it goes away before motion resumes.
        guard enabled, gesture.phase == .scrolling, initialInterval > 0 else { return }
        validateAndScroll(generation: generation, initialInterval: initialInterval)
    }

    private func validateAndScroll(generation token: UInt64, initialInterval: TimeInterval) {
        guard validationWork == nil, let target else { return }
        guard target.applicationIsValid else { cancel(reason: "target app invalid"); return }
        let requestedAt = timing.now()
        let indicator = indicatorVisible ? self.indicator?.evidence : nil
        let work = DispatchWorkItem { @Sendable [weak self] in
            let valid = target.windowIsValid(indicator)
            DispatchQueue.main.async {
                guard let self, token == self.generation else { return }
                self.validationWork = nil
                guard indicator == (self.indicatorVisible ? self.indicator?.evidence : nil) else { return }
                guard valid, target.applicationIsValid else { self.debugLog("active window validation failed"); self.cancel(reason: "target window invalid"); return }
                guard self.enabled, self.gesture.phase == .scrolling, initialInterval > 0,
                      self.missingReleaseSince == nil,
                      self.buttonDown(), self.trusted() else { return }
                guard (0..<0.1).contains(self.timing.now() - requestedAt) else {
                    self.frameClock.reset()
#if DEBUG
                    if !self.debugStaleValidationReported {
                        self.debugStaleValidationReported = true
                        self.debugLog("scroll skipped: stale validation")
                    }
#endif
                    return
                }
                // Re-read current intent after validation; dead-zone return and cancellation
                // clear both smoothing and fractional travel before any event can be posted.
                guard self.gesture.velocity != .zero else { self.frameClock.reset(); return }
                let elapsed = self.frameClock.advance(at: self.timing.now(),
                                                      initialInterval: initialInterval)
                guard elapsed > 0 else { return }
                let delta = self.gesture.scrollDelta(elapsed: elapsed)
                self.postScroll(delta: delta, target: target)
            }
        }
        validationWork = work
        worker.async(execute: work)
    }

    private func cancelValidationWork() {
        // Cancelled queued jobs never begin AX work. A job already executing keeps its timeout,
        // and generation checks reject its result. Rapid gestures cannot accumulate stale probes.
        validationWork?.cancel()
        validationWork = nil
    }

    private func postScroll(delta: ScrollDelta, target: MiddleScrollTarget) {
        guard permissionWatchdog?.allowsInput == true else { permissionLost(); return }
        let dx = -delta.x
        let dy = -delta.y
        guard dx != 0 || dy != 0 else { return }
        guard let template = sequence?.down,
              let event = MiddleScrollEventRouting.scrollEvent(template: template, deltaX: dx, deltaY: dy,
                                                               processID: target.processID, windowID: target.windowID,
                                                               anchor: target.anchor,
                                                               timestamp: UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)) else {
#if DEBUG
            if !debugEmissionReported { debugEmissionReported = true; debugLog("scroll construction failed") }
#endif
            return
        }
        guard permissionWatchdog?.performIfAllowed({ post(event, target.processID); return true }) == true else { return }
#if DEBUG
        if !debugEmissionReported { debugEmissionReported = true; debugLog("scroll posted") }
#endif
    }

    private func scheduleReplay(_ token: UInt64) {
        guard let pending = replay, pending.fresh(at: timing.now()) else { completeReplay(token); return }
        timing.schedule(pending.releasedAt + 0.25 - timing.now()) { [weak self] in self?.completeReplay(token) }
        DispatchQueue.main.async { [weak self] in self?.validateReplay(token) }
    }

    private func validateReplay(_ token: UInt64) {
        guard let pending = replay, pending.generation == token else { return }
        guard enabled, pending.fresh(at: timing.now()), permissionWatchdog?.allowsInput == true,
              let target = pending.prepared ?? resolve(pending.sequence, pending.pin.window, pending.pin.app, exclusions),
              target.applicationIsValid else { completeReplay(token); return }
        let released = pending.releasedAt
        let now = timing.now
        let work = DispatchWorkItem { @Sendable [weak self] in
            let valid = (0...0.25).contains(now() - released) && target.windowIsValid(nil)
            DispatchQueue.main.async {
                self?.completeReplay(token, validated: valid ? target : nil)
            }
        }
        validationWork = work
        worker.async(execute: work)
    }

    private func cancelReplay() {
        if let token = replay?.generation { completeReplay(token) }
    }

    /// Take the matching receipt before calling out. Late checks and timers cannot
    /// take a replacement, and all failures complete with no original release.
    private func completeReplay(_ token: UInt64, validated target: MiddleScrollTarget? = nil) {
        guard let pending = replay, pending.generation == token else { return }
        replay = nil
        cancelValidationWork()
        var posted = false
        defer {
            if let receipt = pending.receipt { onMiddleClickFinished?(receipt, posted ? pending.release : nil) }
            inputFinished()
        }
        guard let target, enabled, token == generation, pending.fresh(at: timing.now()),
              target.applicationIsValid else { return }
        guard let gate = permissionWatchdog, gate.allowsInput, trusted() else { permissionLost(); return }
        let down = pending.sequence.down
        guard let first = makeEvent(down, down, target.processID, target.windowID, target.anchor),
              let second = makeEvent(pending.release, down, target.processID, target.windowID, target.anchor),
              target.applicationIsValid, enabled, token == generation else { return }
        posted = gate.performIfAllowed {
            guard pending.fresh(at: timing.now()) else { return false }
            post(first, target.processID)
            post(second, target.processID)
            return true
        }
    }

    private func discardMiddleClick() {
        guard let token = middleClickToken else { return }
        middleClickToken = nil
        onMiddleClickFinished?(token, nil)
    }

    private func finishSequence() {
        cancelReplay()
        discardMiddleClick()
        pin = nil
        generation &+= 1
        sequence = nil
        missingReleaseSince = nil
        target = nil
        cancelValidationWork()
        gesture.reset()
        hideIndicator()
        stopTimer()
        inputFinished()
    }

    /// Subscribe to the input that can cancel a gesture. Without it the press stays native.
    private func holdInput() -> Bool {
        guard !holdingInput else { return true }
        guard let gate = permissionWatchdog, gate.performIfAllowed({ input?.setHeld(true) ?? true }) else {
            debugLog("down bypass: held input unavailable")
            // The watchdog reports a revoked permission itself.
            if permissionWatchdog?.wasRevoked != true {
                stopImmediately()
                onFailure?()
            }
            return false
        }
        holdingInput = true
        gate.watch(closely: true)
        return true
    }

    /// Wait for the next turn of the main queue. macOS may still expect an answer from the tap
    /// that is running now, and a second press can arrive before the first one is settled.
    private func inputFinished() {
        removeTapsIfIdle()
        guard holdingInput, sequence == nil, replay == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.holdingInput, self.sequence == nil, self.replay == nil else { return }
            self.holdingInput = false
            self.permissionWatchdog?.performIfAllowed { self.input?.setHeld(false) ?? true }
            self.permissionWatchdog?.watch(closely: false)
        }
    }

    private func removeTapsIfIdle() { if !enabled && sequence == nil { removeTaps() } }
    private func removeTaps() {
        // Closes the native ports before anything else, so input flows even if UI cleanup is slow.
        permissionWatchdog?.invalidate()
        permissionWatchdog = nil
        input = nil
        holdingInput = false
        recovering = false
    }

    private func refreshEligibleProcesses() {
        applications.removeAll()
        eligibleProcesses = Set(NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  app.activationPolicy == .regular, !app.isTerminated,
                  let bundleID = app.bundleIdentifier, !exclusions.contains(bundleID.lowercased()) else { return nil }
            applications[app.processIdentifier] = app
            return app.processIdentifier
        })
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshEligibleProcesses() }
            })
        }
    }
    private func removeObservers() {
        applications.removeAll()
        eligibleProcesses.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
    }

    private func hideIndicator() {
        guard indicatorVisible else { return }
        indicatorVisible = false
        indicator?.hide()
    }

    private func showIndicator(at point: ScrollPoint) {
        if indicator == nil { indicator = MiddleScrollIndicator() }
        indicatorVisible = true
        indicator?.show(at: point)
    }
}
