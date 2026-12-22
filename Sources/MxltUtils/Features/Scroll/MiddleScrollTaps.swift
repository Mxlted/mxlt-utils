import ApplicationServices

/// The input middle scrolling can hold back. Tests substitute a recorder.
@MainActor
protocol MiddleScrollInput: AnyObject {
    /// Every tap that should be on is on.
    var isOn: Bool { get }
    /// Adds or drops pointer moves, keys and the other mouse buttons.
    /// Returns false if macOS did not make the change.
    func setHeld(_ held: Bool) -> Bool
    /// Turns on whatever should be on, at the start and after a timeout.
    func resume() -> Bool
}

/// macOS holds every event a filtering tap subscribes to until this process answers, whether or
/// not the answer matters. Only other-button events are subscribed to all the time. They include
/// the release and drags, so no click or scroll depends on how soon the second tap comes on.
@MainActor
final class MiddleScrollTaps: MiddleScrollInput {
    static let buttonTypes: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
    static let heldTypes: [CGEventType] = [.mouseMoved, .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]

    private let button: FilterTap
    private let held: FilterTap
    private var holding = false
    /// Closes both taps for good. The permission watchdog calls this off the main thread.
    let close: @Sendable () -> Void

    init?(callback: @escaping CGEventTapCallBack, context: UnsafeMutableRawPointer) {
        guard let button = FilterTap(Self.buttonTypes, callback: callback, context: context) else { return nil }
        guard let held = FilterTap(Self.heldTypes, callback: callback, context: context) else {
            button.close()
            return nil
        }
        self.button = button
        self.held = held
        close = {
            held.close()
            button.close()
        }
    }

    var isOn: Bool { button.isOn && (!holding || held.isOn) }

    func setHeld(_ on: Bool) -> Bool {
        holding = on
        return held.set(on)
    }

    func resume() -> Bool { button.set(true) && (!holding || held.set(true)) }
}

/// One filtering tap on the main run loop, created switched off. Core Graphics and Core Foundation
/// allow its port to be switched and invalidated from any thread.
private final class FilterTap: @unchecked Sendable {
    private let port: CFMachPort

    init?(_ types: [CGEventType], callback: @escaping CGEventTapCallBack, context: UnsafeMutableRawPointer) {
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback, userInfo: context) else { return nil }
        // macOS starts a new tap switched on, before anything is there to answer it.
        CGEvent.tapEnable(tap: port, enable: false)
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    var isOn: Bool { CGEvent.tapIsEnabled(tap: port) }

    func set(_ on: Bool) -> Bool {
        CGEvent.tapEnable(tap: port, enable: on)
        return isOn == on
    }

    /// Switch off first so input flows again at once. Invalidating also removes the run-loop source.
    func close() {
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
    }
}
