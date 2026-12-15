import AppKit
import MxltCore
import SwiftUI

@MainActor
final class ScrollModel: ObservableObject {
    private let defaults: UserDefaults
    var onEnabledChange: (() -> Void)?
    var onExclusionsChange: (() -> Void)?
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "scroll.enabled")
            onEnabledChange?()
        }
    }
    @Published var sensitivity: Double {
        didSet {
            let value = ScrollSettings(sensitivity: sensitivity).sensitivity
            if sensitivity != value { sensitivity = value }
            defaults.set(value, forKey: "scroll.sensitivity")
        }
    }
    @Published var deadZone: Double {
        didSet {
            let value = ScrollSettings(deadZone: deadZone).deadZone
            if deadZone != value { deadZone = value }
            defaults.set(value, forKey: "scroll.deadZone")
        }
    }
    @Published var reversed: Bool { didSet { defaults.set(reversed, forKey: "scroll.reversed") } }
    @Published var smooth: Bool { didSet { defaults.set(smooth, forKey: "scroll.smooth") } }
    @Published private(set) var needsExceptionReview: Bool

    func confirmExceptions() {
        guard needsExceptionReview,
              SavedExceptions.recover(exclusions, defaults: defaults, key: "scroll.exclusions") else { return }
        needsExceptionReview = false
        onEnabledChange?()
    }

    @Published var exclusions: [AppException] {
        didSet {
            guard !needsExceptionReview, exclusions != oldValue else { return }
            if let data = try? JSONEncoder().encode(exclusions) { defaults.set(data, forKey: "scroll.exclusions") }
            onExclusionsChange?()
        }
    }
    var excludedBundleIDs: Set<String> { Set(exclusions.map { $0.bundleID.lowercased() }) }
    @Published var status = "Off"
    var settings: ScrollSettings {
        ScrollSettings(sensitivity: sensitivity, deadZone: deadZone, reversed: reversed,
                       smooth: smooth)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["scroll.sensitivity": 1.0, "scroll.deadZone": 8.0,
                                     "scroll.smooth": true])
        enabled = defaults.storedFlag("scroll.enabled")
        let savedSettings = ScrollSettings(sensitivity: defaults.double(forKey: "scroll.sensitivity"),
                                           deadZone: defaults.double(forKey: "scroll.deadZone"),
                                           reversed: defaults.storedFlag("scroll.reversed"))
        sensitivity = savedSettings.sensitivity
        deadZone = savedSettings.deadZone
        reversed = savedSettings.reversed
        smooth = defaults.storedFlag("scroll.smooth")
        if defaults.double(forKey: "scroll.sensitivity") != savedSettings.sensitivity {
            defaults.set(savedSettings.sensitivity, forKey: "scroll.sensitivity")
        }
        if defaults.double(forKey: "scroll.deadZone") != savedSettings.deadZone {
            defaults.set(savedSettings.deadZone, forKey: "scroll.deadZone")
        }
        let saved = SavedExceptions(defaults, key: "scroll.exclusions", initial: [
            AppException(bundleID: "org.blenderfoundation.blender", name: "Blender")
        ])
        exclusions = saved.rows
        needsExceptionReview = saved.needsReview
    }

    func addException() {
        let chosen = AppException.choose(title: "Keep middle-drag unchanged",
                                         message: "Middle scrolling will leave these apps alone.")
        exclusions.addApplications(chosen)
    }
}
