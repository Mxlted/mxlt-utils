import AppKit
import SwiftUI
import MxltCore

@main
struct MxltUtilsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = UtilityModel.shared
    var body: some Scene {
        MenuBarExtra {
            Text("mxlt-utils").font(.headline)
            Text(model.status)
            Divider()
            Toggle("Quit on Close", isOn: Binding(get: { model.quit.enabled }, set: { model.quit.enabled = $0 }))
            Toggle("Middle scrolling", isOn: Binding(get: { model.scroll.enabled }, set: { model.scroll.enabled = $0 }))
            if model.quit.enabled { Text("Quit on Close · \(model.quitStatus)") }
            if model.scroll.enabled { Text("Middle scrolling · \(model.scroll.status)") }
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
            Toggle("Pause all features", isOn: $model.paused)
            if model.accessNeeded {
                Button("Allow Accessibility…") { model.system.requestAccessibility() }
            }
            if model.accessNeeded || model.inputAccessNeedsRetry {
                Button("Open Accessibility Settings…") { model.system.openAccessibilitySettings() }
                Button("Check again") { model.refresh() }
            }
            if model.canRetry { Button("Retry monitoring") { model.retry() } }
            Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
            Divider()
            Button("Quit mxlt-utils") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: model.paused ? "pause.circle" : "slider.horizontal.3")
                .accessibilityLabel("mxlt-utils: \(model.status)")
        }.menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settingsName = "MxltUtilsSettings"
    private var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        UtilityModel.shared.start()
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched"); showSettings()
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { UtilityModel.shared.refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        savePlacement()
        UtilityModel.shared.stop()
    }
    static func makeSettingsWindow(model: UtilityModel, selection: SettingsSection = .general) -> NSWindow {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 570),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        panel.title = "mxlt-utils"
        panel.isReleasedWhenClosed = false
        // A hosting controller updates the window minimum on every layout.
        // Give all panes the same minimum after subtracting the native title bar.
        let minimum = NSSize(width: 640, height: 530)
        let content = panel.contentRect(forFrameRect: NSRect(origin: .zero, size: minimum))
        panel.contentViewController = NSHostingController(rootView:
            SettingsView(model: model, minimumContentSize: content.size, selection: selection))
        panel.minSize = minimum
        return panel
    }

    func showSettings() {
        if window == nil {
            let panel = Self.makeSettingsWindow(model: UtilityModel.shared)
            Self.restoreSettingsFrame(of: panel, name: settingsName)
            window = panel
            panel.delegate = self
        } else if let window, !window.isVisible {
            Self.restoreSettingsFrame(of: window, name: settingsName)
        } else if let window {
            Self.constrain(window, saved: SettingsPlacement(frame: window.frame, display: nil))
        }
        UtilityModel.shared.refresh()
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    private static var displays: [SettingsDisplay] {
        NSScreen.screens.map {
            let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return SettingsDisplay(id: id?.uint32Value, visible: $0.visibleFrame)
        }
    }

    func windowDidMove(_ notification: Notification) { savePlacement() }
    func windowDidEndLiveResize(_ notification: Notification) { savePlacement() }
    func windowWillClose(_ notification: Notification) { savePlacement() }

    private func savePlacement() {
        guard let window, window.isVisible, !window.isMiniaturized else { return }
        Self.saveSettingsFrame(of: window, name: settingsName)
    }

    static func saveSettingsFrame(of window: NSWindow, name: NSWindow.FrameAutosaveName,
                                  defaults: UserDefaults = .standard) {
        guard let display = SettingsPlacement.screen(for: window.frame, within: displays),
              let data = try? JSONEncoder().encode(SettingsPlacement(frame: window.frame, display: display)) else { return }
        defaults.set(data, forKey: name + ".placement")
    }

    static func restoreSettingsFrame(of window: NSWindow, name: NSWindow.FrameAutosaveName,
                                     defaults: UserDefaults = .standard) {
        let saved = defaults.data(forKey: name + ".placement").flatMap {
            try? JSONDecoder().decode(SettingsPlacement.self, from: $0)
        } ?? defaults.string(forKey: "NSWindow Frame " + name).flatMap(SettingsPlacement.init(legacy:))
        // Register once, after reading the original coordinates. Do not ask AppKit
        // to perform another screen-relative restoration via setFrameUsingName.
        if window.frameAutosaveName != name { window.setFrameAutosaveName(name) }
        constrain(window, saved: saved)
    }

    private static func constrain(_ window: NSWindow, saved: SettingsPlacement?) {
        if let frame = saved?.restored(on: displays, minimum: window.minSize) {
            if window.frame != frame { window.setFrame(frame, display: false) }
        } else { window.center() }
    }
}
