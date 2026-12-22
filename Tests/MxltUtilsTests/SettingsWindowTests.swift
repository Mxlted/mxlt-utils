import AppKit
import XCTest
import SwiftUI
@testable import MxltUtils

@MainActor
final class SettingsWindowTests: XCTestCase {
    private func window() -> NSWindow {
        _ = NSApplication.shared
        return NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
    }

    func testRestoresSavedPositionAndSize() throws {
        let previous = window()
        guard let screen = NSScreen.screens.first else { throw XCTSkip("Needs a window server with a display") }
        let name = "MxltSettingsTest-\(UUID().uuidString)"
        let restored = window()
        defer {
            restored.setFrameAutosaveName("")
            NSWindow.removeFrame(usingName: name)
        }
        let frame = NSRect(x: screen.visibleFrame.minX + 25, y: screen.visibleFrame.minY + 35,
                           width: 450, height: 310)
        previous.setFrame(frame, display: false)
        previous.saveFrame(usingName: name)
        AppDelegate.restoreSettingsFrame(of: restored, name: name)
        XCTAssertEqual(restored.frame, frame)
        XCTAssertEqual(restored.frameAutosaveName, name)
    }

    func testExactUnshownWindowOnEveryAttachedDisplay() throws {
        _ = NSApplication.shared
        let screens = NSScreen.screens
        XCTAssertFalse(screens.isEmpty)
        for screen in screens {
            let name = "Placement-\(UUID())"
            let previous = window()
            let next = window()
            for panel in [previous, next] {
                panel.styleMask.insert(.miniaturizable)
                panel.minSize = NSSize(width: 640, height: 530)
            }
            defer {
                next.setFrameAutosaveName("")
                NSWindow.removeFrame(usingName: name)
            }
            let visible = screen.visibleFrame
            let frame = NSRect(x: visible.minX + min(200, max(0, visible.width - 720)),
                               y: visible.minY + min(160, max(0, visible.height - 610)),
                               width: min(720, visible.width), height: min(610, visible.height))
            previous.setFrame(frame, display: false)
            previous.saveFrame(usingName: name)
            AppDelegate.restoreSettingsFrame(of: next, name: name)
            XCTAssertEqual(next.frame, frame)
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            AppDelegate.saveSettingsFrame(of: next, name: name, defaults: defaults)
            next.center()
            AppDelegate.restoreSettingsFrame(of: next, name: name, defaults: defaults)
            XCTAssertEqual(next.frame, frame)
        }
    }

    func testCentersFirstWindowAndRecoversAnUnreachableSavedPosition() throws {
        let centered = window()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw XCTSkip("Needs a window server with a display") }
        centered.center()
        for hasSavedFrame in [false, true] {
            let name = "MxltSettingsTest-\(UUID().uuidString)"
            let restored = window()
            defer {
                restored.setFrameAutosaveName("")
                NSWindow.removeFrame(usingName: name)
            }
            if hasSavedFrame {
                let offscreen = window()
                let rightEdge = screens.map { $0.frame.maxX }.max()!
                offscreen.setFrameOrigin(NSPoint(x: rightEdge + 2_000, y: centered.frame.minY))
                offscreen.saveFrame(usingName: name)
            }
            AppDelegate.restoreSettingsFrame(of: restored, name: name)
            if !hasSavedFrame { XCTAssertEqual(restored.frame, centered.frame) }
            let titleCenter = NSPoint(x: restored.frame.midX, y: restored.frame.maxY - 10)
            XCTAssertTrue(screens.contains { $0.visibleFrame.contains(titleCenter) })
        }
    }

    func testFirstOpenAndMinimumSizesSurviveAllPaneShortcuts() throws {
        _ = NSApplication.shared
        let name = "SettingsLayout-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let quit = QuitModel(defaults: defaults, readAccessibility: { false }, readLoginStatus: { .notRegistered })
        let model = UtilityModel(defaults: defaults, quit: quit)
        model.start()
        defer { model.stop() }
        let panel = AppDelegate.makeSettingsWindow(model: model)
        defer { panel.close() }
        for size in [NSSize(width: 688, height: 628), NSSize(width: 640, height: 530)] {
            if size.width == 640 { panel.setFrame(NSRect(origin: panel.frame.origin, size: size), display: false) }
            for (character, code) in [("2", 19), ("3", 20), ("4", 21), ("1", 18)] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(code)))
                panel.contentView?.layoutSubtreeIfNeeded()
                XCTAssertTrue(panel.performKeyEquivalent(with: event))
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
                XCTAssertEqual(panel.frame.size, size)
                XCTAssertEqual(panel.minSize, NSSize(width: 640, height: 530))
            }
        }
        XCTAssertNil(model.pollInterval)
        XCTAssertFalse(quit.enabled)
        XCTAssertFalse(model.scroll.enabled)
        XCTAssertFalse(quit.forceQuitEnabled)
    }

    func testRecoveryLinksFollowTheAffectedFeature() throws {
        for key in ["quit.excludedApplications", "scroll.exclusions"] {
            let name = "SettingsRecovery-\(UUID())"
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(Data([0xff]), forKey: key)
            let quit = QuitModel(defaults: defaults, readAccessibility: { false }, readLoginStatus: { .notRegistered })
            let model = UtilityModel(defaults: defaults, quit: quit)
            model.start()
            defer { model.stop() }
            XCTAssertNil(model.state.recoveryPane)
            quit.enabled = true
            model.scroll.enabled = true
            XCTAssertEqual(model.state.recoveryPane, key == "scroll.exclusions" ? .scroll : .quit)
            model.paused = true
            XCTAssertNil(model.state.recoveryPane)
            model.paused = false
            if quit.needsExceptionReview { quit.confirmExceptions() } else { model.scroll.confirmExceptions() }
            XCTAssertEqual(model.state.recoveryPane, .general)
            XCTAssertTrue(model.accessNeeded)
            XCTAssertEqual(defaults.data(forKey: key + ".beforeRecovery"), Data([0xff]))
        }
    }

    func testAllPanesAtMinimumSizeInBothAppearances() throws {
        _ = NSApplication.shared
        let suite = "TestSettings.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let quit = QuitModel(defaults: defaults, readAccessibility: { false }, readLoginStatus: { .notRegistered })
        let model = UtilityModel(defaults: defaults, quit: quit)
        quit.enabled = true
        quit.behavior = .everyWindow
        model.scroll.enabled = true
        let long = String(repeating: "Long name ", count: 12)
        quit.exclusions = [AppException(bundleID: "org.test.a", name: long), AppException(bundleID: "org.test.b", name: long)]
        model.scroll.exclusions = quit.exclusions
        XCTAssertTrue(model.hasAmbiguousName(quit.exclusions[0]))
        model.start()
        defer { model.stop() }
        XCTAssertTrue(model.accessNeeded)
        XCTAssertFalse(model.canRetry)
        for appearance in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            for section in SettingsSection.allCases {
                let panel = AppDelegate.makeSettingsWindow(model: model, selection: section)
                panel.appearance = NSAppearance(named: appearance)
                let host = try XCTUnwrap(panel.contentViewController as? NSHostingController<SettingsView>)
                panel.setFrame(NSRect(x: 0, y: 0, width: 640, height: 530), display: false)
                let view = host.view
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
                XCTAssertEqual(panel.minSize, CGSize(width: 640, height: 530))
                XCTAssertEqual(panel.frame.size, CGSize(width: 640, height: 530))
                // fittingSize without a width proposes unlimited single-line text.
                // Measure the SwiftUI layout under the actual minimum content proposal.
                let size = host.sizeThatFits(in: view.bounds.size)
                XCTAssertLessThanOrEqual(size.width, view.bounds.width)
                XCTAssertLessThanOrEqual(size.height, view.bounds.height)
                XCTAssertEqual(view.bounds.width, 640)
                if let path = ProcessInfo.processInfo.environment["MXLT_UI_EVIDENCE"] {
                    let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: image)
                    try image.representation(using: .png, properties: [:])?.write(to:
                        URL(fileURLWithPath: path).appendingPathComponent("\(appearance.rawValue)-\(section).png"))
                }
                panel.close()
            }
        }
    }
}
