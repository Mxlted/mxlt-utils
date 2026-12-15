import ApplicationServices
import CallQuitsCore
import Foundation

protocol CloseObservation: AnyObject, Sendable {
    @MainActor var onChange: CloseWorker.Change { get set }
    @MainActor var onWindowDestroyed: (@MainActor @Sendable () -> Void)? { get set }
    @MainActor func start()
    @MainActor func stop()
}

/// Once registered, creation notifications also catch replacements between snapshots.
/// Registration is worker-only; source activation and removal are main-thread-only.
// AXObserver is configured once on the worker, then its source and relay are owned
// exclusively by the main run loop. No AX element is handed back to the monitor.
final class CloseWindowObservation: CloseObservation, @unchecked Sendable {
    @MainActor private final class Relay {
        var onChange: @MainActor @Sendable (CloseCancellationReason) -> Void
        var onWindowDestroyed: (@MainActor @Sendable () -> Void)?
        nonisolated init(_ onChange: @escaping @MainActor @Sendable (CloseCancellationReason) -> Void) { self.onChange = onChange }
    }
    private let observer: AXObserver
    private let relay: Relay
    @MainActor var onChange: @MainActor @Sendable (CloseCancellationReason) -> Void {
        get { relay.onChange }
        set { relay.onChange = newValue }
    }
    @MainActor var onWindowDestroyed: (@MainActor @Sendable () -> Void)? {
        get { relay.onWindowDestroyed }
        set { relay.onWindowDestroyed = newValue }
    }

    init?(hit: AccessibilityClient.Hit, watchFocus: Bool = false, onChange: @escaping @MainActor @Sendable (CloseCancellationReason) -> Void) {
        relay = Relay(onChange)
        var result: AXObserver?
        let error = AXObserverCreate(hit.application.processIdentifier, { _, _, notification, context in
            guard let context else { return }
            let relay = Unmanaged<Relay>.fromOpaque(context).takeUnretainedValue()
            if notification as String == kAXUIElementDestroyedNotification {
                MainActor.assumeIsolated {
                    if let onWindowDestroyed = relay.onWindowDestroyed { onWindowDestroyed() }
                    else { relay.onChange(.windowSetChanged) }
                }
                return
            }
            let reason: CloseCancellationReason
            switch notification as String {
            case kAXSheetCreatedNotification: reason = .blockingUI
            case kAXFocusedWindowChangedNotification: reason = .windowSetChanged
            default: reason = .replacementWindow
            }
            MainActor.assumeIsolated { relay.onChange(reason) }
        }, &result)
        guard error == .success, let result else { return nil }
        observer = result
        let context = Unmanaged.passUnretained(relay).toOpaque()
        guard AXObserverAddNotification(observer, hit.appElement, kAXWindowCreatedNotification as CFString, context) == .success
        else { return nil }
        // Window creation support is mandatory. Sheet support varies; snapshots also detect sheets.
        AXObserverAddNotification(observer, hit.appElement, kAXSheetCreatedNotification as CFString, context)
        if watchFocus {
            guard AXObserverAddNotification(observer, hit.appElement, kAXFocusedWindowChangedNotification as CFString, context) == .success
            else { return nil }
            guard AXObserverAddNotification(observer, hit.window, kAXUIElementDestroyedNotification as CFString, context) == .success
            else { return nil }
        }
    }

    @MainActor func start() {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    @MainActor func stop() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        relay.onWindowDestroyed = nil
        relay.onChange = { _ in }
    }
}
