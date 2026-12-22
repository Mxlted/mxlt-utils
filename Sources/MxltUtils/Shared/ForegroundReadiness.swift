import AppKit

/// An app comes to the front while macOS still reports it as launching, or as hidden after ⌘H.
/// It can't be quit yet, so this reports when it is ready.
///
/// The app is kept until its observers are gone, because macOS crashes when a running application
/// is released while something still observes it.
final class ForegroundReadiness {
    let app: NSRunningApplication
    private let observations: [NSKeyValueObservation]

    /// Returns nil for an app that is ready now.
    @MainActor
    init?(_ app: NSRunningApplication?, onReady: @escaping @MainActor @Sendable (NSRunningApplication) -> Void) {
        guard let app, !Self.isReady(app) else { return nil }
        self.app = app
        let check: @Sendable (NSRunningApplication) -> Void = { app in
            if Self.isReady(app) { DispatchQueue.main.async { onReady(app) } }
        }
        // Both only change between turns of the main run loop, so nothing is missed in here.
        observations = [
            app.observe(\.isFinishedLaunching) { @Sendable app, _ in check(app) },
            app.observe(\.isHidden) { @Sendable app, _ in check(app) }
        ]
    }

    deinit { observations.forEach { $0.invalidate() } }

    private static func isReady(_ app: NSRunningApplication) -> Bool { app.isFinishedLaunching && !app.isHidden }
}
