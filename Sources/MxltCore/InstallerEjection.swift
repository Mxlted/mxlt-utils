import Foundation

/// A Finder window or tab keeps its ID when you browse to a different folder.
/// Only the disappearance of the last matching ID starts a close confirmation.
public struct InstallerEjection: Sendable {
    private var open: Set<Int32> = []
    private var lastSample: TimeInterval?
    private var closedAt: TimeInterval?

    public init() {}

    /// A window shows the installer, or its close is being confirmed.
    public var isTracking: Bool { !open.isEmpty }

    /// Every check asks Finder several questions. Ask twice a second while a close matters, and
    /// less and less often until a window shows an installer.
    public static func pause(after previous: TimeInterval, tracking: Bool) -> TimeInterval {
        tracking ? 0.5 : min(previous * 1.5, 2.5)
    }

    public mutating func observe(openIDs: Set<Int32>, allIDs: Set<Int32>,
                                 inUse: @autoclosure () -> Bool, now: TimeInterval) -> Bool {
        guard now.isFinite, openIDs.isSubset(of: allIDs) else {
            self = Self()
            return false
        }
        if let lastSample, now < lastSample || now - lastSample > 3 { self = Self() }
        lastSample = now
        if !openIDs.isEmpty {
            open = openIDs
            closedAt = nil
            return false
        }
        guard !open.isEmpty, open.isDisjoint(with: allIDs) else {
            // Navigation, including switching a tab to a different disk.
            open = []
            closedAt = nil
            return false
        }
        if inUse() {
            closedAt = nil
            return false
        }
        guard let closedAt else {
            self.closedAt = now
            return false
        }
        guard now - closedAt >= 1 else { return false }
        self = Self()
        return true
    }
}
