import Foundation

/// macOS switches off a tap whose process answers too slowly, for example while the Mac wakes up.
/// Recover from an isolated stall. Another one soon after means something is wrong, so stop and
/// let the user decide.
struct TapRecovery {
    static let settledAfter: TimeInterval = 60
    private var lastAttempt: TimeInterval?

    mutating func shouldRetry(enabled: Bool, trusted: Bool, now: TimeInterval) -> Bool {
        guard enabled, trusted, now.isFinite else { return false }
        if let lastAttempt, !(now - lastAttempt >= Self.settledAfter) { return false }
        lastAttempt = now
        return true
    }
}
