import AppKit
import MxltCore

/// Captures only original native routing evidence. Missing metadata leaves input untouched.
struct MiddleScrollSequence {
    let down: CGEvent
    let processID: pid_t
    let windowID: CGWindowID
    let anchor: ScrollPoint
    let timestamp: TimeInterval

    init?(event: CGEvent) {
        let pid = event.getIntegerValueField(.eventTargetUnixProcessID)
        let handler = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
        let window = handler > 0 ? handler : event.getIntegerValueField(.mouseEventWindowUnderMousePointer)
        guard pid > 1, pid <= Int64(Int32.max), pid != Int64(ProcessInfo.processInfo.processIdentifier),
              window > 0, window <= Int64(UInt32.max), let copy = event.copy() else { return nil }
        down = copy
        processID = pid_t(pid)
        windowID = CGWindowID(window)
        anchor = ScrollPoint(x: event.location.x, y: event.location.y)
        timestamp = TimeInterval(event.timestamp) / 1_000_000_000
    }
}

/// Capture only the stamped surface on down. A first sample taken after up
/// would allow a fast click to follow a moved menu or a re-leveled window.
extension MiddleScrollSequence {
    func pinWindow() -> MiddleScrollWindowSnapshot? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]] else { return nil }
        let matching = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.int64Value == Int64(windowID) }
        guard matching.count == 1 else { return nil }
        return MiddleScrollWindowSnapshot(window: matching[0], processID: processID, windowID: windowID, anchor: anchor)
    }
}

struct MiddleScrollTarget: Sendable {
    let processID: pid_t
    let windowID: CGWindowID
    let anchor: ScrollPoint
    let appCheck: @MainActor @Sendable () -> Bool
    let windowIsValid: @Sendable (IndicatorEvidence?) -> Bool

    @MainActor var applicationIsValid: Bool { appCheck() }

    @MainActor
    static func resolve(_ sequence: MiddleScrollSequence, pin: MiddleScrollWindowSnapshot,
                        application: NSRunningApplication?, exclusions: Set<String>) -> Self? {
        guard let app = application, let bundle = app.bundleIdentifier,
              !exclusions.contains(bundle.lowercased()), app.activationPolicy == .regular else { return nil }
        let pid = sequence.processID
        let route = ScrollWindowRoute(sequence, pin: pin)
        return Self(processID: pid, windowID: sequence.windowID, anchor: sequence.anchor, appCheck: {
            !app.isTerminated && !app.isHidden && app.processIdentifier == pid &&
            app.bundleIdentifier == bundle && app.isFinishedLaunching && app.activationPolicy == .regular &&
            NSRunningApplication(processIdentifier: pid) == app
        }, windowIsValid: { route.windowIsValid($0) })
    }
}

/// Only this immutable routing evidence goes to the validation queue.
private struct ScrollWindowRoute: Sendable {
    let processID: pid_t
    let windowID: CGWindowID
    let anchor: ScrollPoint
    let initialBounds: CGRect
    let initialLayer: Int
    let systemCanvases: [pid_t: Int]
    let displayBounds: [CGRect]

    @MainActor
    init(_ sequence: MiddleScrollSequence, pin: MiddleScrollWindowSnapshot) {
        processID = sequence.processID
        windowID = sequence.windowID
        anchor = sequence.anchor
        initialBounds = pin.bounds
        initialLayer = pin.layer
        var canvases: [pid_t: Int] = [:]
        for (bundleID, layer) in ["com.apple.dock": 20, "com.apple.notificationcenterui": 21] {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { !$0.isTerminated }
            if running.count == 1 { canvases[running[0].processIdentifier] = layer }
        }
        systemCanvases = canvases
        let screens = NSScreen.screens
        let top = screens.first?.frame.maxY ?? 0
        displayBounds = screens.map { screen in
            CGRect(x: screen.frame.minX, y: top - screen.frame.maxY,
                   width: screen.frame.width, height: screen.frame.height)
        }
    }

    func windowIsValid(_ indicator: IndicatorEvidence?) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return MiddleScrollWindowRouting.isValid(windows: windows, processID: processID,
                                                windowID: windowID, initialBounds: initialBounds,
                                                initialLayer: initialLayer,
                                                anchor: anchor, ownProcessID: ProcessInfo.processInfo.processIdentifier,
                                                indicator: indicator, systemCanvases: systemCanvases, displayBounds: displayBounds,
                                                isCursorOwner: MiddleScrollCursorOwner.isWindowServer,
                                                hitProcessAtAnchor: hitProcessAtAnchor)
    }

    private func hitProcessAtAnchor() -> pid_t? {
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementSetMessagingTimeout(system, 0.12) == .success else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(anchor.x), Float(anchor.y), &hit) == .success,
              let hit else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(hit, &owner) == .success else { return nil }
        return owner
    }
}
