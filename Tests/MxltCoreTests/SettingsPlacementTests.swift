import CoreGraphics
import XCTest
import MxltCore

final class SettingsPlacementTests: XCTestCase {
    private let lower = SettingsDisplay(id: 1, visible: CGRect(x: 0, y: 99, width: 2560, height: 1311))
    private let upper = SettingsDisplay(id: 2, visible: CGRect(x: 0, y: 1440, width: 2560, height: 1410))
    private let left = SettingsDisplay(id: 3, visible: CGRect(x: -1920, y: -500, width: 1920, height: 1050))
    private let minimum = CGSize(width: 640, height: 530)

    func testExactStackedNegativeAndLegacyFrames() throws {
        for display in [lower, upper, left] {
            let frame = CGRect(x: display.visible.minX + 200, y: display.visible.minY + 160, width: 720, height: 610)
            let placement = SettingsPlacement(frame: frame, display: display)
            let screens = [lower, upper, left]
            XCTAssertEqual(SettingsPlacement.screen(for: frame, within: screens), display)
            XCTAssertEqual(placement.restored(on: screens.reversed(), minimum: minimum), frame)
            let old = try XCTUnwrap(SettingsPlacement(legacy: "\(frame.minX) \(frame.minY) 720 610 0 0 2560 1400 "))
            XCTAssertEqual(old.restored(on: screens, minimum: minimum), frame)
        }
    }

    func testResizedRemovedAndRearrangedDisplaysPreserveRelativePosition() throws {
        let frame = CGRect(x: 1840, y: 2240, width: 720, height: 610)
        let placement = SettingsPlacement(frame: frame, display: upper)
        let moved = SettingsDisplay(id: 2, visible: CGRect(x: -1000, y: -400, width: 1000, height: 800))
        for screens in [[lower, moved], [left], [lower]] {
            let result = try XCTUnwrap(placement.restored(on: screens, minimum: minimum))
            XCTAssertEqual(result.maxX, screens.last?.visible.maxX)
            XCTAssertEqual(result.maxY, screens.last?.visible.maxY)
        }
    }

    func testTinyIntersectionCannotStrandTitleBarAndOversizeIsClamped() throws {
        for frame in [CGRect(x: 2559, y: 400, width: 720, height: 610),
                      CGRect(x: 200, y: 1409, width: 200, height: 100),
                      CGRect(x: -8000, y: 4200, width: 4000, height: 2300)] {
            XCTAssertNil(SettingsPlacement.screen(for: frame, within: [lower]))
            let saved = SettingsPlacement(frame: frame, display: nil)
            let result = try XCTUnwrap(saved.restored(on: [lower], minimum: minimum))
            XCTAssertTrue(lower.visible.contains(result))
            XCTAssertGreaterThanOrEqual(result.height, minimum.height)
            XCTAssertGreaterThanOrEqual(result.width, minimum.width)
        }
    }

    func testNoGuessForFirstRunOrCorruptRecord() {
        for input in ["", "2 3 4", "nan 3 5 6", "0 1 -2 5", "0 1 2 0", "0 x 1 2 3 4 5 6"] {
            XCTAssertNil(SettingsPlacement(legacy: input))
        }
        XCTAssertNil(SettingsPlacement(frame: lower.visible, display: lower).restored(on: [], minimum: minimum))
    }
}
