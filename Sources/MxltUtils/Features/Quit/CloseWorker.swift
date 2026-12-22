import AppKit
import CallQuitsCore
import os

/// The monitor gets only the process handle and the properties needed for policy.
struct CloseProof: Sendable {
    let application: NSRunningApplication
    let trigger: CloseTrigger
    let allowsApplicationHide: Bool

    init(_ hit: AccessibilityClient.Hit) {
        application = hit.application
        trigger = hit.trigger
        allowsApplicationHide = hit.allowsApplicationHide
    }
}

enum ReleaseResult: Sendable {
    case hit(CloseProof), miss, expired
}

/// Only the serial queue touches the client or retained AX hits. The small locked
/// mailbox is the sole cross-queue state. Never hold its lock across IPC or callbacks.
final class CloseWorker: @unchecked Sendable {
    typealias Change = @MainActor @Sendable (CloseCancellationReason) -> Void
    typealias Observe = @Sendable (AccessibilityClient.Hit, Bool, @escaping Change) -> (any CloseObservation)?
    typealias Watch = @Sendable (pid_t, @escaping Change) -> (any CloseObservation)?
    typealias Candidate = (hit: CloseProof, observation: any CloseObservation, processID: pid_t, bundleIdentifier: String?)
    typealias Decision = @MainActor @Sendable (CloseDecision, TimeInterval, Bool) -> Void

    /// What a look at the front app found, before any ⌘W.
    enum Preparation: Sendable {
        case ready(Candidate)
        /// No window ⌘W could close yet. The observation reports the next one.
        case waiting(any CloseObservation)
        /// The app didn't answer in time, or can't be observed.
        case unavailable
    }

    struct Press: Sendable {
        let point: CGPoint
        let eventTime: TimeInterval
        let targetPID: pid_t
        let includingTabs: Bool
        let middleClick: Bool
        let includingDialogCancel: Bool
        let verifiedHostedPanel: Bool
    }

    private struct Mailbox {
        var generation: UInt64 = 0
        var candidate: UInt64 = 0
        var latest: (@Sendable () -> Void)?
        var scheduled = false
    }

    private let mailbox = OSAllocatedUnfairLock(initialState: Mailbox())
    private let queue: DispatchQueue
    private let now: @Sendable () -> TimeInterval
    private let candidateCapture: (@Sendable (TimeInterval, pid_t) throws -> AccessibilityClient.Hit?)?
    private let capture: (@Sendable (Press) -> AccessibilityClient.Hit?)?
    private let observe: Observe
    private let watch: Watch
    private let makeClient: @Sendable () -> AccessibilityClient
    private lazy var client = makeClient()
    private var candidate: (token: UInt64, hit: AccessibilityClient.Hit)?
    private var active: AccessibilityClient.Hit?
    private var downTime: TimeInterval = 0
    private var capturedAt: TimeInterval = 0
    private var hitTestAt: TimeInterval = 0

    init(queue: DispatchQueue = DispatchQueue(label: "com.mxlted.mxlt-utils.quit.accessibility", qos: .userInitiated),
         now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         makeClient: (@Sendable () -> AccessibilityClient)? = nil,
         observe: @escaping Observe = { CloseWindowObservation(hit: $0, watchFocus: $1, onChange: $2) },
         watch: @escaping Watch = { CloseWindowObservation(waitingFor: $0, onChange: $1) },
         candidateCapture: (@Sendable (TimeInterval, pid_t) throws -> AccessibilityClient.Hit?)? = nil,
         capture: (@Sendable (Press) -> AccessibilityClient.Hit?)? = nil) {
        self.queue = queue
        self.now = now
        self.makeClient = makeClient ?? { AccessibilityClient(uptime: now) }
        self.observe = observe
        self.watch = watch
        self.candidateCapture = candidateCapture
        self.capture = capture
    }

    private func current(_ token: UInt64) -> Bool { mailbox.withLock { $0.generation == token } }
    private func currentCandidate(_ token: UInt64) -> Bool { mailbox.withLock { $0.candidate == token } }

    func cancelCandidate(generation: UInt64) {
        mailbox.withLock { $0.candidate = generation; $0.latest = nil }
        queue.async {
            if self.candidate?.token != generation, self.currentCandidate(generation) { self.candidate = nil }
        }
    }

    func prepareCandidate(targetPID: pid_t, generation: UInt64, onChange: @escaping Change,
                          completion: @escaping @MainActor @Sendable (Preparation) -> Void) {
        let requested = now()
        let schedule = mailbox.withLock { state -> Bool in
            guard state.candidate == generation else { return false }
            state.latest = { [weak self] in
                guard let self, self.currentCandidate(generation) else { return }
                let result = (try? self.prepare(targetPID, requested: requested, generation: generation,
                                                onChange: onChange)) ?? .unavailable
                DispatchQueue.main.async { if self.currentCandidate(generation) { completion(result) } }
            }
            guard !state.scheduled else { return false }
            state.scheduled = true
            return true
        }
        if schedule {
            queue.async {
                let latest = self.mailbox.withLock { state -> (@Sendable () -> Void)? in
                    defer { state.latest = nil; state.scheduled = false }
                    return state.latest
                }
                latest?()
            }
        }
    }

    private func prepare(_ targetPID: pid_t, requested: TimeInterval, generation: UInt64,
                         onChange: @escaping Change) throws -> Preparation {
        guard now() - requested < 0.5 else { return .unavailable }
        var hit = try shortcutWindow(targetPID, at: requested)
        if hit == nil {
            // Listen before looking once more, so a window that opens in between isn't missed.
            guard currentCandidate(generation), let watch = watch(targetPID, onChange) else { return .unavailable }
            hit = try shortcutWindow(targetPID, at: now())
            if hit == nil { return .waiting(watch) }
        }
        guard currentCandidate(generation), let hit, let observation = observe(hit, true, onChange),
              currentCandidate(generation) else { return .unavailable }
        candidate = (generation, hit)
        return .ready((CloseProof(hit), observation, targetPID, hit.application.bundleIdentifier))
    }

    private func shortcutWindow(_ targetPID: pid_t, at time: TimeInterval) throws -> AccessibilityClient.Hit? {
        if let candidateCapture { return try candidateCapture(time, targetPID) }
        return try client.shortcutWindow(eventTime: time, targetPID: targetPID)
    }

    /// A key press can consume only the exact pre-key observation. Never retarget
    /// an already handled shortcut to whatever window happens to be focused later.
    func takeCandidate(_ token: UInt64, generation: UInt64,
                       completion: @escaping @MainActor @Sendable (AccessibilityClient.ShortcutMatch) -> Void) {
        queue.async {
            guard self.current(generation) else { return }
            guard let candidate = self.candidate, candidate.token == token else {
                DispatchQueue.main.async { if self.current(generation) { completion(.invalid) } }
                return
            }
            self.candidate = nil
            let match = self.client.shortcutMatch(candidate.hit)
            guard self.current(generation) else { return }
            if match != .invalid { self.active = candidate.hit }
            DispatchQueue.main.async { if self.current(generation) { completion(match) } }
        }
    }

    func cancel(generation: UInt64) {
        mailbox.withLock { $0.generation = generation }
        queue.async { self.active = nil }
    }

    func mouseDown(_ press: Press, generation: UInt64) {
        queue.async {
            guard self.current(generation) else { return }
            self.active = nil
            let start = self.now()
            guard start >= press.eventTime, start - press.eventTime < 0.5 else { return }
            let hit: AccessibilityClient.Hit?
            if let capture = self.capture {
                hit = capture(press)
                self.hitTestAt = start
            } else {
                hit = self.client.closeButton(at: press.point, eventTime: press.eventTime, targetPID: press.targetPID,
                    includingTabs: press.includingTabs, middleClick: press.middleClick,
                    includingDialogCancel: press.includingDialogCancel, verifiedHostedPanel: press.verifiedHostedPanel)
                self.hitTestAt = self.client.hitTestAt
            }
            guard self.current(generation), let hit,
                  !press.verifiedHostedPanel || hit.trigger == .dialogCancel else { return }
            self.capturedAt = self.now()
            self.downTime = press.eventTime
            self.active = hit
        }
    }

    func mouseUp(point: CGPoint, eventTime: TimeInterval, generation: UInt64, force: Bool = false,
                 completion: @escaping @MainActor @Sendable (ReleaseResult) -> Void) {
        queue.async {
            guard self.current(generation) else { return }
            let age = self.now() - eventTime
            let result: ReleaseResult
            if !age.isFinite || !(0...0.8).contains(age) {
                result = .expired
            } else if let hit = self.active, eventTime >= self.downTime,
                      eventTime - self.downTime <= CloseGesture.maximumDuration,
                      self.hitTestAt <= eventTime, (!force || self.capturedAt <= eventTime),
                      hit.buttonFrame.contains(point) {
                result = .hit(CloseProof(hit))
            } else {
                result = .miss
            }
            DispatchQueue.main.async { if self.current(generation) { completion(result) } }
        }
    }

    func prepareObservation(generation: UInt64, onChange: @escaping Change,
                            completion: @escaping @MainActor @Sendable ((any CloseObservation)?) -> Void) {
        queue.async {
            guard self.current(generation), let hit = self.active else { return }
            let observation = self.observe(hit, false, onChange)
            DispatchQueue.main.async { if self.current(generation) { completion(observation) } }
        }
    }

    func confirm(behavior: CloseBehavior, generation: UInt64, deadline: TimeInterval,
                 completion: @escaping Decision) {
        queue.async {
            guard self.current(generation), let hit = self.active else { return }
            let session = CloseSession(behavior: behavior, startedAt: self.now(),
                                       allowsApplicationHide: hit.allowsApplicationHide)
            self.poll(session: session, generation: generation, deadline: deadline, completion: completion)
        }
    }

    private func poll(session: CloseSession, generation: UInt64, deadline: TimeInterval,
                      recovery: DialogCloseReadRecovery = DialogCloseReadRecovery(),
                      completion: @escaping Decision) {
        guard current(generation), let hit = active, now() < deadline else { return }
        var session = session
        let snapshot = client.snapshot(for: hit)
        guard current(generation) else { return }
        var recovery = recovery
        let retry = recovery.prepareRetry(session: &session, verifiedHostedPanel: hit.verifiedHostedPanel,
                                          trigger: hit.trigger, snapshot: snapshot, error: client.snapshotError)
        if !retry {
            let checkedAt = now()
            let decision = session.evaluate(snapshot: snapshot, now: checkedAt)
            if decision != .wait {
                DispatchQueue.main.async {
                    if self.current(generation) { completion(decision, checkedAt, snapshot.applicationHidden) }
                }
                return
            }
        }
        guard current(generation), now() < deadline else { return }
        queue.asyncAfter(deadline: .now() + 0.1) { [session, recovery] in
            self.poll(session: session, generation: generation, deadline: deadline,
                      recovery: recovery, completion: completion)
        }
    }
}
