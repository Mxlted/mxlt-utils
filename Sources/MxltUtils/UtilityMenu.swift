import SwiftUI

/// A native menu keeps the current app in front while choosing its exceptions.
struct UtilityMenu: View {
    @ObservedObject var model: UtilityModel
    let showSettings: () -> Void

    var body: some View {
        Text("mxlt-utils · \(model.status)")
        Toggle(isOn: Binding(get: { model.quit.enabled }, set: { model.quit.enabled = $0 })) {
            Label("Quit on Close", systemImage: SettingsSection.quit.icon)
        }
        .help(model.quitStatus)
        Toggle(isOn: Binding(get: { model.scroll.enabled }, set: { model.scroll.enabled = $0 })) {
            Label("Middle scrolling", systemImage: SettingsSection.scroll.icon)
        }
        .help(model.scroll.status)
        Toggle(isOn: Binding(get: { model.eject.enabled }, set: { model.eject.enabled = $0 })) {
            Label("Auto-eject installers", systemImage: "eject")
        }
        .help("Eject an installer DMG when its last Finder window or tab closes.")
        Button(model.paused ? "Resume features" : "Pause all features",
               systemImage: model.paused ? "play.fill" : "pause.fill") { model.paused.toggle() }

        if model.accessNeeded || model.inputAccessNeedsRetry || model.canRetry || model.eject.needsAttention {
            Divider()
            if model.eject.needsAttention { FinderAccessActions(model: model.eject) }
            if model.accessNeeded {
                Button("Allow Accessibility…", systemImage: "hand.raised") { model.system.requestAccessibility() }
            }
            if model.accessNeeded || model.inputAccessNeedsRetry {
                Button("Open Accessibility Settings…", systemImage: "gearshape.2") { model.system.openAccessibilitySettings() }
                Button("Check again", systemImage: "arrow.clockwise") { model.refresh() }
            }
            if model.canRetry {
                Button("Retry monitoring", systemImage: "arrow.triangle.2.circlepath") { model.retry() }
            }
        }
        if let target = model.menuApplication {
            Divider()
            let app = target.exception
            if model.hasAmbiguousName(app) { Text(app.bundleID) }
            if target.protectedFromQuit {
                Text("\(app.name) is always kept running")
            } else {
                Toggle("Keep \(app.name) running", isOn: Binding(
                    get: { model.quit.isExcluded(app.bundleID) },
                    set: { model.quit.exclusions.setExcluded($0, application: app) }
                )).disabled(model.quit.needsExceptionReview)
            }
            Toggle("Disable middle scrolling in \(app.name)", isOn: Binding(
                get: { model.scroll.exclusions.contains(bundleID: app.bundleID) },
                set: { model.scroll.exclusions.setExcluded($0, application: app) }
            )).disabled(model.scroll.needsExceptionReview)
        }
        Divider()
        Button("Settings…", systemImage: "gearshape", action: showSettings).keyboardShortcut(",")
        Button("Quit mxlt-utils", systemImage: "power") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
