import AppKit
import SwiftUI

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
            if let target = model.menuApplication {
                Divider()
                let app = target.exception
                if target.protectedFromQuit {
                    Text("\(app.name) is always kept running")
                } else {
                    Toggle("Keep \(app.name) running", isOn: Binding(
                        get: { model.quit.isExcluded(app.bundleID) },
                        set: { model.quit.exclusions.setExcluded($0, application: app) }
                    ))
                }
                Toggle("Disable middle scrolling in \(app.name)", isOn: Binding(
                    get: { model.scroll.exclusions.contains(bundleID: app.bundleID) },
                    set: { model.scroll.exclusions.setExcluded($0, application: app) }
                ))
            }
            Divider()
            Toggle("Pause all features", isOn: $model.paused)
            if !model.system.accessibilityGranted && (model.quit.enabled || model.scroll.enabled) {
                Button("Allow Accessibility…") { model.system.requestAccessibility() }
            }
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
final class AppDelegate: NSObject, NSApplicationDelegate {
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
    func applicationWillTerminate(_ notification: Notification) { UtilityModel.shared.stop() }
    func showSettings() {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 570),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            panel.title = "mxlt-utils"
            panel.minSize = NSSize(width: 640, height: 530)
            panel.isReleasedWhenClosed = false
            panel.contentViewController = NSHostingController(rootView: SettingsView(model: UtilityModel.shared))
            Self.restoreSettingsFrame(of: panel, name: "MxltUtilsSettings")
            window = panel
        }
        UtilityModel.shared.refresh()
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    static func restoreSettingsFrame(of window: NSWindow, name: NSWindow.FrameAutosaveName) {
        let restored = window.setFrameUsingName(name)
        window.setFrameAutosaveName(name)
        let frame = window.frame
        let contentTop = window.contentRect(forFrameRect: frame).maxY
        let titleBar = NSRect(x: frame.minX, y: contentTop, width: frame.width, height: frame.maxY - contentTop)
        if !restored || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(titleBar) }) {
            window.center()
        }
    }
}
