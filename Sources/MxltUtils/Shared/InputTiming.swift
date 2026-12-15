import Foundation

/// Monotonic deadlines shared by the native input adapters. Tests drive time and
/// delayed main-actor callbacks independently of the worker queues.
struct InputTiming {
    var now: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var schedule: @MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: action)
    }
}
