import AppKit
import SwiftUI
import MxltCore

@main
struct MxltUtilsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = UtilityModel.shared
    var body: some Scene {
        MenuBarExtra {
            UtilityMenu(model: model, showSettings: delegate.showSettings)
                .labelStyle(.titleAndIcon)
        } label: {
            Group {
                if model.paused {
                    Image(systemName: "pause.circle.fill")
                } else {
                    Image(nsImage: Self.menuMark)
                }
            }
            .accessibilityLabel("mxlt-utils: \(model.status)")
        }.menuBarExtraStyle(.menu)
    }

    /// Keep the cursor head and the three rounded arms distinct at menu-bar size.
    private static let menuMark: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            let cross = NSBezierPath()
            cross.lineWidth = 3.4
            cross.lineCapStyle = .round
            cross.move(to: NSPoint(x: 5, y: 5))
            cross.line(to: NSPoint(x: 14.4, y: 14.4))
            cross.move(to: NSPoint(x: 3.8, y: 14.4))
            cross.line(to: NSPoint(x: 14.4, y: 3.8))
            cross.stroke()

            let pointer = NSBezierPath()
            pointer.move(to: NSPoint(x: 1.4, y: 1.4))
            pointer.line(to: NSPoint(x: 8.1, y: 3.8))
            pointer.line(to: NSPoint(x: 5.8, y: 5.2))
            pointer.line(to: NSPoint(x: 3.3, y: 8.3))
            pointer.close()
            pointer.lineJoinStyle = .round
            pointer.lineWidth = 0.9
            pointer.fill()
            pointer.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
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
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 688, height: 628),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        let initialFrame = panel.frame
        panel.title = "mxlt-utils"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.isReleasedWhenClosed = false
        // SwiftUI accounts for the title bar during sizing even though the
        // background and toolbar draw beneath it. Subtract the actual inset once.
        let minimum = NSSize(width: 640, height: 530)
        let titleBar = panel.frame.height - panel.contentLayoutRect.height
        let content = NSSize(width: minimum.width, height: minimum.height - titleBar)
        let host = NSHostingController(rootView:
            SettingsView(model: model, minimumContentSize: content, selection: selection))
        panel.contentViewController = host
        panel.minSize = minimum
        panel.setFrame(initialFrame, display: false)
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
