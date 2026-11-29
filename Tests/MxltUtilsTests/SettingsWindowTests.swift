import AppKit
import XCTest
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
}
