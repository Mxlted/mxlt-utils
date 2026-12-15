import CoreGraphics
import Foundation

/// Geometry is in AppKit points. The display number is a hint for changes in
/// arrangement. Exact saved geometry also works if macOS renumbers a display.
public struct SettingsDisplay: Codable, Equatable, Sendable {
    public let id: UInt32?
    public let visible: CGRect

    public init(id: UInt32?, visible: CGRect) {
        self.id = id
        self.visible = visible
    }
}

public struct SettingsPlacement: Codable, Equatable, Sendable {
    public let frame: CGRect
    public let display: SettingsDisplay?

    public init(frame: CGRect, display: SettingsDisplay?) {
        self.frame = frame
        self.display = display
    }

    /// Read only the original absolute rectangle from an AppKit frame record.
    /// Asking AppKit to relocate it first can move it by a whole screen height.
    public init?(legacy: String) {
        let fields = legacy.split(whereSeparator: { $0.isWhitespace })
        guard fields.count == 4 || fields.count == 8 else { return nil }
        let numbers = fields.compactMap { Double($0) }
        guard numbers.count == fields.count, numbers.allSatisfy(\.isFinite) else { return nil }
        let rect = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        guard Self.valid(rect) else { return nil }
        self.init(frame: rect, display: nil)
    }

    public static func screen(for frame: CGRect, within displays: [SettingsDisplay]) -> SettingsDisplay? {
        guard valid(frame) else { return nil }
        // Favor a usable drag region over a stray edge of the window.
        let title = CGRect(x: frame.minX, y: frame.maxY - 24, width: frame.width, height: 24)
        func score(_ screen: SettingsDisplay) -> CGFloat {
            let area = title.intersection(screen.visible)
            guard !area.isNull, area.height >= 16, area.width >= min(frame.width, 96) else { return 0 }
            return area.width * area.height
        }
        return displays.filter { valid($0.visible) && score($0) > 0 }.max { score($0) < score($1) }
    }

    public func restored(on displays: [SettingsDisplay], minimum: CGSize) -> CGRect? {
        let screens = displays.filter { Self.valid($0.visible) }
        guard Self.valid(frame), let first = screens.first else { return nil }
        let saved = display.flatMap { Self.valid($0.visible) ? $0 : nil }
        let same = saved.flatMap { old in
            screens.first { $0.id != nil && $0.id == old.id } ?? screens.first { $0.visible == old.visible }
        }
        let screen = same ?? Self.screen(for: frame, within: screens) ?? first
        let area = screen.visible
        let width = min(area.width, max(minimum.width, frame.width))
        let height = min(area.height, max(minimum.height, frame.height))
        var x = frame.minX
        var y = frame.minY
        if let old = saved?.visible, old != area {
            // Keep the relative position within the available travel, including
            // windows aligned to the top or right edge.
            let dx = (frame.minX - old.minX) / max(1, old.width - frame.width)
            let dy = (frame.minY - old.minY) / max(1, old.height - frame.height)
            x = area.minX + dx * (area.width - width)
            y = area.minY + dy * (area.height - height)
        }
        guard x.isFinite, y.isFinite else { return nil }
        return CGRect(x: min(max(x, area.minX), area.maxX - width),
                      y: min(max(y, area.minY), area.maxY - height), width: width, height: height)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.maxX.isFinite && rect.maxY.isFinite &&
        rect.size.width > 0 && rect.size.height > 0 && !rect.isInfinite
    }
}
